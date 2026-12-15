//
//  MirrorFetcher.swift
//  Greenroom
//
//  Stage mode (stage-mode S8): the ONE URLSession the Mac uses to look at, and to mirror, a presenter's pasted site.
//  - `check`: the link check. Reads headers only; follows redirects only to the same site (`PresenterNetworkRules`).
//  - `stream`: the mirror. Never follows a redirect (the answer, with its Location, goes to the browser to be rewritten),
//    hands the body over in pieces, and stops at a byte cap. The caller can pause and resume it for back-pressure.
//  Every request runs on `queue` (the delegate queue). `hostIsSafe` resolves a name and refuses anything local or private;
//  it blocks, so call it off the server's queue.
//

import Foundation

final class MirrorFetcher: NSObject, URLSessionDataDelegate, @unchecked Sendable {

    enum CheckFailure: Error { case redirectedAway(String), unsafeHost, notWeb }

    /// A mirrored response in flight. Callbacks arrive on the fetcher's queue.
    final class Stream {
        var onHead: ((HTTPURLResponse) -> Void)?
        var onBody: ((Data) -> Void)?
        var onEnd: ((Error?) -> Void)?
        fileprivate(set) var task: URLSessionTask?
        fileprivate var received = 0
        fileprivate var finished = false
        func pause() { task?.suspend() }
        func resume() { task?.resume() }
        func cancel() { finished = true; task?.cancel() }
    }

    private enum Job {
        case check(from: URL, done: (Result<HTTPURLResponse, Error>) -> Void)
        case stream(Stream)
        case look(Look)
    }

    /// A sign-in look (S8.4): one GET with no cookies, redirects only where `mayFollow` says, the first bytes of the body
    /// read and then dropped. Nothing is kept.
    final class Look {
        let mayFollow: (String) -> Bool
        let done: (Result<(HTTPURLResponse, Data), Error>) -> Void
        fileprivate var head: HTTPURLResponse?
        fileprivate var data = Data()
        init(mayFollow: @escaping (String) -> Bool, done: @escaping (Result<(HTTPURLResponse, Data), Error>) -> Void) { self.mayFollow = mayFollow; self.done = done }
    }
    static let lookBytes = 400_000

    private let queue: DispatchQueue
    private let lock = NSLock()
    private var jobs: [Int: Job] = [:]
    private var session: URLSession!

    init(queue: DispatchQueue) {
        self.queue = queue
        super.init()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = PresenterRules.mirrorSeconds
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        let ops = OperationQueue()
        ops.underlyingQueue = queue
        ops.maxConcurrentOperationCount = 1
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: ops)
    }

    // MARK: Safety

    /// True when the host is a public name whose every address is public. Blocks (DNS).
    static func hostIsSafe(_ host: String) -> Bool {
        guard !PresenterNetworkRules.isBlockedHost(host) else { return false }
        var hints = addrinfo(); hints.ai_family = AF_UNSPEC; hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return false }
        defer { freeaddrinfo(res) }
        var cur: UnsafeMutablePointer<addrinfo>? = first
        var any = false
        while let ai = cur {
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(ai.pointee.ai_addr, ai.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                any = true
                if PresenterNetworkRules.isBlockedAddress(String(cString: buf)) { return false }
            } else { return false }
            cur = ai.pointee.ai_next
        }
        return any
    }

    // MARK: Link check

    /// Headers of `url` (GET, body not read). Redirects to the same site are followed. `done` runs on `queue`.
    func check(_ url: URL, done: @escaping (Result<HTTPURLResponse, Error>) -> Void) {
        guard PresenterNetworkRules.isWebURL(url) else { done(.failure(CheckFailure.notWeb)); return }
        var request = URLRequest(url: url, timeoutInterval: PresenterRules.linkCheckSeconds - 5)
        request.setValue("text/html,*/*", forHTTPHeaderField: "Accept")
        let task = session.dataTask(with: request)
        lock.lock(); jobs[task.taskIdentifier] = .check(from: url, done: done); lock.unlock()
        task.resume()
    }

    /// Looks at a known player's address for a sign-in wall. `done` runs on `queue`, once.
    func look(_ url: URL, mayFollow: @escaping (String) -> Bool, done: @escaping (Result<(HTTPURLResponse, Data), Error>) -> Void) {
        guard PresenterNetworkRules.isWebURL(url) else { done(.failure(CheckFailure.notWeb)); return }
        var request = URLRequest(url: url, timeoutInterval: PresenterRules.linkCheckSeconds - 5)
        request.setValue("text/html,*/*", forHTTPHeaderField: "Accept")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.httpShouldHandleCookies = false
        let task = session.dataTask(with: request)
        lock.lock(); jobs[task.taskIdentifier] = .look(Look(mayFollow: mayFollow, done: done)); lock.unlock()
        task.resume()
    }

    // MARK: Mirror

    /// Starts `request` for the mirror. The caller has already checked `hostIsSafe`.
    func stream(_ request: URLRequest, _ s: Stream) {
        let task = session.dataTask(with: request)
        s.task = task
        lock.lock(); jobs[task.taskIdentifier] = .stream(s); lock.unlock()
        task.resume()
    }

    private func job(_ task: URLSessionTask) -> Job? { lock.lock(); defer { lock.unlock() }; return jobs[task.taskIdentifier] }
    private func take(_ task: URLSessionTask) -> Job? { lock.lock(); defer { lock.unlock() }; return jobs.removeValue(forKey: task.taskIdentifier) }

    // MARK: Delegate (all on `queue`)

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        switch job(task) {
        case .check(let from, let done)?:
            guard let to = request.url, PresenterNetworkRules.mayFollowRedirect(from: from, to: to) else {
                _ = take(task); task.cancel()
                done(.failure(CheckFailure.redirectedAway(request.url?.host ?? "another site"))); completionHandler(nil); return
            }
            // The new name may differ by "www." only, but it still has to resolve to a public address.
            DispatchQueue.global(qos: .userInitiated).async {
                completionHandler(Self.hostIsSafe(to.host ?? "") ? request : nil)
            }
        case .look(let l)?:
            // The look stays inside the player's own hosts; a redirect elsewhere is simply not followed (the 3xx is the answer).
            guard let to = request.url, PresenterNetworkRules.isWebURL(to), l.mayFollow(to.host ?? "") else { completionHandler(nil); return }
            completionHandler(request)
        default:
            completionHandler(nil)   // the mirror hands the redirect to the browser (its Location is rewritten there)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else { completionHandler(.cancel); return }
        switch job(dataTask) {
        case .check(_, let done)?:
            _ = take(dataTask)
            done(.success(http)); completionHandler(.cancel)
        case .look(let l)?:
            l.head = http; completionHandler(.allow)
        case .stream(let s)?:
            s.onHead?(http); completionHandler(.allow)
        case nil: completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if case .look(let l)? = job(dataTask) {
            l.data.append(data)
            if l.data.count >= Self.lookBytes, let head = l.head {
                _ = take(dataTask); dataTask.cancel()
                l.done(.success((head, l.data)))
            }
            return
        }
        guard case .stream(let s)? = job(dataTask), !s.finished else { return }
        s.received += data.count
        if s.received > PresenterRules.mirrorMaxBytes {
            s.finished = true
            _ = take(dataTask); dataTask.cancel()
            s.onEnd?(URLError(.dataLengthExceedsMaximum)); return
        }
        s.onBody?(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        switch take(task) {
        case .check(_, let done)?: done(.failure(error ?? URLError(.unknown)))
        case .look(let l)?:
            if let head = l.head { l.done(.success((head, l.data))) } else { l.done(.failure(error ?? URLError(.unknown))) }
        case .stream(let s)?: if !s.finished { s.finished = true; s.onEnd?(error) }
        case nil: break
        }
    }
}

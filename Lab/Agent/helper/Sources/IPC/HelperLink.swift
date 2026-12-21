//
//  HelperLink.swift
//
//  The helper's end of the Unix socket to the labagent service: plain POSIX (connect, a reader thread, a serial writer
//  queue), no framework, so it runs the same in the app and in a headless test. Frames are `HelperFraming`.
//
//  Writes never block a capture queue: they go through a serial queue, and when more than `maxPendingBytes` are waiting
//  (the service or the host is slow) a droppable message (a delta video frame, an audio block) is dropped instead and
//  `send` says so, so the caller can ask its encoder for a key frame. Text messages and key frames are never dropped.
//
import Foundation

final class HelperLink {
    enum LinkError: Error { case path, connect(Int32) }

    static let maxPendingBytes = 4 * 1024 * 1024

    var onFrame: ((HelperFrame) -> Void)?
    /// Called once, on the reader thread, when the socket ends (peer closed, error, or `close()`).
    var onClose: (() -> Void)?

    private var fd: Int32 = -1
    private let writeQueue = DispatchQueue(label: "greenroom.lab.helper.link.write")
    private let lock = NSLock()
    private var pending = 0
    private var closed = false

    /// Connects (blocking). Throws when nothing is listening.
    func connect(path: String) throws {
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { throw LinkError.connect(errno) }
        var one: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { Darwin.close(s); throw LinkError.path }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in bytes.enumerated() { raw[i] = b }
            raw[bytes.count] = 0
        }
        let rc = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard rc == 0 else { let e = errno; Darwin.close(s); throw LinkError.connect(e) }
        fd = s
    }

    /// Starts the reader thread.
    func startReading() {
        let s = fd
        Thread.detachNewThread { [weak self] in
            var decoder = HelperFraming.Decoder()
            var buf = [UInt8](repeating: 0, count: 64 * 1024)
            outer: while true {
                let n = read(s, &buf, buf.count)
                if n <= 0 { break }
                do {
                    for frame in try decoder.feed(Data(buf[0..<n])) { self?.onFrame?(frame) }
                } catch { break outer }
            }
            self?.finish()
        }
    }

    private func finish() {
        lock.lock()
        let already = closed
        closed = true
        lock.unlock()
        if fd >= 0 { Darwin.close(fd) }
        if !already { onClose?() }
    }

    func close() {
        lock.lock(); let was = closed; lock.unlock()
        if !was, fd >= 0 { shutdown(fd, SHUT_RDWR) }   // wakes the reader, which then reports the close
    }

    var isClosed: Bool { lock.lock(); defer { lock.unlock() }; return closed }

    /// Queues a message. Returns false when it was dropped (backlog) or the link is closed.
    @discardableResult
    func send(_ frame: HelperFrame, droppable: Bool = false) -> Bool {
        let data = HelperFraming.encode(frame)
        lock.lock()
        if closed || (droppable && pending > Self.maxPendingBytes) { lock.unlock(); return false }
        pending += data.count
        lock.unlock()
        writeQueue.async { [weak self] in
            guard let self else { return }
            var ok = true
            data.withUnsafeBytes { raw in
                var offset = 0
                while offset < raw.count {
                    let n = write(self.fd, raw.baseAddress! + offset, raw.count - offset)
                    if n <= 0 { if errno == EINTR { continue }; ok = false; break }
                    offset += n
                }
            }
            self.lock.lock(); self.pending -= data.count; self.lock.unlock()
            if !ok { self.close() }
        }
        return true
    }

    func send(_ message: FromHelper) { send(.text(HelperJSON.encode(message))) }
}

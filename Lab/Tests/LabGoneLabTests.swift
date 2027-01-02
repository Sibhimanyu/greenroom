import XCTest

/// A lab that stops being there while the app is open: deleted, or I am not of it any more.
@MainActor
final class LabGoneLabTests: XCTestCase {
    private final class Server: ServiceTransport, @unchecked Sendable {
        /// (place, role) of the labs the list answers.
        var labs: [(String, String)] = []

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let path = request.url!.path
            let answer: [String: Any]
            if path == "/api/labs" {
                answer = ["me": ["email": "me@example.com", "name": "Asha"], "offers": [Any](),
                          "labs": labs.map { ["place": $0.0, "name": "Lab \($0.0)", "role": $0.1, "offered": "", "until": 0, "laptops": [Any]()] }]
            } else if path.hasSuffix("/mine") || path.hasSuffix("/requests") {
                answer = ["requests": [Any]()]
            } else {
                answer = ["ok": true]
            }
            let data = try JSONSerialization.data(withJSONObject: answer)
            return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    private let server = Server()
    private let suite = "lab-gone-tests"
    private var gone: [String] = []

    private func store() -> LabLabsStore {
        UserDefaults().removePersistentDomain(forName: suite)
        let defaults = UserDefaults(suiteName: suite)!
        let account = LabAccountStore(origin: LabService.developmentOrigin, labOrigin: "https://lab.example.com", transport: server,
                                      tokens: LabMemoryTokens(String(repeating: "c", count: 64)), defaults: defaults,
                                      openURL: { _ in }, copy: { _ in }, deviceName: "Test", sleep: { _ in await Task.yield() })
        let store = LabLabsStore(account: account, available: true, defaults: defaults)
        store.onGone = { [unowned self] in gone.append($0) }
        return store
    }

    override func tearDown() async throws { UserDefaults().removePersistentDomain(forName: suite) }

    func testTheChosenLabGoingIsSaidOnce() async {
        server.labs = [("a", "none"), ("b", "none")]
        let store = store()
        await store.refresh()
        store.select("b")
        await store.refresh()
        server.labs = [("a", "none")]
        await store.refresh()
        await store.refresh()
        XCTAssertEqual(gone, ["Lab b"])
        XCTAssertEqual(store.current?.place, "a")
        // Back again, it is not jumped to.
        server.labs = [("a", "none"), ("b", "none")]
        await store.refresh()
        XCTAssertEqual(store.current?.place, "a")
        XCTAssertEqual(LabLaptopsRules.goneLine("Lab b"), "Lab b is no longer available.")
    }

    func testAnotherLabGoingAndMyOwnLeavingAreQuiet() async throws {
        server.labs = [("a", "admin"), ("b", "none")]
        let store = store()
        await store.refresh()
        server.labs = [("a", "admin")]
        await store.refresh()
        XCTAssertEqual(gone, [], "a lab that was not open leaves quietly")
        // Deleted or left from Admin.
        store.willLeave("a")
        server.labs = []
        await store.refresh()
        XCTAssertEqual(gone, [])
        XCTAssertNil(store.current)
    }

    func testAfterLeavingALabThatStaysVisibleItsLaterGoingIsSaid() async throws {
        server.labs = [("a", "admin")]
        let store = store()
        await store.refresh()
        server.labs = [("a", "none")]
        try await store.leave("a")
        XCTAssertEqual(gone, [])
        server.labs = []
        await store.refresh()
        XCTAssertEqual(gone, ["Lab a"])
    }
}

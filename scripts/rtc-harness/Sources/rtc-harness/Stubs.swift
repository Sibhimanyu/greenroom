// The two app types the symlinked files reach for, reduced to what they use. Everything else is the app's own code.
import Combine
import Foundation

/// App/WifiCam/WifiFeedRules.swift's log line, without the rest of that file.
enum WifiCamLog {
    static var sink: ((String) -> Void)?
    static func line(_ s: String) { sink?(s) }
}

/// App/Questions/QuestionsService.swift, reduced to the session the presenter path reads: the audience code and host key.
@MainActor
final class QuestionsService: ObservableObject {
    static let shared = QuestionsService()
    @Published private(set) var code: String?
    private var hostKey: String?
    var credentials: (code: String, hostKey: String)? {
        guard let code, let hostKey else { return nil }
        return (code, hostKey)
    }
    func set(code: String?, hostKey: String?) { self.hostKey = hostKey; self.code = code }
}

/// PresenterRules (the local page's route rules) names the phone wire's types; only these three are reached.
enum WifiCamWire {
    enum PhoneMessage: Equatable { case unknown }
    static func parsePhoneMessage(_ text: String) -> PhoneMessage { .unknown }
    static func tokensMatch(_ a: String?, _ b: String) -> Bool { a == b }
}

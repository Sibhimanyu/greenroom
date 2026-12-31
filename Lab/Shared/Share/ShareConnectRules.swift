//
//  ShareConnectRules.swift
//
//  Lab's copy of the invitation email part of App/Share/ShareConnectRules.swift: what the service answered and the line
//  under the person. Cut: the steps of a share waiting for a sign-in (Lab's are in LabCloudRules) and "Allow Zoho Mail".
//  Foundation only.
//
import Foundation

/// What the service said about one invitation email (`delivery` in the share answer; server/questions/appsail/share-mail.js).
struct InviteDelivery: Equatable, Codable {
    enum Mail: String, Codable, Equatable {
        /// From the sharer's own Zoho Mail.
        case sent
        /// From Greenroom's own address (the sharer has not allowed Zoho Mail).
        case sentFallback = "sent_fallback"
        /// No way to send: Zoho Mail is off and Greenroom has no sender.
        case notSetUp = "not_set_up"
        case failed
    }
    var email: String
    var mail: Mail
    /// The address it left from, when the service said.
    var via: String?
}

enum ShareConnectRules {
    enum DeliveryTone: Equatable { case ok, bad }
    struct DeliveryLine: Equatable {
        var text: String
        var tone: DeliveryTone
    }

    static func deliveryLine(_ d: InviteDelivery) -> DeliveryLine {
        switch d.mail {
        case .sent: return DeliveryLine(text: "Invitation sent", tone: .ok)
        case .sentFallback:
            let from = d.via.flatMap { $0.isEmpty ? nil : $0 } ?? "Greenroom\u{2019}s address"
            return DeliveryLine(text: "Invitation sent from \(from)", tone: .ok)
        case .notSetUp, .failed:
            return DeliveryLine(text: "The email didn\u{2019}t send. Copy the link and send it yourself.", tone: .bad)
        }
    }

    /// The service's share answer (`{..., delivery: {email, mail, via?}}`): nil when it says nothing about email (an older service,
    /// or a person who already had access).
    static func decodeDelivery(_ data: Data) -> InviteDelivery? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let d = o["delivery"] as? [String: Any],
              let email = d["email"] as? String, let m = d["mail"] as? String, let mail = InviteDelivery.Mail(rawValue: m) else { return nil }
        let via = d["via"] as? String
        return InviteDelivery(email: email, mail: mail, via: via?.isEmpty == false ? via : nil)
    }
}

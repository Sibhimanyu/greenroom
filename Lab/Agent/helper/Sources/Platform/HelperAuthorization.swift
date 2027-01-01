//
//  HelperAuthorization.swift
//
//  An empty macOS authorisation of this person's session, whose 32-byte external form goes to the service. The
//  service asks macOS for an administrator's password on it (PROTOCOL.md 14). The helper asks for no right and sees
//  no password. It has to stay alive until the service has answered.
//
import Foundation
import Security

final class HelperAuthorization {
    private var ref: AuthorizationRef?

    init?() {
        guard AuthorizationCreate(nil, nil, [], &ref) == errAuthorizationSuccess, ref != nil else { return nil }
    }

    var externalForm: String? {
        guard let ref else { return nil }
        var form = AuthorizationExternalForm()
        guard AuthorizationMakeExternalForm(ref, &form) == errAuthorizationSuccess else { return nil }
        return withUnsafeBytes(of: &form.bytes) { $0.map { String(format: "%02x", $0) }.joined() }
    }

    deinit {
        if let ref { AuthorizationFree(ref, [.destroyRights]) }
    }
}

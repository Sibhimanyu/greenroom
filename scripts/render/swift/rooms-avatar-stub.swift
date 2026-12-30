//
//  rooms-avatar-stub.swift
//  For the renders and Rooms Sample only: no photos, so people show their initials. The real store needs the
//  account and the service. `PersonAvatar` is here for the everyday app's PeopleField, which is compiled along.
//
import Combine
import SwiftUI

@MainActor final class ProfilePhotoStore: ObservableObject {
    static let shared = ProfilePhotoStore()
    let hasSession = false
    func image(for email: String) -> NSImage? { nil }
    func request(email: String, zuid: String? = nil) {}
}

struct PersonAvatar: View {
    var name: String? = nil
    var email: String
    var zuid: String? = nil
    var size: CGFloat = 26

    var body: some View {
        Text(PeopleFieldRules.initials(name: name, email: email))
            .font(.system(size: size * 0.38, weight: .semibold))
            .frame(width: size, height: size)
            .background(Circle().fill(Color.primary.opacity(0.09)))
            .accessibilityHidden(true)
    }
}

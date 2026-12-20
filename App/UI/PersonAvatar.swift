//
//  PersonAvatar.swift
//  Greenroom
//
//  A person's circle: their initials, and their real photo laid over it when ProfilePhotoStore has one (colleague photos, set up in
//  Settings > Account). The one avatar for every place that knows a person's email. No email, no photo: just the initials.
//
import SwiftUI

struct PersonAvatar: View {
    /// How the initials circle looks where it is used.
    enum Tint { case neutral, brand, solid }

    var name: String? = nil
    var email: String
    var zuid: String? = nil
    var size: CGFloat = 26
    var tint: Tint = .neutral
    /// Overrides the computed letters (a place that shows one letter).
    var letters: String? = nil

    @ObservedObject private var photos = ProfilePhotoStore.shared

    var body: some View {
        let _ = photos.version
        ZStack {
            Text(letters ?? PeopleFieldRules.initials(name: name, email: email))
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(ink)
                .frame(width: size, height: size)
                .background(Circle().fill(fill))
            if let image = photos.image(for: email) {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: size, height: size).clipShape(Circle())
            }
        }
        .frame(width: size, height: size)
        .task(id: "\(email.lowercased())|\(photos.hasSession)") { photos.request(email: email, zuid: zuid) }
        .accessibilityHidden(true)
    }

    private var ink: AnyShapeStyle {
        switch tint {
        case .neutral: return AnyShapeStyle(.primary.opacity(0.75))
        case .brand: return AnyShapeStyle(Brand.link)
        case .solid: return AnyShapeStyle(.white)
        }
    }

    private var fill: AnyShapeStyle {
        switch tint {
        case .neutral: return AnyShapeStyle(Color.primary.opacity(0.09))
        case .brand: return AnyShapeStyle(Brand.green.opacity(0.16))
        case .solid: return AnyShapeStyle(Brand.green)
        }
    }
}

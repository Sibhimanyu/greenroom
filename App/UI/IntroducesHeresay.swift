//
//  IntroducesHeresay.swift
//  Greenroom
//
//  Once per install, and never over onboarding: on a first run it waits for the setup guide's window to close.
//

import Heresay
import SwiftUI

struct IntroducesHeresay: ViewModifier {
    @ObservedObject var coordinator: CoordinatorController

    func body(content: Content) -> some View {
        content
            .onAppear { if AppIdentity.heresayEnabled && !coordinator.showOnboarding { Heresay.introduce() } }
            .onChange(of: coordinator.showOnboarding) { _, showing in
                if AppIdentity.heresayEnabled && !showing { Heresay.introduce() }
            }
    }
}

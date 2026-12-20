//
//  CrewInviteClient+Shared.swift
//  Greenroom
//
//  The app's one CrewInviteClient. Kept apart from CrewInviteClient.swift so that file needs nothing from AppKit and the
//  tests can build it over a fake `ServiceTransport`.
//
import Foundation

extension CrewInviteClient {
    static let shared = CrewInviteClient(service: AccountStore.shared.service, isSignedIn: { AccountStore.shared.isSignedIn },
                                           email: { AccountStore.shared.profile?.email })
}

//
//  DirectoryClient+Shared.swift
//  Greenroom
//
//  The app's one DirectoryClient. Kept apart from DirectoryClient.swift so that file needs nothing from AppKit and the tests can
//  build it over a fake `ServiceTransport`.
//
import Foundation

extension DirectoryClient {
    static let shared = DirectoryClient(service: AccountStore.shared.service, isSignedIn: { AccountStore.shared.isSignedIn })
}

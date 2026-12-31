//
//  LibraryClient+Shared.swift
//  Greenroom
//
//  The app's one LibraryClient. Kept apart from LibraryClient.swift so that file needs nothing from AppKit and the tests can
//  build it over a fake `ServiceTransport`.
//
import Foundation

extension LibraryClient {
    static let shared = LibraryClient(service: AccountStore.shared.service, isSignedIn: { AccountStore.shared.isSignedIn },
                                       cacheURL: SessionLibrary.supportFolder.appendingPathComponent("library-cache.json"))
}

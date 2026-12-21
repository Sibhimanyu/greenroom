//
//  LabIdentity.swift
//
//  Who Greenroom Lab is on this Mac: names and folders that must never overlap
//  Greenroom's (docs/specs/lab.md R4). Everything here is a constant or a path
//  built from one. Shared Greenroom code that hardcodes its own paths
//  (SessionFolders.recordingsDirectory, WifiCamIdentity's folder) is NOT called
//  by M1; the spec lists it as an M2 concern.
//
import Foundation

enum LabIdentity {
    static let bundleID = "com.sibhimanyu.greenroom.lab"
    /// Every Keychain service Lab opens starts with this.
    static let keychainPrefix = "com.sibhimanyu.greenroom.lab"
    static let displayName = "Greenroom Lab"
    /// Folder name under Application Support and Documents.
    static let folderName = "Greenroom Lab"

    /// ~/Library/Application Support/Greenroom Lab/
    static func supportDirectory(base: URL? = nil) -> URL {
        let root = base ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return root.appendingPathComponent(folderName, isDirectory: true)
    }

    /// ~/Documents/Greenroom Lab/
    static func recordingsDirectory(base: URL? = nil) -> URL {
        let root = base ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return root.appendingPathComponent(folderName, isDirectory: true)
    }
}

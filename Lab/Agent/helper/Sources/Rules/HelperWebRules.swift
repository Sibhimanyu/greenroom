//
//  HelperWebRules.swift
//
//  The pure rules of the test Chrome (PROTOCOL.md 6.23): which browsers will do, what it is started with, what the
//  new profile is told, how the debugging port is read, and which folders are the helper's own to delete.
//
import Foundation

enum WebRules {
    /// Google Chrome, then Chromium (the same code, the same switches and `DevToolsActivePort`). Edge, Brave and the
    /// others add first-run and sign-in screens of their own and are not used.
    static let bundleIDs = ["com.google.Chrome", "org.chromium.Chromium"]

    /// How long Chrome may take to write its port, and to quit when asked.
    static let launchSeconds = 20.0
    static let quitSeconds = 3.0

    static let profilePrefix = "profile-"
    /// A file only the helper writes into a profile it made; without it a folder is not ours to delete.
    static let markerName = "greenroom-lab-profile"
    private static let markerMagic = "greenroom-lab test profile"

    static let noChrome = "Google Chrome is not installed on this Mac."
    static let didNotStart = "Chrome did not start."
    static let noPort = "Chrome started but did not open its debugging port."
    static let noProfile = "The helper could not make a new Chrome profile."

    /// Nothing here switches off any of Chrome's own protections (no `--no-sandbox`, no `--disable-web-security`), and
    /// there is no `--enable-automation`, so there is no "controlled by automated software" bar. `extra` is for tests.
    static func arguments(profile: String, extra: [String] = []) -> [String] {
        ["--user-data-dir=\(profile)", "--remote-debugging-port=0", "--no-first-run", "--no-default-browser-check",
         "--disable-sync", "--no-service-autorun"] + extra + ["about:blank"]
    }

    /// Written into the new profile before Chrome sees it: no offer to sign in, save a password or translate.
    static let preferences = #"{"browser":{"check_default_browser":false,"has_seen_welcome_page":true},"credentials_enable_service":false,"# +
        #""profile":{"password_manager_enabled":false},"signin":{"allowed":false,"allowed_on_next_startup":false},"translate":{"enabled":false}}"#

    /// `DevToolsActivePort`: the port, then the browser's websocket path. Nil until both lines are there.
    static func port(from text: String) -> Int? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count >= 2, lines[1].hasPrefix("/"), let port = Int(lines[0]), (1...65535).contains(port) else { return nil }
        return port
    }

    static func marker(owner: Int32) -> String { "\(markerMagic)\n\(owner)\n" }

    /// The helper process that made the profile; nil if the text is not the helper's marker.
    static func markerOwner(_ text: String) -> Int32? {
        let lines = text.split(separator: "\n")
        guard lines.count == 2, lines[0] == markerMagic else { return nil }
        return Int32(lines[1])
    }

    /// Chrome's `SingletonLock` points at "<host name>-<pid>".
    static func lockPID(_ target: String) -> Int32? {
        guard let dash = target.lastIndex(of: "-"), let pid = Int32(target[target.index(after: dash)...]), pid > 1 else { return nil }
        return pid
    }

    /// Whether a process's arguments say it runs on this profile. Only such a process is ever ended.
    static func runs(arguments: [String], profile: String) -> Bool { arguments.contains("--user-data-dir=\(profile)") }

    enum LeftOver: Equatable { case notOurs, inUse, delete }

    /// What to do with a folder found beside the profiles, after a crash. `marker` is nil when there is no marker file.
    static func leftOver(name: String, isDirectory: Bool, ownedByUser: Bool, marker: String?, isEmpty: Bool, ownPID: Int32, ownerAlive: (Int32) -> Bool) -> LeftOver {
        guard name.hasPrefix(profilePrefix), isDirectory, ownedByUser else { return .notOurs }
        // Cut off between making the folder and marking it: nothing in it to lose.
        guard let marker else { return isEmpty ? .delete : .notOurs }
        guard let owner = markerOwner(marker) else { return .notOurs }
        return owner != ownPID && ownerAlive(owner) ? .inUse : .delete
    }
}

//
//  PresenterDeckRules.swift
//  Greenroom
//
//  Stage mode: what an upload is (a PDF, a single HTML page, or a zip of an HTML deck), how a zip is kept inside its
//  folder (no zip-slip, no symlinks out), which file of a deck opens first, and the MIME type of each file the Mac
//  serves from the deck folder. Foundation only; the tests compile this file as it is.
//

import Foundation

enum PresenterDeckRules {
    enum UploadKind: Equatable { case pdf, html, zip, unknown }

    /// By magic bytes first (%PDF-, PK zip), then the file's name or an html start.
    static func uploadKind(head: Data, filename: String?) -> UploadKind {
        if PresenterRules.looksLikePDF(head) { return .pdf }
        if head.prefix(4) == Data([0x50, 0x4B, 0x03, 0x04]) { return .zip }
        let ext = ((filename ?? "") as NSString).pathExtension.lowercased()
        if ext == "html" || ext == "htm" { return .html }
        let text = String(decoding: head.prefix(512), as: UTF8.self).lowercased()
        if text.contains("<!doctype html") || text.contains("<html") { return .html }
        return .unknown
    }

    /// A zip entry name that stays inside the folder: relative, no `..`, no backslash, no NUL.
    static func isSafeEntry(_ name: String) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("/"), !name.contains("\\"), !name.contains("\0"), !name.hasPrefix("~") else { return false }
        return !name.split(separator: "/", omittingEmptySubsequences: false).contains("..")
    }

    /// Whether `path` (already resolved: symlinks followed) lies inside `base`.
    static func isInside(base: String, path: String) -> Bool {
        let b = (base as NSString).standardizingPath, p = (path as NSString).standardizingPath
        return p == b || p.hasPrefix(b.hasSuffix("/") ? b : b + "/")
    }

    /// The page a deck opens: index.html at the root, else the only .html at the root, else (when the zip holds one
    /// top folder) index.html there or the only .html there. `files` are relative paths with "/". Nil if unclear.
    static func entryPage(files: [String]) -> String? {
        let all = files.filter { f in
            !f.hasPrefix("__MACOSX/") && !f.hasSuffix(".DS_Store") && !f.hasSuffix("/")
        }
        func pick(_ prefix: String) -> String? {
            let here = all.filter { f in
                guard f.hasPrefix(prefix) else { return false }
                return !f.dropFirst(prefix.count).contains("/")
            }
            let htmls = here.filter { let e = ($0 as NSString).pathExtension.lowercased(); return e == "html" || e == "htm" }
            if let index = htmls.first(where: { ($0 as NSString).lastPathComponent.lowercased() == "index.html" }) { return index }
            return htmls.count == 1 ? htmls[0] : nil
        }
        if let root = pick("") { return root }
        let tops = Set(all.compactMap { $0.split(separator: "/", maxSplits: 1).count > 1 ? String($0.split(separator: "/")[0]) : nil })
        let rootFiles = all.filter { !$0.contains("/") }
        guard tops.count == 1, rootFiles.isEmpty, let top = tops.first else { return nil }
        return pick(top + "/")
    }

    static func mimeType(forPath path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "application/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json", "map": return "application/json; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "ico": return "image/x-icon"
        case "mp4", "m4v": return "video/mp4"
        case "webm": return "video/webm"
        case "mp3": return "audio/mpeg"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        case "ttf": return "font/ttf"
        case "otf": return "font/otf"
        case "txt", "md": return "text/plain; charset=utf-8"
        case "wasm": return "application/wasm"
        default: return "application/octet-stream"
        }
    }

    /// A file path asked for under /present/deck/<token>/: percent-decoded already, no `..`, no NUL; an empty one or a
    /// folder (trailing slash) means "the entry page".
    static func isSafeRequestPath(_ rest: String) -> Bool {
        !rest.contains("\0") && !rest.contains("\\") && !rest.split(separator: "/", omittingEmptySubsequences: false).contains("..")
    }
}

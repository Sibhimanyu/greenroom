//
//  EditorConfig.swift
//  Greenroom
//
//  Written for Greenroom (not ported). Replaces Recorditor's AppPaths and the
//  three AppSettings statics the editor reads (frameRate, bitsPerPixel,
//  saveFolderOverride), and decides where an edit is saved.
//
import Foundation

enum EditorConfig {
    /// Export frame rate. Recorditor reads this from a Settings screen
    /// (30/60); Greenroom has no such setting, so it is fixed.
    static let frameRate = 30

    /// Export quality, bits per pixel per frame (Recorditor: 0.5 / 0.8 / 1.2).
    static let bitsPerPixel = SaveSizing.bitsPerPixel
}

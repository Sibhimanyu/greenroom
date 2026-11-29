//
//  AppPickerCatalog.swift
//  Greenroom
//
//  The app list behind the picker, built once off the main thread and kept.
//  Opening the picker only reads this; it never scans folders. A scan older
//  than a minute is redone in the background when the picker opens, and the
//  "Running now" set follows NSWorkspace launch/terminate. Icons are cached
//  per bundle ID at 32 px and drawn off the main thread, row by row, as rows
//  scroll into view.
//
import AppKit
import Combine

@MainActor
final class AppPickerCatalog: ObservableObject {
    static let shared = AppPickerCatalog()

    @Published private(set) var apps: [AppInfo] = []
    @Published private(set) var runningIDs: Set<String> = []

    /// How old a scan may be before opening the picker triggers another.
    static let staleAfter: TimeInterval = 60

    private var scannedAt: Date?
    private var scanning = false
    private var observers: [NSObjectProtocol] = []

    private init() {
        runningIDs = Self.currentRunning()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.runningIDs = Self.currentRunning() }
            })
        }
    }

    /// Scans in the background when there is no list yet or it is stale. Safe to call often.
    func refreshIfStale() {
        if let scannedAt, Date().timeIntervalSince(scannedAt) < Self.staleAfter { return }
        guard !scanning else { return }
        scanning = true
        Task.detached(priority: .userInitiated) {
            let found = AppCatalog.installedAndRunning()
            await MainActor.run {
                let catalog = AppPickerCatalog.shared
                if catalog.apps != found { catalog.apps = found }
                catalog.runningIDs = Self.currentRunning()
                catalog.scannedAt = Date()
                catalog.scanning = false
            }
        }
    }

    private static func currentRunning() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.bundleIdentifier))
    }
}

/// 16 pt icons held at 32 px. NSCache drops them under memory pressure.
enum AppIconCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 400
        return c
    }()

    static func cached(_ bundleID: String) -> NSImage? { cache.object(forKey: bundleID as NSString) }

    /// Cached icon, or one drawn on a background thread and then cached.
    static func load(_ bundleID: String) async -> NSImage? {
        if let hit = cached(bundleID) { return hit }
        let image = await Task.detached(priority: .utility) { render(bundleID) }.value
        if let image { cache.setObject(image, forKey: bundleID as NSString) }
        return image
    }

    private nonisolated static func render(_ bundleID: String) -> NSImage? {
        let source: NSImage?
        if AppCatalog.isBuiltInBrowser(bundleID) {
            source = NSImage(named: NSImage.applicationIconName)
        } else {
            source = AppCatalog.appURL(forBundleID: bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
        }
        guard let source else { return nil }
        let px = AppPickerRules.iconPixels
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        source.draw(in: NSRect(x: 0, y: 0, width: px, height: px), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: NSSize(width: 16, height: 16))
        image.addRepresentation(rep)
        return image
    }
}

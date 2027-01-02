//
//  HelperInput.swift
//
//  Input on the tester's device: a listen-only CGEventTap that logs what the tester does (and sends it to the
//  host as `input.event`), and CGEvent posting for take control.
//
//  Logging: Greenroom's `InputEventTracker` (App/Recording/InputEventTracker.swift) logs clicks and shortcuts with
//  NSEvent global monitors for a recording's sidecar. The helper needs the same facts for a different channel
//  (clicks, keys, scrolls, moves, with a button and modifiers, in 0..1 display coordinates), which NSEvent monitors
//  would deliver without the event type detail and only with Accessibility; a listen-only CGEventTap gives all of it
//  and needs only Input Monitoring. The PRIVACY RULE is InputEventTracker's, copied into `HelperKeys.shouldLog`
//  (HelperInputRules.swift): shortcuts and special keys only, never typed text, never while secure input is on.
//
//  Taking control: `CGEvent.post` after `control.start` was granted (Accessibility). Events carry a marker in their
//  user data so the logger does not report the control room's own clicks as the tester's.
//
//  Needs macOS permissions and a window server: untested by the build.
//
import AppKit
import Carbon.HIToolbox
import CoreGraphics
import CoreMedia

private let injectedMarker: Int64 = 0x4C41_4231   // "LAB1"

final class HelperInputLogger: InputLogging {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var onEvent: ((LoggedInput) -> Void)?
    private var display = CGRect.zero
    private var throttle = HelperInputRules.MoveThrottle()
    /// Greenroom Lab on This Mac: what lands on its windows is not the tester's.
    private let leftOut: Int32?
    private var windows: (at: Double, list: [ScreenWindow]) = (0, [])

    init(leftOut: Int32? = nil) { self.leftOut = leftOut }
    private let escapeLock = NSLock()
    private var escapeHandler: (() -> Void)?

    /// Set only during a gaze calibration (Esc skips it). The same listen-only tap that logs the input; it adds no tap of its own.
    func listenForEscape(_ handler: (() -> Void)?) {
        escapeLock.lock(); escapeHandler = handler; escapeLock.unlock()
    }

    private let inputLock = NSLock()
    private var inputHandler: ((Double) -> Void)?

    func watchInput(_ handler: ((Double) -> Void)?) {
        inputLock.lock(); inputHandler = handler; inputLock.unlock()
    }

    /// Input Monitoring granted?
    static var isAllowed: Bool { CGPreflightListenEventAccess() }

    func start(display: CGRect, onEvent: @escaping (LoggedInput) -> Void) -> Bool {
        stop()
        guard CGPreflightListenEventAccess() else { return false }          // asking is not a session's to do
        self.display = display
        self.onEvent = onEvent
        let types: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel, .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            Unmanaged<HelperInputLogger>.fromOpaque(refcon).takeUnretainedValue().handle(type: type, event: event)
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask,
                                          callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil; onEvent = nil
    }

    private func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard event.getIntegerValueField(.eventSourceUserData) != injectedMarker else { return }   // the control room's own keys are not the tester's
        if type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Escape) {
            escapeLock.lock(); let skip = escapeHandler; escapeLock.unlock()
            skip?()
        }
        guard let onEvent else { return }
        let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        if let leftOut, isLabs(type: type, at: event.location, now: now, leftOut: leftOut) { return }
        inputLock.lock(); let seen = inputHandler; inputLock.unlock()
        seen?(now)
        let at = HelperInputRules.unitPoint(global: event.location, display: display)
        let modifiers = HelperKeys.modifiers(from: event.flags)
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            guard let at else { return }
            let button: HostMouseButton = type == .leftMouseDown ? .left : type == .rightMouseDown ? .right : .middle
            onEvent(LoggedInput(kind: .click, x: at.x, y: at.y, button: button, modifiers: modifiers, hostSeconds: now))
        case .keyDown:
            guard let name = HelperKeys.name(forCode: CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))),
                  HelperKeys.shouldLog(name: name, modifiers: modifiers, secureInputOn: IsSecureEventInputEnabled()) else { return }
            onEvent(LoggedInput(kind: .key, key: name, down: true, modifiers: modifiers, hostSeconds: now))
        case .scrollWheel:
            guard let at else { return }
            onEvent(LoggedInput(kind: .scroll, x: at.x, y: at.y, hostSeconds: now))
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            guard let at, throttle.accept(t: now, x: at.x, y: at.y) else { return }
            onEvent(LoggedInput(kind: .move, x: at.x, y: at.y, hostSeconds: now))
        default: break
        }
    }

    /// The window under the pointer decides for the mouse, the app in front for the keyboard. A click looks at the
    /// windows as they are now; moves and scrolls, many a second, share a look for a tenth of a second.
    private func isLabs(type: CGEventType, at point: CGPoint, now: Double, leftOut: Int32) -> Bool {
        if type == .keyDown { return ThisMacRules.keyIsForLeftOut(front: NSWorkspace.shared.frontmostApplication?.processIdentifier, leftOut: leftOut) }
        let click = type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown
        if click || now - windows.at > 0.1 { windows = (now, RealActivityProbe.windows()) }
        return ThisMacRules.isOnLeftOut(point, windows: windows.list, leftOut: leftOut, own: getpid(), display: display,
                                        cursorLayer: Int(CGWindowLevelForKey(.cursorWindow)))
    }
}

final class HelperInputInjector: InputInjecting {
    private let source = CGEventSource(stateID: .combinedSessionState)

    var isTrusted: Bool { AXIsProcessTrusted() }

    func post(_ actions: [InjectAction]) {
        for action in actions {
            switch action {
            case .move(let p):
                emit(CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left))
            case let .button(button, down, at, clickCount, flags):
                let (type, cgButton): (CGEventType, CGMouseButton) = {
                    switch (button, down) {
                    case (.left, true): (.leftMouseDown, .left)
                    case (.left, false): (.leftMouseUp, .left)
                    case (.right, true): (.rightMouseDown, .right)
                    case (.right, false): (.rightMouseUp, .right)
                    case (.middle, true): (.otherMouseDown, .center)
                    case (.middle, false): (.otherMouseUp, .center)
                    }
                }()
                let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: at, mouseButton: cgButton)
                e?.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))
                if !flags.isEmpty { e?.flags = flags }
                emit(e)
            case let .drag(button, to, delta, clickCount, flags):
                let (type, cgButton): (CGEventType, CGMouseButton) = switch button {
                case .left: (.leftMouseDragged, .left)
                case .right: (.rightMouseDragged, .right)
                case .middle: (.otherMouseDragged, .center)
                }
                let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: to, mouseButton: cgButton)
                e?.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))
                e?.setIntegerValueField(.mouseEventDeltaX, value: Int64(delta.width.rounded()))
                e?.setIntegerValueField(.mouseEventDeltaY, value: Int64(delta.height.rounded()))
                if !flags.isEmpty { e?.flags = flags }
                emit(e)
            case let .scroll(at, wheelY, wheelX):
                let e = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 2, wheel1: wheelY, wheel2: wheelX, wheel3: 0)
                e?.location = at
                emit(e)
            case let .key(code, down, flags):
                let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
                e?.flags = flags
                emit(e)
            case .unicode(let text):
                let units = Array(text.utf16)
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                    e?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    emit(e)
                }
            }
        }
    }

    private func emit(_ e: CGEvent?) {
        guard let e else { return }
        e.setIntegerValueField(.eventSourceUserData, value: injectedMarker)
        guard AXIsProcessTrusted() else { return }          // posting without it makes macOS ask
        e.post(tap: .cghidEventTap)
    }
}

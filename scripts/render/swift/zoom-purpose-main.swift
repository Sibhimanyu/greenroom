// Off-screen render of the purpose step (ZoomPurposeRules, docs/specs/zoom-setup-assist.md R20): the bar (ZoomBarView)
// and the coach card (the real ZoomCoachScript on the Created apps mock) for the scope, keys, activation, done and
// check-failed states; light and dark. Asserts the card's text equals the CoachDrawing. Exits 1 on a failed assertion.
// Off-screen render of the Zoom window's coach (ZoomCoachScript, a renderer of a CoachDrawing) on a mock Zoom page
// (scripts/render/actor-mocks/created-apps.html). The real script runs in a WKWebView in a far-off-screen window:
// a ring around a control with the card, a card alone, a card beside an open dialog; light and dark. Asserts that
// the card's words come only from the CoachDrawing JSON (never from the page) and that the card's buttons post
// 'act' and 'hide' to window.webkit.messageHandlers.coach. Exits 1 on a failed assertion. Nothing is opened or focused.
import SwiftUI
import AppKit
import WebKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let mockDir = ProcessInfo.processInfo.environment["ACTOR_MOCKS"] ?? "scripts/render/actor-mocks"
func mock(_ name: String) -> String { try! String(contentsOfFile: "\(mockDir)/\(name).html", encoding: .utf8) }
let markURI: String? = {
    let path = ProcessInfo.processInfo.environment["COACH_MARK"] ?? "Branding/greenroom-mark/png/App-icon-64.png"
    guard let d = FileManager.default.contents(atPath: path) else { return nil }
    return "data:image/png;base64," + d.base64EncodedString()
}()
/// A window macOS never drags back on screen (a titled one at (-4000,-4000) is constrained onto the display).
final class OffscreenWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
func hex(_ c: Color) -> String {
    let n = NSColor(c).usingColorSpace(.sRGB)!
    return String(format: "#%02X%02X%02X", Int((n.redComponent * 255).rounded()), Int((n.greenComponent * 255).rounded()), Int((n.blueComponent * 255).rounded()))
}
let ringColor = hex(Brand.green), fillColor = hex(Brand.buttonFill)
var failures = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "PASS " : "FAIL ") + what); if !ok { failures += 1 } }

final class Messages: NSObject, WKScriptMessageHandler {
    var got: [String] = []
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { got.append("\(m.body)") }
}

@MainActor func eval(_ web: WKWebView, _ js: String) -> Any? {
    var result: Any?
    var done = false
    web.evaluateJavaScript(js, in: nil, in: .defaultClient) { r in
        switch r { case .success(let v): result = v; case .failure(let e): print("script error: \(e)") }
        done = true
    }
    while !done { spin(0.05) }
    return result
}

/// Records the coach's closed shadow root so the harness can read the card's text.
let spyRoots = "(function(){var o=Element.prototype.attachShadow;Element.prototype.attachShadow=function(i){var r=o.call(this,i);(window.__roots=window.__roots||[]).push(r);return r;};})();"
let cardText = "(function(){var r=window.__roots&&window.__roots[window.__roots.length-1];if(!r)return null;var c=r.querySelector('.card');if(!c||c.style.display==='none')return null;return JSON.stringify({count:r.querySelector('.count').textContent,title:r.querySelector('.title').textContent,why:r.querySelector('.why').textContent,status:r.querySelector('.status').style.display==='none'?null:r.querySelector('.status').textContent,button:r.querySelector('.do').style.display==='none'?null:r.querySelector('.do').textContent,spot:r.querySelector('.spot').style.display!=='none'});})()"
let click = { (cls: String) in "(function(){var r=window.__roots[window.__roots.length-1];r.querySelector('.\(cls)').click();return 'ok';})()" }

@MainActor func shootCard(_ drawing: CoachDrawing, file: String, dark: Bool, openDialog: String? = nil, expectRing: Bool, width: CGFloat = 1000, height: CGFloat = 620) {
    let handler = Messages()
    let config = WKWebViewConfiguration()
    config.userContentController.add(handler, contentWorld: .defaultClient, name: "coach")
    let web = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: config)
    let win = OffscreenWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
    win.contentView = web
    win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    win.hasShadow = false
    win.orderBack(nil)
    web.loadHTMLString(mock("created-apps"), baseURL: URL(string: "https://marketplace.zoom.us/user/build"))
    spin(1.0)
    if let d = openDialog { _ = eval(web, "document.getElementById('\(d)').style.display='block';") }
    _ = eval(web, spyRoots)
    _ = eval(web, ZoomCoachScript.source)
    let status = eval(web, ZoomCoachScript.call(ZoomCoachScript.json(drawing), ring: ringColor, mark: markURI, fill: fillColor))
    check(status as? String == "drawn", "\(file): coach drawn (\(status as? String ?? "?"))")
    spin(0.8)

    // The card's words are the drawing's, and only the drawing's.
    if let json = eval(web, cardText) as? String, let o = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] {
        let wantCount = drawing.counter.isEmpty ? "" : " \u{00B7} " + drawing.counter
        check(o["count"] as? String == wantCount && o["title"] as? String == drawing.title && o["why"] as? String == drawing.why
              && o["status"] as? String == drawing.status && o["button"] as? String == drawing.button,
              "\(file): card text equals the CoachDrawing exactly")
        check((o["spot"] as? Bool) == expectRing, "\(file): ring \(expectRing ? "drawn around the control" : "not drawn")")
    } else { check(false, "\(file): card found") }

    if drawing.button != nil {
        _ = eval(web, click("do")); spin(0.1)
        check(handler.got == ["act"], "\(file): the card button posts 'act' (\(handler.got))")
    }
    var snap: NSImage?
    var got = false
    web.takeSnapshot(with: nil) { image, _ in snap = image; got = true }
    while !got { spin(0.05) }
    if let tiff = snap?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
        try! png.write(to: URL(fileURLWithPath: "\(outDir)/\(file).png"))
    }
    _ = eval(web, click("hide")); spin(0.1)
    check(handler.got.last == "hide", "\(file): Hide tips posts 'hide'")
    check(eval(web, "window.__roots[window.__roots.length-1].host.isConnected") as? Bool == false, "\(file): Hide tips removes the coach")
    win.orderOut(nil)
}


import SwiftUI
struct Holder: View {
    let step: SetupStep?
    var signedIn: Bool? = true
    var working = false
    var autopilot: String? = nil
    var copied = false
    var failed = false
    @State var tips = true
    var body: some View {
        ZoomBarView(step: step, signedIn: signedIn, working: working, canGoBack: true, canGoForward: false, tipsOn: $tips, loadFailed: failed, copied: copied, autopilot: autopilot)
    }
}

@MainActor func shootBar(_ step: SetupStep?, _ file: String, width: CGFloat, dark: Bool, signedIn: Bool? = true, working: Bool = false, autopilot: String? = nil, copied: Bool = false, failed: Bool = false) {
    let v = Holder(step: step, signedIn: signedIn, working: working, autopilot: autopilot, copied: copied, failed: failed).frame(width: width, height: ZoomBarView.height)
        .background(Color(nsColor: .windowBackgroundColor))
    let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: width, height: ZoomBarView.height), styleMask: [.titled], backing: .buffered, defer: false)
    let host = NSHostingView(rootView: v)
    win.contentView = host
    win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    win.orderBack(nil); spin(0.6)
    host.layoutSubtreeIfNeeded()
    let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/\(file).png"))
    print("wrote \(file)")
    win.orderOut(nil)
}


let hid = "ZzZ_999-aaBBcc1122", mid = "AbC_123-xyZ789qrstuvw1"
let two = ["user:read:settings:admin", "user:update:settings:admin"]
func state(_ action: ZoomCheckAction, _ missing: [String] = two) -> ZoomPurposeState {
    ZoomPurposeRules.start(action, missingScopes: missing, ids: ZoomAppIDs(meeting: mid, hosting: hid))!
}
func line(_ id: String, _ status: ZoomCheckStatus, missing: [String] = []) -> ZoomCheckLine {
    ZoomCheckLine(id: id, title: id, status: status, detail: "Zoom refused the token", actions: missing.map { ZoomCheckButton(action: .copyScope($0)) })
}
let scopesState = state(.openScopesPage)
let oneLeft = ZoomPurposeRules.checked(scopesState, lines: [line("scope", .failed, missing: [two[1]])])
let done = ZoomPurposeRules.checked(scopesState, lines: [line("account", .passed)])
let keys = state(.openAppCredentials(.s2s))
let keysFailing = ZoomPurposeRules.checked(keys, lines: [line("account", .failed)])
let activate = state(.openApp(.s2s))
let cases: [(String, SetupStep)] = [
    ("scopes-on-page", ZoomPurposeRules.step(scopesState, address: .s2s(hid, .scopes))),
    ("scopes-away", ZoomPurposeRules.step(scopesState, address: nil)),
    ("scopes-one-left", ZoomPurposeRules.step(oneLeft, address: .s2s(hid, .scopes))),
    ("scopes-done", ZoomPurposeRules.step(done, address: .s2s(hid, .activation))),
    ("keys", ZoomPurposeRules.step(keys, address: .s2s(hid, .credentials))),
    ("keys-failing", ZoomPurposeRules.step(keysFailing, address: .s2s(hid, .credentials))),
    ("activate", ZoomPurposeRules.step(activate, address: .s2s(hid, .activation))),
]
MainActor.assumeIsolated {
    for dark in [false, true] {
        let tag = dark ? "dark" : "light"
        for c in cases {
            shootBar(c.1, "bar-\(c.0)-900-\(tag)", width: 900, dark: dark)
            shootCard(c.1.coach, file: "card-\(c.0)-\(tag)", dark: dark, expectRing: false)
        }
        shootBar(cases[0].1, "bar-scopes-working-900-\(tag)", width: 900, dark: dark, working: true)
        shootBar(cases[0].1, "bar-scopes-copied-900-\(tag)", width: 900, dark: dark, copied: true)
        shootBar(cases[0].1, "bar-scopes-on-page-1400-\(tag)", width: 1400, dark: dark)
    }
    print(failures == 0 ? "zoom-purpose: all passed" : "zoom-purpose: \(failures) FAILED")
    if failures > 0 { exit(1) }
}

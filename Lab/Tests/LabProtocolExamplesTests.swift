//
//  LabProtocolExamplesTests.swift
//
//  `Agent/protocol-examples/`: the messages the agent, the website and this app share. Every laptop-to-Mac example is
//  read with the app's own readers, and every message the Mac sends is made with the app's own writers.
//
import XCTest

final class LabProtocolExamplesTests: XCTestCase {
    private func file(_ name: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Agent/protocol-examples/\(name)").standardized
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func text(_ o: Any) throws -> String { String(decoding: try JSONSerialization.data(withJSONObject: o), as: UTF8.self) }
    private func object(_ s: String) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any]) }

    /// Read by one of the two readers a member's control stream has.
    private func read(_ text: String) -> Bool {
        if LabMemberSays.parse(text) != nil { return true }
        switch LabAgentMessage.parse(text) {
        case nil, .unknown?: return false
        default: return true
        }
    }

    func testEveryMessageOfTheLaptopIsRead() throws {
        let file = try file("laptop-to-page.json")
        for message in try XCTUnwrap(file["good"] as? [[String: Any]]) {
            XCTAssertTrue(read(try text(message)), "\(message["type"] ?? "")")
        }
        for bad in try XCTUnwrap(file["bad"] as? [[String: Any]]) {
            XCTAssertFalse(read(try XCTUnwrap(bad["text"] as? String)), "\(bad["name"] ?? "")")
        }
    }

    /// What the app makes for an example; nil for what a Mac does not send.
    private func sent(_ name: String, _ m: [String: Any]) throws -> String? {
        func d(_ k: String) -> Double { (m[k] as? NSNumber)?.doubleValue ?? 0 }
        func s(_ k: String) -> String { m[k] as? String ?? "" }
        let points = ((m["points"] as? [[String: Double]]) ?? []).map { UnitPoint(x: $0["x"] ?? 0, y: $0["y"] ?? 0) }
        let modifiers = m["modifiers"] as? [String] ?? []
        func click() throws -> HostMessage {
            .controlClick(x: d("x"), y: d("y"), button: try XCTUnwrap(HostMouseButton(rawValue: s("button"))),
                          action: try XCTUnwrap(HostButtonAction(rawValue: s("action"))), modifiers: modifiers)
        }
        switch s("type") {
        case "permit": return LabWire.permit(s("permit"))
        case "control.click": return LabWire.host(try click())
        case "control.move": return LabWire.host(.controlMove(x: d("x"), y: d("y")))
        case "control.scroll": return LabWire.host(.controlScroll(x: d("x"), y: d("y"), dx: d("dx"), dy: d("dy")))
        case "control.key": return LabWire.host(.controlKey(key: s("key"), down: m["down"] as? Bool ?? false, modifiers: modifiers))
        case "control.hold": return LabHeld().message
        case "control.release_all": return LabHeld.releaseAll
        case "pointer.move": return LabWire.host(.pointerMove(x: d("x"), y: d("y")))
        case "pointer.click": return LabWire.host(.pointerClick(x: d("x"), y: d("y")))
        case "pointer.hide": return LabWire.host(.pointerHide)
        case "mark.begin": return LabWire.host(.markBegin(id: s("id"), tool: try XCTUnwrap(HostTool(rawValue: s("tool"))), color: s("color"), points: points))
        case "mark.points": return LabWire.host(.markPoints(id: s("id"), points: points))
        case "mark.end": return LabWire.host(.markEnd(id: s("id")))
        case "mark.erase": return LabWire.host(.markErase(id: s("id")))
        case "mark.clear": return LabWire.host(.markClear)
        case "device.set_volume": return LabWire.host(.deviceSetVolume(level: d("level"), muted: m["muted"] as? Bool ?? false))
        case "device.set_brightness": return LabWire.host(.deviceSetBrightness(level: d("level")))
        case "device.set_bluetooth": return LabWire.host(.deviceSetBluetooth(on: m["on"] as? Bool ?? false))
        case "talk.on": return LabWire.host(.talkOn)
        case "talk.off": return LabWire.host(.talkOff)
        case "identify": return LabWire.identify(testerLabel: "")
        case "command": return LabWire.host(.command(LabCommand.powerMode(s("mode")).request(id: s("request_id"))))
        case "heat": return LabMemberRules.heatOn
        case "permission.ask": return LabMemberRules.permissionAsk(s("permission"))
        // The page's alone: a Mac opens media connections of its own, and its gaze calibration is not offered in a lab.
        case "streams", "keyframe", "calibrate": return nil
        default:
            XCTFail("A message nobody has said whether the Mac sends: \(name)")
            return nil
        }
    }

    func testEveryMessageTheMacSendsIsTheExample() throws {
        let file = try file("page-to-laptop.json")
        for example in try XCTUnwrap(file["good"] as? [[String: Any]]) {
            let name = example["name"] as? String ?? "", message = try XCTUnwrap(example["message"] as? [String: Any])
            guard let made = try sent(name, message) else { continue }
            let n = (message["n"] as? NSNumber)?.intValue ?? 0, at = (message["at"] as? NSNumber)?.intValue ?? 0
            var mine = try object(LabMemberRules.stamp(made, n: n, atMs: at))
            // The laptop reads no label from a member; a paired Mac sends one.
            if mine["type"] as? String == "identify" { mine["tester_label"] = nil }
            // No modifiers held is written as no list; the laptop reads both (the file's own `before` messages have none).
            if mine["modifiers"] == nil, (message["modifiers"] as? [String])?.isEmpty == true { mine["modifiers"] = [String]() }
            XCTAssertEqual(mine as NSDictionary, message as NSDictionary, name)
        }
    }

    func testWhatOnlyAMacsConnectionCarries() throws {
        let file = try file("mac-session.json")
        let open = try XCTUnwrap(file["open"] as? [String: Any])
        for message in try XCTUnwrap(open["good"] as? [[String: Any]]) {
            let made = LabWire.open(stream: message["stream"] as? String ?? "", hostID: message["host_id"] as? String ?? "",
                                    hostName: message["host_name"] as? String ?? "", sessionID: message["session_id"] as? String,
                                    permit: message["permit"] as? String)
            XCTAssertEqual(try object(made) as NSDictionary, message as NSDictionary)
        }
        let told = try XCTUnwrap(file["to_mac"] as? [[String: Any]])
        for message in told { XCTAssertTrue(read(try text(message)), "\(message["type"] ?? "")") }
        let toLaptop = try XCTUnwrap((file["to_laptop"] as? [String: Any])?["good"] as? [[String: Any]])
        for message in toLaptop {
            let made: String
            switch message["type"] as? String {
            case "permit": made = LabMemberRules.stamp(LabWire.permit(message["permit"] as? String ?? ""), n: 1, atMs: 0)
            case "clock.ping": made = LabWire.clockPing(id: 7, t1: 1)
            default: XCTFail("Not written by the Mac: \(message)"); continue
            }
            var mine = try object(made)
            mine["at"] = nil
            XCTAssertEqual(mine as NSDictionary, message as NSDictionary)
        }
    }
}

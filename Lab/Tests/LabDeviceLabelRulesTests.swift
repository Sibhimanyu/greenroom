import XCTest

final class LabDeviceLabelRulesTests: XCTestCase {
    private func short(_ os: String?, _ model: String? = nil, _ chip: String? = nil, _ version: String? = nil) -> String {
        LabDeviceLabelRules.label(os: os, modelName: model, chip: chip, osVersion: version).short
    }

    func testMac() {
        XCTAssertEqual(short("macos", "MacBook Air (13-inch, M3, 2024)", "Apple M3", "15.2"), "MacBook Air \u{00B7} M3")
        XCTAssertEqual(short("macOS", "MacBook Pro (16-inch, 2023)", "Apple M3 Pro"), "MacBook Pro \u{00B7} M3 Pro")
        XCTAssertEqual(short("macos", "MacBook Pro 14\u{2033}", "Apple M2"), "MacBook Pro \u{00B7} M2")
        XCTAssertEqual(short("macos", "Mac mini (2024)", "Apple M4"), "Mac mini \u{00B7} M4")
        XCTAssertEqual(short("macos", "iMac (24-inch, 2021)", nil), "iMac")
        XCTAssertEqual(short("macos", "MacBook Pro (13-inch, 2019)", "Intel(R) Core(TM) i5-8259U CPU @ 2.30GHz"), "MacBook Pro \u{00B7} Intel i5")
        XCTAssertEqual(short("macos", nil, "Apple M3"), "Mac \u{00B7} M3")
        XCTAssertEqual(short("macos"), "Mac")
        XCTAssertEqual(short("macos", "", ""), "Mac")
    }

    func testWindows() {
        XCTAssertEqual(short("windows", "Latitude 5420", "Intel(R) Core(TM) i7-1165G7", "Windows 11 Pro 23H2"), "Windows 11 \u{00B7} Intel i7")
        XCTAssertEqual(short("windows", nil, "11th Gen Intel(R) Core(TM) i7-1165G7 @ 2.80GHz", "10.0.22631"), "Windows 11 \u{00B7} Intel i7")
        XCTAssertEqual(short("windows", nil, "AMD Ryzen 7 5800U with Radeon Graphics"), "Windows \u{00B7} Ryzen 7")
        XCTAssertEqual(short("windows", nil, "AMD Ryzen 7 5800U", "10.0.19045"), "Windows 10 \u{00B7} Ryzen 7")
        XCTAssertEqual(short("windows", nil, "Intel(R) Core(TM) Ultra 7 155H", "11"), "Windows 11 \u{00B7} Intel Ultra 7")
        XCTAssertEqual(short("Windows 11"), "Windows 11")
        XCTAssertEqual(short("windows"), "Windows PC")
        XCTAssertEqual(short("Windows", nil, nil, ""), "Windows PC")
    }

    func testLinux() {
        XCTAssertEqual(short("linux", nil, "AMD Ryzen 5 7600 6-Core Processor", "Ubuntu 24.04.1 LTS"), "Ubuntu 24.04 \u{00B7} Ryzen 5")
        XCTAssertEqual(short("linux", nil, "Intel(R) Xeon(R) CPU E5-2680 v4", "Debian GNU/Linux 12 (bookworm)"), "Debian 12 \u{00B7} Intel Xeon")
        XCTAssertEqual(short("linux", nil, nil, "Fedora Linux 41 (Workstation Edition)"), "Fedora 41")
        XCTAssertEqual(short("linux", nil, "Intel(R) Core(TM) i3-10110U", "6.8.0-45-generic"), "Linux \u{00B7} Intel i3")
        XCTAssertEqual(short("linux"), "Linux PC")
    }

    func testUnknown() {
        XCTAssertEqual(short(nil), "Computer")
        XCTAssertEqual(short(""), "Computer")
        XCTAssertEqual(short("freebsd", "ThinkPad X1", "Intel i7"), "Computer")
    }

    func testFamily() {
        XCTAssertEqual(LabDeviceLabelRules.family(os: "Darwin"), .mac)
        XCTAssertEqual(LabDeviceLabelRules.family(os: nil, modelName: "MacBook Air"), .mac)
        XCTAssertEqual(LabDeviceLabelRules.family(os: nil, osVersion: "Ubuntu 22.04"), .linux)
        XCTAssertEqual(LabDeviceLabelRules.family(os: "Windows 11"), .windows)
    }

    func testCPUNames() {
        XCTAssertEqual(LabDeviceLabelRules.cpuName("AMD Ryzen AI 9 HX 370"), "Ryzen AI 9")
        XCTAssertEqual(LabDeviceLabelRules.cpuName("Snapdragon(R) X Elite - X1E80100"), "Snapdragon X Elite")
        XCTAssertEqual(LabDeviceLabelRules.cpuName("Intel(R) Celeron(R) N4020 CPU @ 1.10GHz"), "Intel Celeron")
        XCTAssertNil(LabDeviceLabelRules.cpuName("Some Very Long Unheard Of Silicon 9000"))
        XCTAssertNil(LabDeviceLabelRules.cpuName("  "))
    }

    func testSystemLine() {
        XCTAssertEqual(LabDeviceLabelRules.systemLine(system: "macOS", osVersion: "15.2"), "macOS 15.2")
        XCTAssertEqual(LabDeviceLabelRules.systemLine(system: "Windows", osVersion: "Windows 11 Pro"), "Windows 11 Pro")
        XCTAssertEqual(LabDeviceLabelRules.systemLine(system: "Windows", osVersion: "10.0.22631"), "Windows 11 (10.0.22631)")
        XCTAssertEqual(LabDeviceLabelRules.systemLine(system: "Linux", osVersion: "Ubuntu 24.04"), "Ubuntu 24.04")
        XCTAssertEqual(LabDeviceLabelRules.systemLine(system: "Linux", osVersion: nil), "Linux")
        XCTAssertNil(LabDeviceLabelRules.systemLine(system: "", osVersion: nil))
    }
}

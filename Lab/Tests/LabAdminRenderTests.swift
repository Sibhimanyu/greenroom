//
//  Draws each Admin screen off screen with made-up data, for comparing with the drawings. Nothing is put on a screen.
//  Runs only when asked: TEST_RUNNER_LAB_ADMIN_RENDERS=<folder> xcodebuild test -only-testing:GreenroomLabTests/LabAdminRenderTests
//

import AppKit
import SwiftUI
import XCTest

@MainActor
final class LabAdminRenderTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        guard let path = ProcessInfo.processInfo.environment["LAB_ADMIN_RENDERS"] else { throw XCTSkip("renders are made when asked") }
        folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // LabFont reads the font beside the repo's sources.
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        FileManager.default.changeCurrentDirectoryPath(repo.path)
        XCTAssertTrue(LabFont.isAvailable)
    }

    private func draw<V: View>(_ name: String, _ size: CGSize, _ view: V) throws {
        for (suffix, appearance) in [("", NSAppearance.Name.aqua), ("-dark", .darkAqua)] {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(LabColor.surface))
            let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            window.contentView = host
            host.frame = CGRect(origin: .zero, size: size)
            for _ in 0..<5 {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + suffix + ".png"))
            window.contentView = nil
        }
    }

    private let page = CGSize(width: 1512, height: 815)

    private func over<V: View>(_ model: LabAdminModel, _ dialog: V) -> some View {
        ZStack {
            LabAdminFrame(model: model)
            LabColor.sheetScrim
            dialog.labBase().clipShape(RoundedRectangle(cornerRadius: LabRadius.panel))
        }
    }

    func testRenders() async throws {
        let stub = LabAdminSample.stub()
        let model = LabAdminSample.model(stub)
        await model.load(.requests)
        try draw("23-admin-requests", page, LabAdminFrame(model: model))
        try draw("23b-requests-small", CGSize(width: 960, height: 640), LabAdminFrame(model: model))
        try draw("23c-change-dates", page, over(model, LabAdminSheetView(model: model, sheet: .changeDates(model.requests[1]))))

        model.tab = .calendar
        await model.load(.calendar)
        try draw("24-admin-calendar", page, LabAdminFrame(model: model))
        let sheet = LabAdminScheduleSheet(model: model, email: "divya@example.com", chosen: ["l2", "l3"], from: LabAdminSample.at(1, 4),
                                          to: LabAdminSample.at(1, 5), hours: (14 * 60, 17 * 60), about: "Returns page")
        try draw("25-admin-schedule-sheet", page, over(model, sheet))
        var booking = model.bookings.first { $0.booking == "b10" }!
        booking.scheduledBy = "arun@example.com"
        booking.scheduledByName = "Arun"
        try draw("26-admin-move-booking", page, ZStack {
            LabAdminFrame(model: model)
            LabAdminBookingCard(model: model, booking: booking, laptop: "Lab-02", close: {})
                .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.card))
                .overlay(RoundedRectangle(cornerRadius: LabRadius.card).strokeBorder(LabColor.line))
                .shadow(color: LabColor.shadow, radius: 18, y: 10)
        })
        try draw("26c-change-booking", page, over(model, LabAdminSheetView(model: model, sheet: .change(booking))))
        try draw("26b-give", page, over(model, LabAdminSheetView(model: model, sheet: .give(booking))))

        model.tab = .laptops
        await model.load(.laptops)
        try draw("27-admin-laptops", page, LabAdminFrame(model: model))
        try draw("27b-laptops-small", CGSize(width: 960, height: 640), LabAdminFrame(model: model))
        try draw("29-admin-add-laptop-1-install", page, over(model, LabAdminAddLaptopSheet(model: model)))
        let flow = LabAdminAddFlow(model: model)
        flow.stage = .code
        flow.digits = "482913"
        try draw("30-admin-add-laptop-2-code", page, over(model, LabAdminAddLaptopSheet(model: model, flow: flow)))

        await model.open(laptop: "l5")
        try draw("28-admin-one-laptop", page, LabAdminFrame(model: model))
        // M3: with recordings still on it, while the count is read, and when it cannot be.
        for (name, status, body) in [("28b-remove-asks", 200, #"{"unsent":0}"#), ("28c-remove-unsent", 200, #"{"unsent":2}"#),
                                     ("28e-remove-unknown", 503, #"{"error":"x","code":"not_ready"}"#)] {
            stub.answer("GET /p1/laptops/l5/unsent", status, body)
            model.askRemoveLaptop("l5", name: "Lab-05")
            if name == "28b-remove-asks" { try draw("28d-remove-checking", page, over(model, LabAdminSheetView(model: model, sheet: model.sheet!))) }
            try await Task.sleep(nanoseconds: 300_000_000)
            try draw(name, page, over(model, LabAdminSheetView(model: model, sheet: model.sheet!)))
        }
        stub.answer("GET /p1/unsent", 200, #"{"unsent":3}"#)
        model.askDeleteLab()
        try await Task.sleep(nanoseconds: 300_000_000)
        try draw("33b-delete-lab-unsent", page, over(model, LabAdminSheetView(model: model, sheet: .deleteLab)))
        model.sheet = nil
        await model.open(laptop: nil)

        // LA10: a laptop without a permission.
        var without = LabAdminSample.laptops
        var list = without["laptops"] as! [[String: Any]]
        list[0]["state"] = "not_ready"
        list[0]["problem"] = "accessibility"
        list[0]["missing"] = ["accessibility", "input"]
        without["laptops"] = list
        stub.answer("GET /p1/laptops", 200, String(decoding: try JSONSerialization.data(withJSONObject: without), as: UTF8.self))
        model.tab = .laptops
        await model.load(.laptops)
        try draw("27c-laptops-not-ready", page, LabAdminFrame(model: model))

        model.tab = .people
        await model.load(.people)
        try draw("31-admin-people", page, LabAdminFrame(model: model))
        try draw("31b-people-small", CGSize(width: 960, height: 640), LabAdminFrame(model: model))
        try draw("31c-add-admin", page, over(model, LabAdminSheetView(model: model, sheet: .addAdmin)))
        stub.answer("GET /p1/people", 200, String(decoding: try JSONSerialization.data(withJSONObject: LabAdminSample.peopleWithoutHosts), as: UTF8.self))
        await model.load(.people)
        try draw("31d-people-no-hosts", page, LabAdminFrame(model: model))
        try draw("33-lab-settings", page, over(model, LabAdminSheetView(model: model, sheet: .settings)))

        model.tab = .history
        await model.load(.history)
        try draw("32-admin-history", page, LabAdminFrame(model: model))
    }
}

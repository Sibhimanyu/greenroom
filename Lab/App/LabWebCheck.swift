//
//  LabWebCheck.swift
//
//  Whether a take's website data is right, said from the data itself (docs/specs/lab.md R52): holes, events out of order,
//  and the clicks of `web.json` against those of `pointer.json`, which travel by different roads (the page, and the
//  input log of the tester's machine). A web click's place on the display comes from the view then on screen; when the two
//  logs agree on when and where, the time mapping and the placing are right. Pure; tested in Lab/Tests/LabWebDataTests.swift.
//
import Foundation

enum LabWebCheck {
    /// How far apart the two logs may stamp one click (the page hears it on release, the input log on press).
    static let timeSlackMs = 600
    /// How far apart they may place it, as a share of the display's width and height.
    static let placeSlack = 0.02
    /// A hole: this long with a click in the input log and nothing from the page or the app in front.
    static let gapMs = 10_000

    struct Result: Equatable {
        var webEvents = 0
        var activityEvents = 0
        var outOfOrder = 0
        /// Stretches of take time, `gapMs` or longer, that had pointer clicks but no event at all.
        var gaps: [ClosedRange<Int>] = []
        /// Visits with events but no start, and answers to a click that is not there.
        var unstartedVisits = 0
        var strayAnswers = 0
        /// Made with the mouse.
        var webClicks = 0
        /// Made with the keyboard: the pointer log has none of these.
        var keyClicks = 0
        var pointerClicks = 0
        /// Web clicks matching a pointer click in time and place.
        var agree = 0
        /// Matching in time only: the placing is wrong.
        var elsewhere = 0
        /// No pointer click near in time (a lost log).
        var unmatched = 0
        /// No view to place it by.
        var unplaced = 0

        /// For the log: counts only, never content.
        var summary: String {
            "\(webEvents) web and \(activityEvents) activity events, \(outOfOrder) out of order, \(gaps.count) gaps, "
                + "\(unstartedVisits) visits without a start, \(strayAnswers) stray answers; clicks \(webClicks) web (and \(keyClicks) by keyboard), "
                + "\(pointerClicks) pointer: \(agree) agree, \(elsewhere) elsewhere, \(unmatched) unmatched, \(unplaced) unplaced"
        }
    }

    /// Where on the display (0 to 1) a page point was, from the page view then on screen.
    static func place(xy: [Double], rect: [Double], screen: [Double]) -> (x: Double, y: Double)? {
        guard xy.count == 2, rect.count == 4, screen.count == 4, rect[2] > 0, rect[3] > 0 else { return nil }
        return (screen[0] + (xy[0] - rect[0]) / rect[2] * screen[2], screen[1] + (xy[1] - rect[1]) / rect[3] * screen[3])
    }

    /// `web` and `activity` in the order they were written (`LabWebStore.load(asWritten: true)`).
    static func run(web: LabWebFile?, activity: LabActivityFile?, pointer: LabPointerTrack?) -> Result {
        var out = Result()
        let webEvents = web?.events ?? [], activityEvents = activity?.events ?? []
        out.webEvents = webEvents.count
        out.activityEvents = activityEvents.count
        out.outOfOrder = backwards(webEvents.map(\.t)) + backwards(activityEvents.map(\.t))

        let ordered = LabWebStore.inOrder(webEvents, by: \.t)
        let started = Set(ordered.filter { $0.kind == "visit.start" }.map(\.visit))
        out.unstartedVisits = Set(ordered.map(\.visit)).subtracting(started).subtracting([""]).count
        let clickTimes = Set(ordered.filter { $0.kind == "click" }.map(\.t))
        out.strayAnswers = ordered.filter { $0.kind == "answer" && !($0.of.map(clickTimes.contains) ?? false) }.count

        let pointerClicks = (pointer?.clicks ?? []).sorted { $0.t < $1.t }
        out.pointerClicks = pointerClicks.count
        let times = (webEvents.map(\.t) + activityEvents.map(\.t)).sorted()
        if !times.isEmpty || !pointerClicks.isEmpty {
            let end = max(times.last ?? 0, pointerClicks.last?.t ?? 0)
            var before = 0
            for t in times + [end] {
                if t - before >= gapMs, pointerClicks.contains(where: { $0.t > before + timeSlackMs && $0.t < t - timeSlackMs }) {
                    out.gaps.append(before...t)
                }
                before = max(before, t)
            }
        }

        var views: [String: LabWebEvent] = [:]
        var used = Set<Int>()
        for e in ordered {
            if e.kind == "view", e.box == nil { views[e.visit] = e }
            guard e.kind == "click" else { continue }
            guard e.button != "key" else { out.keyClicks += 1; continue }
            out.webClicks += 1
            var spot: (x: Double, y: Double)?
            if let xy = e.xy, let view = views[e.visit], let rect = view.rect, let screen = view.screen {
                spot = place(xy: xy, rect: rect, screen: screen)
            }
            let near = pointerClicks.indices.filter { !used.contains($0) && abs(pointerClicks[$0].t - e.t) <= timeSlackMs }
            let there = spot.flatMap { spot in
                near.filter { abs(pointerClicks[$0].x - spot.x) <= placeSlack && abs(pointerClicks[$0].y - spot.y) <= placeSlack }
                    .min { abs(pointerClicks[$0].t - e.t) < abs(pointerClicks[$1].t - e.t) }
            }
            if let there { used.insert(there); out.agree += 1 }
            else if near.isEmpty { out.unmatched += 1 }
            else if spot == nil { out.unplaced += 1 }
            else { out.elsewhere += 1 }
        }
        return out
    }

    private static func backwards(_ times: [Int]) -> Int { zip(times, times.dropFirst()).filter { $1 < $0 }.count }

    /// After a take: one line in lab.log for each machine that has a web log.
    static func report(take: URL, folders: [String]) {
        for folder in folders.sorted() {
            guard let web = LabWebStore.load(device: folder, for: take, asWritten: true) else { continue }
            let result = run(web: web, activity: LabWebStore.loadActivity(device: folder, for: take, asWritten: true),
                             pointer: LabPointerStore.load(device: folder, for: take))
            LabLog.log("web check \(folder): \(result.summary)")
        }
    }
}

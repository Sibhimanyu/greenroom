//
//  LabLiveRecordRules.swift
//
//  Recording in a lab's session (CR46): the laptop records, by the server's order, and this Mac writes nothing. What the
//  button is, what is said about a recording and about its upload. The words are the website's
//  (`server/lab/web/live/live-rules.js`, `web/upload-words.js`); a test holds the two together.
//
import Foundation

/// The Record button of a laptop that records itself.
struct LabLiveRecordButton: Equatable {
    var words: String
    /// What a press sends.
    var on = true
    var disabled = false
    var why: String?
    var stop = false
    /// An order the laptop has not answered: pressing takes it back.
    var cancel = false
}

/// One recording of an ended session.
struct LabLiveUploadLine: Equatable {
    var words: String
    var warn = false
    /// "workdrive" or "permission" when putting it right is this person's.
    var need = ""
}

enum LabLiveRecordRules {
    /// A laptop that has not said it records, this long after Record (ms).
    static let unanswered: Double = 20000
    static let check = "Check that it is awake and has internet."
    static let savedOnMac = "This one is saved on your Mac."

    /// Said on the start page of a host who cannot record yet, in the website's words.
    static func needs(workdrive: Bool?, uploads: Bool?) -> String? {
        if workdrive == false { return "Connect WorkDrive before you record. Recordings go to the host\u{2019}s WorkDrive." }
        if uploads == false { return "Allow uploads before you record. Each laptop then sends its recordings straight to your WorkDrive: it can add files there, not see yours." }
        return nil
    }

    static func onLaptop(_ name: String) -> String { "\(name) records on the laptop. Press Record in its window." }

    static func unanswered(_ rec: LabLiveRec?, now: Double) -> Bool {
        rec?.state == "starting" && (rec?.asked).map { now - $0 >= unanswered } == true
    }

    static func notRecording(_ name: String) -> String { "Not recording: \(name) has not answered" }

    static func time(_ ms: Double) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "h:mm a"
        return f.string(from: Date(timeIntervalSince1970: ms / 1000))
    }

    static func lost(_ name: String, asleep: Bool, lostAt: Double?) -> String {
        if asleep { return LabWords.asleep(name) }
        let since = lostAt.flatMap { $0 > 0 ? " since \(time($0))" : nil } ?? ""
        return "\(name) has not been heard\(since)"
    }

    static func button(_ l: LabLiveLaptop, now: Double) -> LabLiveRecordButton {
        let state = l.rec?.state ?? "off"
        if unanswered(l.rec, now: now) { return LabLiveRecordButton(words: "Cancel recording", on: false, cancel: true) }
        if state == "starting" { return LabLiveRecordButton(words: "Starting\u{2026}", disabled: true) }
        if state == "stopping" { return LabLiveRecordButton(words: "Saving\u{2026}", on: false, disabled: true) }
        if state == "on" { return LabLiveRecordButton(words: "Stop recording", on: false, stop: true) }
        var why: String?
        if !l.connected { why = "\(lost(l.name, asleep: l.asleep == true, lostAt: l.lostAt)). \(check)" }
        else if !(l.finishing ?? "").isEmpty { why = finishing(l) }
        return LabLiveRecordButton(words: "Record", disabled: why != nil, why: why)
    }

    private static let problems = [
        "disk": "its disk is nearly full", "camera": "the camera is not allowed or not found", "mic": "the microphone is not allowed or not found",
        "screen": "screen recording is not allowed", "permission": "a permission is missing on the laptop", "no_answer": "the laptop did not answer",
        "other": "something went wrong on the laptop",
    ]

    static func problem(_ l: LabLiveLaptop) -> String? {
        guard let p = l.rec?.problem, !p.isEmpty else { return nil }
        return "The recording on \(l.name) stopped or did not start: \(problems[p] ?? problems["other"]!)."
    }

    static func finishing(_ l: LabLiveLaptop) -> String? {
        switch l.finishing ?? "" {
        case "freed": return "An admin is freeing \(l.name) up. Its recording is saved first, then it leaves."
        case "time": return "The time on \(l.name) has run out. Nothing new starts; it leaves when its recording is saved."
        case "removed": return "\(l.name) was removed from the lab."
        default: return nil
        }
    }

    /// "Lab-01 has 8 GB left."
    static func lowDisk(_ name: String, freeBytes: Double) -> String { LabWords.lowDisk(name, freeBytes: freeBytes) }

    /// What is wrong with recording this laptop, most pressing first.
    static func notice(_ l: LabLiveLaptop, now: Double) -> String? {
        if unanswered(l.rec, now: now) { return notRecording(l.name) }
        if !l.connected, (l.rec?.state ?? "off") != "off" { return "\(lost(l.name, asleep: l.asleep == true, lostAt: l.lostAt)). \(check)" }
        return problem(l) ?? finishing(l) ?? l.freeBytes.map { lowDisk(l.name, freeBytes: $0) }
    }

    /// "Recording 4:12", "Starting…", "Saving…"; nil when nothing records.
    static func chip(_ l: LabLiveLaptop, now: Double) -> String? {
        switch l.rec?.state ?? "off" {
        case "on": return "Recording " + clock(l.rec, now: now)
        case "starting": return unanswered(l.rec, now: now) ? "No answer" : "Starting\u{2026}"
        case "stopping": return "Saving\u{2026}"
        default: return nil
        }
    }

    /// "4:12" into the take.
    static func clock(_ rec: LabLiveRec?, now: Double) -> String {
        guard rec?.state == "on", let since = rec?.since, since > 0 else { return "" }
        return LabConsoleRules.clock(ms: Int(max(0, now - since)))
    }

    /// "Record both", "Record all 3": the laptops that could start now, when there is more than one.
    static func recordAll(_ laptops: [LabLiveLaptop], now: Double) -> (ids: [String], words: String)? {
        let list = laptops.filter { ($0.rec?.state ?? "off") == "off" && !button($0, now: now).disabled }.map(\.laptop)
        return list.count > 1 ? (list, list.count == 2 ? "Record both" : "Record all \(list.count)") : nil
    }

    static func stopTitle(_ name: String) -> String { "Stop recording \(name)?" }
    static func stopWords(tester: String?) -> String { "\(tester.map { "\($0)\u{2019}s" } ?? "The") recording is saved on the laptop." }

    /// What ending the session does to the recordings, as the website's question says it.
    static func endWords(_ snapshot: LabLiveSnapshot) -> [String] {
        func who(_ l: LabLiveLaptop) -> String { l.tester.map { "\($0) on \(l.name)" } ?? l.name }
        let running = snapshot.laptops.filter { ($0.rec?.state ?? "off") != "off" }
        let begun = running.filter { ($0.rec?.since ?? 0) > 0 }
        let saved = begun.filter(\.connected)
        let list = LabLaptopsRules.names
        var out: [String] = []
        if !saved.isEmpty {
            let what = saved.count == 1 ? "The recording is" : saved.count == 2 ? "Both recordings are" : "All \(saved.count) recordings are"
            out.append("\(what) stopped and saved: \(list(saved.map(who))).")
            out.append("Then \(saved.count == 1 ? "it uploads" : "they upload") to the host\u{2019}s WorkDrive.")
        }
        for l in begun where !l.connected { out.append("\(lost(l.name, asleep: l.asleep == true, lostAt: l.lostAt)). Its recording stops and is saved when it is back.") }
        let never = running.filter { ($0.rec?.since ?? 0) <= 0 }
        if !never.isEmpty {
            out.append("Nothing was recorded on \(list(never.map(\.name))): \(never.count == 1 ? "it has" : "they have") not begun to record.")
        } else if begun.isEmpty {
            out.append("Nothing is being recorded now.")
        }
        // Everybody else in the session is put out of it.
        let others = snapshot.crew.filter { $0.email != snapshot.you.email }
            .map { $0.name.isEmpty ? String($0.email.prefix { $0 != "@" }) : $0.name }
        if !others.isEmpty { out.append("\(list(others)) \(others.count == 1 ? "is" : "are") disconnected.") }
        return out
    }

    static func sectionName(_ s: LabLiveSection) -> String {
        if !s.name.isEmpty { return s.name }
        return "Section \(s.n)"
    }

    /// Where a finished recording is on its way to WorkDrive.
    static func upload(_ take: LabLiveTake, me: String) -> LabLiveUploadLine {
        let u = take.upload ?? LabLiveUpload(state: "waiting")
        let mine = take.owner?.email == me
        let first = (take.owner?.name ?? "").split(separator: " ").first.map(String.init) ?? "the owner"
        if u.state == "done" { return LabLiveUploadLine(words: u.recording != nil ? "Uploaded" : "Uploaded to \(mine ? "your" : "\(first)\u{2019}s") WorkDrive") }
        let laptop = take.laptopName.isEmpty ? "the laptop" : take.laptopName
        let percent = (u.percent ?? 0) > 0 ? min(100, Int((u.percent ?? 0).rounded())) : nil
        let need = u.state == "problem" && (u.why == "workdrive" || u.why == "permission") ? u.why! : ""
        let kept = "It stays on \(laptop) until then."
        func line(_ title: String, _ more: String = "", warn: Bool = false) -> LabLiveUploadLine {
            LabLiveUploadLine(words: more.isEmpty ? title : "\(title). \(more)", warn: warn, need: mine ? need : "")
        }
        if need == "workdrive" { return line(mine ? "Connect WorkDrive again" : "\(first) must connect WorkDrive again", kept, warn: true) }
        if need == "permission" { return line(mine ? "Allow uploads" : "\(first) must allow uploads", kept, warn: true) }
        if u.removed == true { return line("\(laptop) was removed from the lab", "Its recording is still on that laptop.", warn: true) }
        if u.offline == true {
            let next = percent.map { "Wake it and it carries on from \($0)%." } ?? (u.state == "waiting" ? "Wake it and the upload starts." : "Wake it and the upload carries on.")
            return line("\(laptop) is offline", next, warn: true)
        }
        switch u.state == "problem" ? u.why ?? "" : u.state {
        case "uploading": return line(percent.map { "Uploading \($0)%" } ?? "Uploading")
        case "stalled": return line("Upload paused", "\(laptop) has sent nothing for a while. It tries again by itself.", warn: true)
        case "failed": return line("The upload did not finish", "\(laptop) tries again by itself.", warn: true)
        default: return line("Getting ready on \(laptop)", "The upload starts by itself.")
        }
    }

    /// Worth asking again soon.
    static func moving(_ take: LabLiveTake) -> Bool {
        guard let u = take.upload else { return true }
        return (u.state == "waiting" || u.state == "uploading") && u.offline != true && u.removed != true
    }
}

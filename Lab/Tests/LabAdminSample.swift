//
//  LabAdminSample.swift
//
//  Made-up admin answers and a stub of the labs server, for the Admin tests and renders. Nothing goes on a network.
//

import Foundation

/// Answers the labs routes from a script and remembers what was asked.
final class LabAdminStub: ServiceTransport, @unchecked Sendable {
    struct Call: Equatable {
        var method: String
        var path: String
        var body: String
    }
    private let lock = NSLock()
    private var routes: [String: (Int, String)] = [:]
    private var asked: [Call] = []
    var calls: [Call] { lock.lock(); defer { lock.unlock() }; return asked }

    /// `route` is "METHOD path?query" after /api/labs.
    func answer(_ route: String, _ status: Int = 200, _ body: String) {
        lock.lock(); defer { lock.unlock() }
        routes[route] = (status, body)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        var path = String(url.absoluteString.dropFirst("https://lab.example.com/api/labs".count))
        let method = request.httpMethod ?? "GET"
        let (status, body) = lock.withLock {
            asked.append(Call(method: method, path: path, body: request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""))
            if routes["\(method) \(path)"] == nil, let q = path.firstIndex(of: "?") { path = String(path[..<q]) }
            return routes["\(method) \(path)"] ?? (404, #"{"error":"not found","code":"not_found"}"#)
        }
        return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    var client: LabLabsClient {
        LabLabsClient(service: ServiceClient(origin: "https://account.example.com", labOrigin: "https://lab.example.com", transport: self,
                                             token: { "token" }, onSignedOut: {}), available: true)
    }
}

/// The lab of the approved drawings, on Thursday 31 December 2026 (UTC).
enum LabAdminSample {
    static func utc() -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    static func at(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Double {
        let year = month == 12 ? 2026 : 2027
        return utc().date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!.timeIntervalSince1970 * 1000
    }
    static var now: Double { at(12, 31, 10, 30) }

    static func json(_ value: Any) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
    }

    static let names = ["Lab-01", "Lab-02", "Lab-03", "Lab-04", "Lab-05"]
    static func email(_ name: String) -> String { name.lowercased() + "@example.com" }

    static var laptops: [String: Any] {
        func lap(_ i: Int, _ kind: String, _ extra: [String: Any]) -> [String: Any] {
            var base: [String: Any] = ["laptop": "l\(i)", "name": names[i - 1], "kind": kind, "os": kind.hasPrefix("Mac") ? "macOS 15.2" : "Windows 11",
                                       "version": "0.1.13", "seen": now - 20000, "online": true, "state": "free", "freeAt": 0, "care": true,
                                       "behind": false, "problem": "", "session": false, "requests": [[String: Any]]()]
            base.merge(extra) { _, new in new }
            return base
        }
        func using(_ name: String) -> [String: Any] {
            ["state": "in_use", "now": ["booking": "b", "name": name, "email": email(name), "mine": false, "starts": at(12, 31, 10), "ends": at(12, 31, 13)]]
        }
        return ["laptops": [
            lap(1, "MacBook Air", using("Meera").merging(["battery": 82, "charging": true, "session": true]) { a, _ in a }),
            lap(2, "Windows PC", ["battery": 100, "charging": true]),
            lap(3, "Windows PC", using("Ravi").merging(["battery": 64]) { a, _ in a }),
            lap(4, "MacBook Pro", ["online": false, "seen": now - 2 * 3600000, "version": "0.1.12", "behind": true, "state": "not_ready"]),
            lap(5, "MacBook Air", ["battery": 14, "problem": "battery", "version": "0.1.12", "behind": true]),
        ], "joining": [[String: Any]](), "newest": "0.1.13"]
    }

    static var bookings: [[String: Any]] {
        func b(_ i: Int, _ lap: Int, _ who: String, _ month: Int, _ day: Int, _ from: Int, _ to: Int, _ state: String = "held") -> [String: Any] {
            var row: [String: Any] = ["booking": "b\(i)", "request": "r\(i)", "laptop": "l\(lap)", "name": who, "email": email(who),
                                      "state": state, "starts": at(month, day, from), "ends": at(month, day, to), "about": ""]
            if state == "held" {
                row["whole"] = ["laptops": ["l\(lap)"], "days": [["starts": at(month, day, from), "ends": at(month, day, to)]]]
            }
            return row
        }
        return [b(1, 1, "Meera", 12, 28, 10, 13), b(2, 1, "Ravi", 12, 29, 9, 11), b(3, 1, "Meera", 12, 29, 14, 17), b(4, 1, "Arun", 12, 30, 11, 12),
                b(5, 1, "Meera", 12, 31, 10, 13), b(6, 1, "Ravi", 12, 31, 15, 17), b(7, 2, "Ravi", 12, 28, 14, 16), b(8, 2, "Priya", 12, 30, 10, 12),
                b(9, 2, "Ravi", 12, 30, 13, 17), b(10, 2, "Ravi", 1, 1, 10, 12), b(11, 3, "Divya", 12, 29, 10, 12), b(12, 3, "Ravi", 12, 31, 10, 13),
                b(13, 3, "Kiran", 1, 1, 14, 16, "asked"), b(14, 4, "Meera", 1, 1, 9, 12)]
    }

    static var nextWeek: [[String: Any]] {
        func b(_ i: Int, _ who: String, _ day: Int, _ from: (Int, Int), _ to: (Int, Int)) -> [String: Any] {
            ["booking": "n\(i)", "request": "n\(i)", "laptop": "l1", "name": who, "email": email(who), "state": "held",
             "starts": at(1, day, from.0, from.1), "ends": at(1, day, to.0, to.1)]
        }
        return [b(1, "Ravi", 4, (14, 0), (17, 0)), b(2, "Meera", 6, (14, 30), (16, 0)), b(3, "Ravi", 8, (15, 0), (17, 0))]
    }

    static var requests: [String: Any] {
        func rows(_ prefix: String, _ laps: [Int], _ days: [Int]) -> [[String: Any]] {
            laps.flatMap { l in days.map { d in
                ["booking": "\(prefix)\(l)-\(d)", "laptop": "l\(l)", "laptopName": names[l - 1], "starts": at(1, d, 10), "ends": at(1, d, 13), "taken": false]
            } }
        }
        return ["requests": [
            ["request": "q1", "email": email("Kiran"), "name": "Kiran", "about": "The new checkout of our shop page, with five first-time buyers.",
             "asked": at(12, 31, 9, 12), "rows": rows("k", [1], [4, 5, 6, 7, 8])],
            ["request": "q2", "email": email("Divya"), "name": "Divya", "asked": at(12, 30, 16), "rows": rows("d", [1, 2], [7, 8])],
        ]]
    }

    static var people: [String: Any] {
        func p(_ name: String, _ role: String, _ laptops: [String] = [], offered: String = "") -> [String: Any] {
            ["email": email(name), "name": name, "role": role, "offered": offered, "laptops": laptops, "until": 0, "active": true, "signedIn": true]
        }
        func h(_ name: String, _ laptops: [String], _ i: Int, _ starts: Double, _ ends: Double, running: Bool = false) -> [String: Any] {
            var out = p(name, "host", laptops)
            out["until"] = ends
            out["next"] = ["request": "r\(i)", "booking": "h\(i)", "laptop": laptops[0], "starts": starts, "ends": ends, "running": running,
                           "state": "held", "about": "The new sign-up form", "whole": ["laptops": laptops, "days": [["starts": starts, "ends": ends]]]]
            return out
        }
        return ["people": [p("Priya", "owner"), p("Arun", "admin"), p("Kiran", "", offered: "admin"),
                           h("Meera", ["l1"], 1, at(12, 31, 9), at(12, 31, 23), running: true), h("Ravi", ["l1", "l2"], 2, at(1, 4, 10), at(1, 4, 13)),
                           h("Divya", ["l2", "l3"], 3, at(1, 5, 14), at(1, 5, 17))]]
    }

    /// Nobody holds a booking.
    static var peopleWithoutHosts: [String: Any] {
        ["people": (people["people"] as! [[String: Any]]).filter { $0["role"] as? String != "host" }]
    }

    static var history: [String: Any] {
        func h(_ at: Double, _ who: String, _ what: String, _ about: [String: Any]) -> [String: Any] {
            ["at": at, "who": email(who), "what": what, "about": about]
        }
        return ["items": [
            h(at(12, 31, 9, 14), "Priya", "approved", ["name": "Meera", "laptops": ["Lab-01", "Lab-02"]]),
            h(at(12, 31, 9, 2), "Arun", "care", ["name": "Lab-05", "verb": "reset", "result": "done"]),
            h(at(12, 29, 16, 10), "Priya", "care", ["name": "Lab-05", "verb": "lock", "result": "done"]),
            h(at(12, 29, 14, 30), "Arun", "scheduled", ["name": "Divya", "laptops": ["Lab-02", "Lab-03"],
                                                       "days": [["starts": at(1, 4, 14), "ends": at(1, 4, 17)], ["starts": at(1, 5, 14), "ends": at(1, 5, 17)]]]),
            h(at(12, 29, 11, 5), "Priya", "person_added", ["name": "Ravi", "role": "host"]),
            h(at(12, 28, 11, 20), "Arun", "care", ["name": "Lab-05", "verb": "update", "result": "done"]),
            h(at(12, 28, 10, 40), "Priya", "laptop_added", ["name": "Lab-04"]),
        ], "next": at(12, 28, 10, 40)]
    }

    static var laptopPage: [String: Any] {
        var lap = (laptops["laptops"] as! [[String: Any]])[4]
        lap["requests"] = nil
        func care(_ id: String, _ verb: String, _ who: String, _ when: Double) -> [String: Any] {
            ["id": id, "verb": verb, "state": "done", "by": email(who), "name": who, "asked": when, "done": when]
        }
        return ["laptop": lap, "newest": "0.1.13",
                "health": ["care": 1, "permissions": ["screen": true, "camera": true, "mic": true, "accessibility": true, "input": true],
                           "battery": 14, "charging": false, "disk_free": 164000000000.0, "session": false],
                "healthAt": now, "next": ["name": "Ravi", "email": email("Ravi"), "starts": at(1, 4, 10), "ends": at(1, 4, 12)],
                "requests": [care("c1", "reset", "Arun", at(12, 31, 9, 2)), care("c2", "lock", "Priya", at(12, 29, 16, 10)),
                             care("c3", "update", "Arun", at(12, 28, 11, 20))]]
    }

    static func stub() -> LabAdminStub {
        let s = LabAdminStub()
        s.answer("GET /p1/requests", 200, json(requests))
        s.answer("GET /p1/calendar?from=\(Int64(at(12, 28)))", 200, json(["bookings": bookings]))
        s.answer("GET /p1/calendar?from=\(Int64(at(1, 4)))", 200, json(["bookings": nextWeek]))
        s.answer("GET /p1/laptops", 200, json(laptops))
        s.answer("GET /p1/laptops/l5", 200, json(laptopPage))
        s.answer("GET /p1/people", 200, json(people))
        s.answer("GET /p1/history", 200, json(history))
        return s
    }

    @MainActor static func model(_ stub: LabAdminStub, role: LabRole = .owner, events: LabAdminEvents = LabAdminEvents()) -> LabAdminModel {
        LabAdminRules.calendar = utc()
        return LabAdminModel(lab: LabAdminLab(place: "p1", name: "Northside Lab", role: role, myEmail: email("Priya")),
                             client: stub.client, events: events, now: { now })
    }
}

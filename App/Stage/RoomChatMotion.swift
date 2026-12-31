//
//  RoomChatMotion.swift
//  Greenroom Rooms
//
//  How a chat message arrives on the audience screen, and only there (plans/rooms/briefs/day-30-chat-arrives.md): the
//  new one rises from the foot and fades in while the older ones glide up, one movement. It rises about its own
//  height, at most 80 px, or as far as the older ones have to go when that is more: it is never drawn over them. Each message is a piece with
//  its own height; the pieces are drawn once per change and only moved and faded here. One rule and one set of times
//  for an own layout\u{2019}s card (`RoomPanelFeed`) and the ready-made pages (`LiveAudiencePicture`). Nothing runs when
//  still; the recording and the call never use it.
//
//  Foundation and Core Image only; the tests compile this file as it is.
//

import CoreImage
import Foundation

struct RoomChatFlow {
    static let seconds: TimeInterval = 0.38
    static let rise: CGFloat = 80
    /// One person\u{2019}s lines this close together carry their name once, and sit closer.
    static let together: TimeInterval = 300
    static let closeGap: CGFloat = 0.4

    static func continues(_ name: String, _ at: Date?, after last: (name: String, at: Date?)?) -> Bool {
        guard let last, last.name == name, !name.isEmpty, let at, let before = last.at else { return false }
        return at.timeIntervalSince(before) >= 0 && at.timeIntervalSince(before) <= together
    }

    struct Item: Equatable {
        var id: String
        var height: CGFloat
        /// The space between it and the older one above.
        var gap: CGFloat
        /// A person\u{2019}s circle beside it, on their newest bubble alone: placed by itself, so it goes there unflashed.
        var face: String? = nil
    }
    struct Placed: Equatable {
        var id: String
        /// Its foot, above the card\u{2019}s own.
        var y: CGFloat
        var height: CGFloat
        var opacity: CGFloat = 1
    }

    /// Nil until first shown: what is there then does not animate.
    private var items: [Item]?
    private var from: [Placed] = []
    private var to: [Placed] = []
    private var began: TimeInterval = -.infinity
    private var seen: Set<String> = []

    /// `items` oldest first. A change carries on from where things are now.
    mutating func set(_ new: [Item], at now: TimeInterval, reduceMotion: Bool = false) {
        guard new != items else { return }
        var y: CGFloat = 0
        var targets: [Placed] = []
        for item in new.reversed() {
            targets.append(Placed(id: item.id, y: y, height: item.height))
            y += item.height + item.gap
        }
        targets.reverse()
        var owners: [String: String] = [:]
        for (item, place) in zip(new, targets) {
            guard let face = item.face else { continue }
            owners[face] = item.id
            targets.append(Placed(id: face, y: place.y, height: item.height))
        }
        defer { items = new; seen.formUnion(new.map(\.id)) }
        guard let old = items else {
            from = targets; to = targets; began = -.infinity
            return
        }
        let current = frame(at: now)
        let had = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let was = Set(old.map(\.id))
        let lastKept = new.lastIndex { was.contains($0.id) } ?? -1
        // How far the older ones have to go. A newcomer starts at least that far down, so it is never over them.
        let room = targets.last { was.contains($0.id) && had[$0.id] != nil }.map { $0.y - had[$0.id]!.y } ?? 0
        var starts = targets.map { target -> Placed in
            var start = target
            if let now = had[target.id] {
                start.opacity = now.opacity
                if !reduceMotion {
                    start.y = now.y
                    // One that grew (a picture came) opens up as the older ones move, never at once over them.
                    start.height = min(now.height, target.height)
                }
            } else {
                start.opacity = 0
                // Only a new one at the foot rises; one put back fades in where it was.
                let id = owners[target.id] ?? target.id
                let arrives = !seen.contains(id) && (new.firstIndex { $0.id == id } ?? 0) > lastKept
                if arrives && !reduceMotion { start.y = target.y - max(room, min(target.height, Self.rise)) }
            }
            return start
        }
        // Those leaving: off the top they go on up with the rest; taken from the middle they fade where they are.
        let kept = Set(new.map(\.id)).union(owners.keys)
        let oldestKept = current.filter { kept.contains($0.id) }.max { $0.y < $1.y }
        let shift = oldestKept.flatMap { one in targets.first { $0.id == one.id }.map { $0.y - one.y } } ?? 0
        for gone in current where !kept.contains(gone.id) {
            var end = gone
            end.opacity = 0
            if !reduceMotion, gone.y > (oldestKept?.y ?? .infinity) { end.y += max(shift, 0) }
            starts.append(gone)
            targets.append(end)
        }
        from = starts; to = targets; began = now
    }

    func moving(at now: TimeInterval) -> Bool { now - began < Self.seconds && from != to }

    func frame(at now: TimeInterval) -> [Placed] {
        let t = min(max((now - began) / Self.seconds, 0), 1)
        if t >= 1 { return to.filter { $0.opacity > 0 } }
        let e = CGFloat(1 - pow(1 - t, 3))   // ease out, no bounce
        return zip(from, to).map { a, b in
            Placed(id: b.id, y: a.y + (b.y - a.y) * e, height: a.height + (b.height - a.height) * e,
                   opacity: a.opacity + (b.opacity - a.opacity) * e)
        }
    }

    /// The pieces over `base`. `area` is where messages rest, `card` what they never leave (bottom-left pixels); above
    /// the area they fade over `band`, never cut hard.
    static func compose(_ placed: [Placed], _ pieces: [String: CIImage], area: CGRect, card: CGRect, band: CGFloat,
                        over base: CIImage, alpha: CGFloat = 1) -> CIImage {
        var out = base
        for one in placed {
            guard let piece = pieces[one.id], one.opacity * alpha > 0.001 else { continue }
            var made = piece.transformed(by: CGAffineTransform(translationX: area.minX, y: area.minY + one.y))
            if made.extent.height > one.height + 0.5 {
                made = made.cropped(to: CGRect(x: made.extent.minX, y: made.extent.minY, width: made.extent.width, height: one.height))
            }
            if made.extent.maxY > area.maxY + 1,
               let ramp = CIFilter(name: "CILinearGradient", parameters: [
                   "inputPoint0": CIVector(x: 0, y: area.maxY), "inputColor0": CIColor(red: 1, green: 1, blue: 1, alpha: 1),
                   "inputPoint1": CIVector(x: 0, y: area.maxY + max(band, 1)),
                   "inputColor1": CIColor(red: 1, green: 1, blue: 1, alpha: 0)])?.outputImage {
                made = made.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: ramp.cropped(to: made.extent)])
            }
            if one.opacity * alpha < 0.999 {
                made = made.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: one.opacity * alpha)])
            }
            out = made.cropped(to: card).composited(over: out)
        }
        return out.cropped(to: base.extent)
    }
}

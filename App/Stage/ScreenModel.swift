//
//  ScreenModel.swift
//  Greenroom
//
//  What one camera knows about the green screen behind the person, read from a small copy of the frame
//  (`width` wide). Pure (Foundation only; tested by ScreenModelTests):
//
//   - `look`: is there a screen round the person, and what colour is it? Round the person, not across the whole picture,
//     so a screen smaller than the frame is found too.
//   - `update`: every frame with a screen in use: its colour at each place (an uneven screen), following the light on
//     that very frame; where its reach ends; and the holes of screen colour closed in by the person (green clothes).
//
//  A colour is told by its chroma, red and blue as shares of the whole, which light and shadow hardly move.
//

import Foundation

struct ScreenModel {

    static let width = 192
    static func height(for frameWidth: Int, _ frameHeight: Int) -> Int { max(2, width * frameHeight / max(1, frameWidth)) }
    static let gridWidth = 24, gridHeight = 14

    struct Chroma: Equatable {
        var r: Float, b: Float
        func distance(to o: Chroma) -> Float { ((r - o.r) * (r - o.r) + (b - o.b) * (b - o.b)).squareRoot() }
    }

    /// The screen's colour: the middle of it, and how far the rest of it strays.
    struct Key: Equatable {
        var chroma: Chroma
        var spread: Float
        var tolerance: Float { min(0.11, max(0.05, spread + 0.03)) }
    }

    /// What `update` makes of a frame.
    struct Flags {
        /// 4 bytes a pixel: inside the screen's reach, hole to fill, well inside the person.
        var bytes: [UInt8]
        /// The share of the frame that is screen colour.
        var share: Double
    }

    private(set) var key: Key
    /// RGBA floats a grid cell.
    private(set) var colours: [Float]
    private var mean: (r: Float, g: Float, b: Float)

    init(key: Key) {
        self.key = key
        mean = (key.chroma.r, 1 - key.chroma.r - key.chroma.b, key.chroma.b)
        colours = []
    }

    // MARK: Which pixels

    static func chroma(r: UInt8, g: UInt8, b: UInt8) -> Chroma {
        let sum = max(8, Float(Int(r) + Int(g) + Int(b)))
        return Chroma(r: Float(r) / sum, b: Float(b) / sum)
    }

    private static func isScreen(r: UInt8, g: UInt8, b: UInt8, key: Key) -> Bool {
        guard GreenScreenRules.isScreenGreen(r: r, g: g, b: b) else { return false }
        return chroma(r: r, g: g, b: b).distance(to: key.chroma) <= key.tolerance
    }

    // MARK: Looking

    /// One look for a screen behind the person.
    struct Look: Equatable {
        /// The share of the background round the person that is one green.
        var share: Double
        var key: Key?
        /// Whether that is enough to take it up.
        var found: Bool { key != nil && share >= GreenScreenRules.foundAt }
    }

    /// `known`: the screen remembered for this camera, or the one in use; the share is then of that colour. `person`: this
    /// frame's person mask, nil when there is none (the top two thirds of the frame are then looked at).
    static func look(bgra: [UInt8], width: Int, height: Int, person: GreenScreenRules.Plane?, known: Key? = nil) -> Look {
        guard width > 0, height > 0, bgra.count >= width * height * 4 else { return Look(share: 0, key: nil) }
        let inside = personPlane(person, width, height)
        // A ring round the person: not their own edge, and not the far corners of the room.
        let near = inside.coverage >= GreenScreenRules.minimumPersonCoverage ? dilated(inside, radius: max(2, width / 7)) : nil
        let edge = near == nil ? inside : dilated(inside, radius: max(1, width / 64))
        var ring = 0, rs: [Float] = [], bs: [Float] = [], whole = 0
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width + x
                let r = bgra[i * 4 + 2], g = bgra[i * 4 + 1], b = bgra[i * 4]
                let green = known.map { isScreen(r: r, g: g, b: b, key: $0) } ?? GreenScreenRules.isScreenGreen(r: r, g: g, b: b)
                if green { whole += 1 }
                if let near { guard near.bytes[i] > 128, edge.bytes[i] <= 128 else { continue } }
                else { guard y < height * 2 / 3 else { continue } }
                ring += 1
                guard green else { continue }
                let c = chroma(r: r, g: g, b: b)
                rs.append(c.r); bs.append(c.b)
            }
        }
        guard ring >= GreenScreenRules.minimumSamples, rs.count >= GreenScreenRules.minimumSamples,
              Double(whole) / Double(width * height) >= GreenScreenRules.leastOfFrame else { return Look(share: 0, key: nil) }
        let middle = Chroma(r: rs.sorted()[rs.count / 2], b: bs.sorted()[bs.count / 2])
        let away = rs.indices.map { Chroma(r: rs[$0], b: bs[$0]).distance(to: middle) }.sorted()
        // Many greens (plants, a patterned wall) are not a screen: the share counts the middle one only.
        let spread = away[away.count * 8 / 10]
        let key = known ?? Key(chroma: middle, spread: min(0.08, spread))
        let one = away.filter { $0 <= Key(chroma: middle, spread: min(0.08, spread)).tolerance }.count
        return Look(share: Double(one) / Double(ring), key: key)
    }

    // MARK: A frame in use

    mutating func update(bgra: [UInt8], width: Int, height: Int, person: GreenScreenRules.Plane?, plain: Bool = false) -> Flags {
        let n = width * height
        let inside = Self.personPlane(person, width, height)
        var screen = [Bool](repeating: false, count: n)
        let gw = Self.gridWidth, gh = Self.gridHeight
        var sum = [Float](repeating: 0, count: gw * gh * 4)     // r, g, b, count
        var total = (r: Float(0), g: Float(0), b: Float(0), n: 0)
        var rows = [Int](repeating: 0, count: height), columns = [Int](repeating: 0, count: width)
        let key = self.key
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width + x
                let r = bgra[i * 4 + 2], g = bgra[i * 4 + 1], b = bgra[i * 4]
                guard Self.isScreen(r: r, g: g, b: b, key: key) else { continue }
                screen[i] = true
                rows[y] += 1; columns[x] += 1
                // The colour is read from the screen itself, never from inside the person.
                guard inside.bytes[i] <= 128 else { continue }
                let cell = (y * gh / height * gw + x * gw / width) * 4
                sum[cell] += Float(r) / 255; sum[cell + 1] += Float(g) / 255; sum[cell + 2] += Float(b) / 255; sum[cell + 3] += 1
                total.r += Float(r); total.g += Float(g); total.b += Float(b); total.n += 1
            }
        }
        if total.n >= GreenScreenRules.minimumSamples {
            let all = total.r + total.g + total.b
            // The middle of the screen follows the light, slowly enough that nothing else can walk it away.
            self.key.chroma.r += 0.05 * (total.r / all - self.key.chroma.r)
            self.key.chroma.b += 0.05 * (total.b / all - self.key.chroma.b)
            mean = (total.r / Float(total.n) / 255, total.g / Float(total.n) / 255, total.b / Float(total.n) / 255)
        }
        colours = Self.filled(sum, width: gw, height: gh, least: Float(width / gw * height / gh) * 0.2, else: mean)

        // R67.9: plain removal. Everything is the screen's to say, so nothing more is worked out.
        if plain {
            var bytes = [UInt8](repeating: 0, count: n * 4)
            for i in 0..<n { bytes[i * 4] = 255; bytes[i * 4 + 3] = 255 }
            return Flags(bytes: bytes, share: Double(screen.reduce(0) { $0 + ($1 ? 1 : 0) }) / Double(n))
        }

        // The screen's reach: the box round its pixels (rows and columns with more than strays), and in it what is screen
        // now or close to the person. Anything else there is the room.
        let across = (0..<width).filter { columns[$0] >= max(3, height / 20) }
        let down = (0..<height).filter { rows[$0] >= max(3, width / 20) }
        let left = across.first ?? width, right = across.last ?? -1, top = down.first ?? height, bottom = down.last ?? -1
        let found = inside.coverage >= GreenScreenRules.minimumPersonCoverage
        let close = found ? Self.dilated(inside, radius: max(2, width / 16)) : nil
        let core = GreenScreenRules.eroded(inside, radius: max(1, width / 128))
        let holes = Self.holes(screen, width: width, height: height, person: inside)
        var bytes = [UInt8](repeating: 0, count: n * 4)
        var share = 0
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width + x
                if screen[i] { share += 1 }
                // Right to the frame's edge when the screen comes close to it.
                let inBox = (x >= left || left <= 3) && (x <= right || right >= width - 4)
                    && (y >= top || top <= 3) && (y <= bottom || bottom >= height - 4) && right >= left && bottom >= top
                if inBox, screen[i] || (close?.bytes[i] ?? 255) > 128 { bytes[i * 4] = 255 }
                bytes[i * 4 + 1] = holes[i] ? 255 : 0
                bytes[i * 4 + 2] = core.bytes[i]
                bytes[i * 4 + 3] = 255
            }
        }
        return Flags(bytes: bytes, share: Double(share) / Double(n))
    }

    // MARK: Arithmetic

    static func personPlane(_ person: GreenScreenRules.Plane?, _ width: Int, _ height: Int) -> GreenScreenRules.Plane {
        var out = GreenScreenRules.Plane(width: width, height: height)
        guard let person, person.width > 0, person.height > 0 else { return out }
        for y in 0..<height { for x in 0..<width { out.bytes[y * width + x] = person.sample(x: x, y: y, in: width, height) > 128 ? 255 : 0 } }
        return out
    }

    /// Every bright region grown by `radius` pixels: the shrinking of its negative.
    static func dilated(_ plane: GreenScreenRules.Plane, radius: Int) -> GreenScreenRules.Plane {
        var turned = plane
        for i in turned.bytes.indices { turned.bytes[i] = turned.bytes[i] > 128 ? 0 : 255 }
        var out = GreenScreenRules.eroded(turned, radius: radius)
        for i in out.bytes.indices { out.bytes[i] = 255 - out.bytes[i] }
        return out
    }

    /// Patches of screen colour closed in by the person: not touching the frame's edge, small (a print, a tie), and mostly
    /// where the person is. A gap between an arm and the body is not "the person", so the screen shows through it.
    static func holes(_ screen: [Bool], width: Int, height: Int, person: GreenScreenRules.Plane) -> [Bool] {
        var out = [Bool](repeating: false, count: screen.count)
        var seen = out
        var stack: [Int] = [], patch: [Int] = []
        let most = max(1, screen.count / 20)
        for start in screen.indices where screen[start] && !seen[start] {
            stack = [start]; patch = []; seen[start] = true
            var edge = false, within = 0
            while let i = stack.popLast() {
                patch.append(i)
                if person.bytes[i] > 128 { within += 1 }
                let x = i % width, y = i / width
                if x == 0 || y == 0 || x == width - 1 || y == height - 1 { edge = true }
                for j in [x > 0 ? i - 1 : -1, x < width - 1 ? i + 1 : -1, y > 0 ? i - width : -1, y < height - 1 ? i + width : -1]
                where j >= 0 && screen[j] && !seen[j] { seen[j] = true; stack.append(j) }
            }
            guard !edge, patch.count <= most, within * 10 >= patch.count * 7 else { continue }
            for i in patch {
                out[i] = true
                // And its rim, which is half one colour and half the other.
                for j in [i - 1, i + 1, i - width, i + width] where j >= 0 && j < out.count { out[j] = true }
            }
        }
        return out
    }

    /// Each cell's own colour where it has enough screen; the others take their neighbours', ring by ring.
    private static func filled(_ sum: [Float], width: Int, height: Int, least: Float, else mean: (r: Float, g: Float, b: Float)) -> [Float] {
        var out = [Float](repeating: 0, count: width * height * 4)
        for c in 0..<(width * height) where sum[c * 4 + 3] >= max(1, least) {
            for k in 0..<3 { out[c * 4 + k] = sum[c * 4 + k] / sum[c * 4 + 3] }
            out[c * 4 + 3] = 1
        }
        var again = true
        while again {
            again = false
            let was = out
            for y in 0..<height {
                for x in 0..<width where was[(y * width + x) * 4 + 3] == 0 {
                    var s = (r: Float(0), g: Float(0), b: Float(0), n: Float(0))
                    for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                        let xx = x + dx, yy = y + dy
                        guard xx >= 0, yy >= 0, xx < width, yy < height, was[(yy * width + xx) * 4 + 3] == 1 else { continue }
                        let j = (yy * width + xx) * 4
                        s.r += was[j]; s.g += was[j + 1]; s.b += was[j + 2]; s.n += 1
                    }
                    guard s.n > 0 else { continue }
                    let i = (y * width + x) * 4
                    out[i] = s.r / s.n; out[i + 1] = s.g / s.n; out[i + 2] = s.b / s.n; out[i + 3] = 1
                    again = true
                }
            }
        }
        for c in 0..<(width * height) where out[c * 4 + 3] == 0 { out[c * 4] = mean.r; out[c * 4 + 1] = mean.g; out[c * 4 + 2] = mean.b }
        return out
    }
}

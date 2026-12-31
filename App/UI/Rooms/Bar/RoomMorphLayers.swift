//
//  RoomMorphLayers.swift
//  Greenroom Rooms
//
//  RoomMorph’s clear windows, and the layers in them: how each is dressed and what it does over the spring.
//

import AppKit

extension RoomMorph {
    /// What the G says sits a little outside its circle.
    private static let heldRoom: CGFloat = 12

    struct Layers {
        /// Where the layers\u{2019} own corner is on the screen.
        var origin: CGPoint
        var window: NSPanel? = nil
        let shadow = CALayer()
        let card = CALayer()
        let ground = CALayer()
        let picture = CALayer()
        let second = CALayer()
        /// Keeps what stands in its true place inside the shape.
        let held = CALayer()
        let first = CALayer()
        let last = CALayer()
    }

    #if DEBUG
    /// The shape at `p` as layers of its own, with no window: for off-screen pictures.
    static func still(_ a: Place, _ b: Place, at p: Double, in canvas: CGRect) -> CALayer {
        let root = CALayer()
        root.frame = CGRect(origin: .zero, size: canvas.size)
        let morph = RoomMorph(reduceMotion: { false }, log: { _ in })
        var flight = Flight(kind: .room, a: a, b: b, still: false,
                            spring: RoomMorphSpring(from: p, to: p, duration: 1), arrive: {})
        flight.layers = [built(on: root, origin: canvas.origin, scale: 1)]
        morph.flight = flight
        morph.set(p)
        return root
    }
    #endif

    // MARK: Layers

    func layers(_ frame: CGRect) -> Layers {
        let window = spare.popLast() ?? Self.window()
        window.setFrame(frame, display: false)
        window.alphaValue = 1
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        let root = CALayer()
        view.layer = root
        view.wantsLayer = true
        window.contentView = view
        var made = Self.built(on: root, origin: frame.origin, scale: window.backingScaleFactor)
        made.window = window
        return made
    }

    static func window() -> NSPanel {
        let window = RoomsWindows.panel(.barMorph, contentRect: CGRect(x: 0, y: 0, width: 64, height: 64),
                                        styleMask: [.borderless, .nonactivatingPanel])
        window.identifier = NSUserInterfaceItemIdentifier("rooms.barMorph")
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.animationBehavior = .none
        return window
    }

    private static func built(on root: CALayer, origin: CGPoint, scale: CGFloat) -> Layers {
        let made = Layers(origin: origin)
        for layer in [made.shadow, made.second, made.card, made.ground, made.picture, made.held, made.first, made.last] {
            layer.anchorPoint = .zero
            layer.contentsScale = scale
            layer.cornerCurve = .continuous
        }
        made.card.masksToBounds = true
        made.shadow.shadowColor = NSColor.black.cgColor
        made.shadow.shadowOpacity = 0.22
        made.shadow.shadowRadius = 18
        made.shadow.shadowOffset = CGSize(width: 0, height: -8)
        root.addSublayer(made.second)
        root.addSublayer(made.shadow)
        root.addSublayer(made.card)
        made.card.addSublayer(made.ground)
        made.card.addSublayer(made.picture)
        root.addSublayer(made.held)
        made.held.addSublayer(made.first)
        made.held.addSublayer(made.last)
        return made
    }

    private struct Track {
        let layer: CALayer
        let key: String
        let values: [Any]
    }

    private func tracks(_ layers: Layers, _ flight: Flight, _ steps: [Double]) -> [Track] {
        let origin = layers.origin
        func local(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -origin.x, dy: -origin.y) }
        let a = flight.a, b = flight.b
        let shapes = steps.map {
            RoomMorphRules.shape($0, from: .init(rect: a.rect, radius: a.radius),
                                 to: .init(rect: b.rect, radius: b.radius), still: flight.still, lingers: a.fills)
        }
        let rects = shapes.map { local($0.card.rect) }
        let inside = rects.map { CGRect(origin: .zero, size: $0.size) }
        let picture = a.image.map { CGSize(width: $0.width, height: $0.height) } ?? a.rect.size
        let fills = inside.map { RoomMorphRules.fill(picture, in: $0.size) }
        func place(_ layer: CALayer, _ frames: [CGRect]) -> [Track] {
            [Track(layer: layer, key: "position", values: frames.map { NSValue(point: $0.origin) }),
             Track(layer: layer, key: "bounds",
                   values: frames.map { NSValue(rect: CGRect(origin: .zero, size: $0.size)) })]
        }
        func opacity(_ layer: CALayer, _ values: [Double]) -> Track {
            Track(layer: layer, key: "opacity", values: values.map { NSNumber(value: $0) })
        }
        let radii = shapes.map { NSNumber(value: Double($0.card.radius)) }
        var all = place(layers.card, rects) + place(layers.shadow, rects) + place(layers.ground, inside)
        all += [Track(layer: layers.card, key: "cornerRadius", values: radii),
                Track(layer: layers.shadow, key: "shadowPath", values: zip(inside, shapes).map {
                    CGPath(roundedRect: $0, cornerWidth: max($1.card.radius, 0), cornerHeight: max($1.card.radius, 0),
                           transform: nil)
                }),
                opacity(layers.card, shapes.map(\.cardOpacity)),
                opacity(layers.shadow, shapes.map(\.cardOpacity)),
                opacity(layers.second, shapes.map(\.secondOpacity)),
                opacity(layers.ground, shapes.map(\.ground)),
                opacity(layers.first, shapes.map(\.first)),
                opacity(layers.last, shapes.map(\.last))]
        // Standing still there is no shape to keep to: everything stands.
        let spare = Self.heldRoom
        let holds = flight.still
            ? rects.map { _ in local(a.rect.union(a.imageRect).union(b.rect).union(b.imageRect)) }
            : rects.map { $0.insetBy(dx: -spare, dy: -spare) }
        func inHold(_ rect: CGRect) -> [CGRect] {
            holds.map { local(rect).offsetBy(dx: -$0.minX, dy: -$0.minY) }
        }
        all += place(layers.held, holds) + place(layers.last, inHold(b.imageRect))
        all.append(Track(layer: layers.held, key: "cornerRadius",
                         values: shapes.map { NSNumber(value: flight.still ? 0 : Double($0.card.radius + spare)) }))
        if a.fills {
            all += place(layers.picture, fills) + [opacity(layers.picture, shapes.map(\.first))]
        } else {
            all += place(layers.first, inHold(a.imageRect))
        }
        return all
    }

    /// What does not move: colours, pictures and their true places.
    private func dress(_ layers: Layers, _ flight: Flight) {
        let origin = layers.origin
        func local(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -origin.x, dy: -origin.y) }
        let a = flight.a, b = flight.b
        layers.card.backgroundColor = a.ground.cgColor
        layers.ground.backgroundColor = b.ground.cgColor
        layers.second.backgroundColor = b.ground.cgColor
        layers.second.frame = local(b.rect)
        layers.second.cornerRadius = b.radius
        layers.held.masksToBounds = true
        if a.fills {
            layers.picture.contents = a.image
            layers.first.contents = nil
        } else {
            layers.first.contents = a.image
        }
        layers.last.contents = b.image
    }

    func set(_ p: Double) {
        guard let flight else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layers in flight.layers {
            dress(layers, flight)
            for track in tracks(layers, flight, [p]) {
                track.layer.removeAnimation(forKey: track.key)
                track.layer.setValue(track.values[0], forKeyPath: track.key)
            }
        }
        CATransaction.commit()
    }

    func animate(_ steps: [Double], duration: Double) {
        guard let flight else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layers in flight.layers {
            dress(layers, flight)
            for track in tracks(layers, flight, steps) {
                let animation = CAKeyframeAnimation(keyPath: track.key)
                animation.values = track.values
                animation.duration = duration
                animation.calculationMode = .linear
                track.layer.setValue(track.values[track.values.count - 1], forKeyPath: track.key)
                track.layer.add(animation, forKey: track.key)
            }
        }
        CATransaction.commit()
    }
}

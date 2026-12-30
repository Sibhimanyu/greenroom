//
//  SamplePictures.swift
//  Greenroom Rooms
//
//  The pictures the sample screens show in place of a camera, a shared screen and a recording, drawn from plain
//  shapes. Never a photo of a person. The screens take the live picture as a view, so these go where
//  ProgramPreviewView will. Sizes here are of the picture's own 844 by 475 drawing, scaled to fit.
//

import SwiftUI

/// What one of those places shows for this model.
struct SamplePicture: View {
    let model: RoomModel

    var body: some View {
        SampleCanvas {
            switch model.sample.output {
            case .audienceScreen: audience
            case .remote: remote
            case .recording: recording
            }
        }
        .onAppear { RoomsOpening.shared.pictureIsUp() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sample picture")
    }

    private var camera: RoomPerson? {
        model.onStage.first(where: \.isYourDevice) ?? model.onStage.first(where: \.isYou)
    }
    private var sharing: Bool { model.sharer != nil }

    @ViewBuilder private var questionCard: some View {
        if let question = model.questionOnScreen {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(question.asker) asks").font(.rooms(.small)).foregroundStyle(Brand.muted)
                // Three lines at most, so the slide\u{2019}s heading above stays clear.
                Text(question.text).font(.rooms(.title, .semibold)).lineLimit(3).minimumScaleFactor(0.6)
            }
            .foregroundStyle(Brand.ink)
            .padding(.horizontal, 24).padding(.vertical, 18)
            .frame(width: 600, alignment: .leading)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.roomSmall, style: .continuous))
            .shadow(color: Brand.shadow, radius: 16, y: 6)
            .padding(.leading, 28).padding(.bottom, 84)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
    }

    // MARK: The recording

    @ViewBuilder private var recording: some View {
        ZStack {
            let layout = model.sample.recordingLayout
            if model.isSolo {
                if layout == "just-you" || (!sharing && layout == "you-and-screen") {
                    SampleCamera()
                } else {
                    SampleSlide()
                    if layout == "you-and-screen" { inset(SampleCamera()) }
                }
            } else if (layout == "screen-and-you" || layout == "screen-only") && sharing {
                SampleSlide()
                if layout == "screen-and-you" { inset(SampleCamera(wide: camera?.isYourDevice == true)) }
            } else {
                grid(layout)
            }
            questionCard
        }
    }

    private func inset<V: View>(_ view: V) -> some View {
        view
            .frame(width: 212, height: 138)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Brand.paper, lineWidth: 4))
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }

    /// The layouts that are a grid of people.
    @ViewBuilder private func grid(_ layout: String) -> some View {
        let people = model.onStage.filter { !($0.isSharing && !$0.cameraOn) }
        if layout == "side-by-side" || (layout == "screen-and-you" && !sharing) {
            let first = people.first?.isYou == true && camera?.isYourDevice == true ? camera : people.first
            HStack(spacing: 6) {
                if let first { cell(first) }
                if sharing {
                    SampleSlide(scale: 0.5).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else if let second = camera?.isYourDevice == true ? people.first(where: { !$0.isYourDevice }) : people.dropFirst().first {
                    cell(second)
                }
            }
            .background(Brand.ground)
        } else if layout == "everyone" || layout == "screen-only" {
            let columns = people.count > 4 ? 3 : 2
            let rows = stride(from: 0, to: people.count, by: columns).map { Array(people[$0 ..< min($0 + columns, people.count)]) }
            GeometryReader { space in
                let width = (space.size.width - 6 * CGFloat(columns - 1)) / CGFloat(columns)
                VStack(spacing: 6) {
                    ForEach(rows.indices, id: \.self) { r in
                        HStack(spacing: 6) {
                            ForEach(rows[r]) { cell($0).frame(width: width) }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .background(Brand.ground)
        } else {
            let others = Array(sharing ? people.prefix(3) : people.dropFirst().prefix(3))
            GeometryReader { geo in
                HStack(spacing: 6) {
                    Group {
                        if sharing {
                            SampleSlide().clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        } else if let main = people.first {
                            cell(main)
                        }
                    }
                    .frame(width: others.isEmpty ? geo.size.width : (geo.size.width - 6) * 1.9 / 2.9)
                    if !others.isEmpty {
                        VStack(spacing: 6) { ForEach(others) { cell($0) } }
                    }
                }
            }
            .background(Brand.ground)
        }
    }

    private func cell(_ person: RoomPerson) -> some View {
        ZStack {
            if person.isYou {
                SampleCamera()
            } else if person.isYourDevice {
                SampleCamera(wide: true)
            } else {
                person.tint.color
                Text(person.initials).font(.system(size: 30, weight: .semibold)).foregroundStyle(Brand.ink)
            }
        }
        .overlay(alignment: .bottomLeading) { SampleNameTag(person.name) }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: What remote people see

    @ViewBuilder private var remote: some View {
        if model.sample.remoteLayout == "like-the-recording" {
            recording
        } else if !sharing {
            SampleCamera(wide: camera?.isYourDevice == true)
                .overlay(alignment: .bottomLeading) { SampleNameTag("Your camera") }
        } else {
            GeometryReader { geo in
                HStack(spacing: 6) {
                    SampleSlide()
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .frame(width: (geo.size.width - 6) * 2.4 / 3.4)
                    SampleCamera(wide: camera?.isYourDevice == true)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .background(Brand.ground)
        }
    }

    // MARK: The audience screen

    @ViewBuilder private var audience: some View {
        switch model.sample.audienceLayout {
        case "blank":
            Brand.night
        case "code-only":
            ZStack {
                Brand.deep
                HStack(spacing: 70) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(model.room.name).font(.system(size: 46, weight: .semibold))
                        Text("Scan to ask a question").font(.system(size: 21)).foregroundStyle(Brand.paperSage)
                            .padding(.top, 10).padding(.bottom, 22)
                        Text(model.code).font(.system(size: 44, weight: .bold)).monospacedDigit()
                    }
                    .foregroundStyle(Brand.paper)
                    SampleCodeSquare(side: 198).padding(16)
                        .background(Brand.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        default:
            ZStack {
                if sharing {
                    SampleSlide()
                } else {
                    Brand.deep
                    VStack(alignment: .leading, spacing: 10) {
                        Text(model.room.name).font(.system(size: 46, weight: .semibold)).foregroundStyle(Brand.paper)
                        Text("Starting soon").font(.system(size: 21)).foregroundStyle(Brand.paperSage)
                    }
                }
                questionCard
                if model.sample.audienceLayout == "with-the-code" {
                    VStack(spacing: 4) {
                        SampleCodeSquare(side: 108)
                        Text(model.code).font(.system(size: 16, weight: .bold)).monospacedDigit()
                    }
                    .foregroundStyle(Brand.night)
                    .padding(12)
                    .background(Brand.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Brand.paperLine))
                    .padding(22)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
        }
    }
}

/// The 844 by 475 drawing, scaled to cover its frame.
struct SampleCanvas<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { geo in
            let k = max(geo.size.width / RoomsLayout.picture.width, geo.size.height / RoomsLayout.picture.height)
            ZStack { content }
                .frame(width: RoomsLayout.picture.width, height: RoomsLayout.picture.height)
                .scaleEffect(k)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .clipped()
    }
}

struct SampleNameTag: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(Brand.paper).lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Brand.tagScrim, in: RoundedRectangle(cornerRadius: RoomsCorner.tag, style: .continuous))
            .padding(12)
    }
}

/// A camera's view as flat shapes: a window, a table and a figure. `wide` is the phone at the back of the room.
struct SampleCamera: View {
    var wide = false

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            func rect(_ x: CGFloat, _ y: CGFloat, _ rw: CGFloat, _ rh: CGFloat) -> CGRect {
                CGRect(x: x * w, y: y * h, width: rw * w, height: rh * h)
            }
            context.fill(Path(rect(0, 0, 1, 1)), with: .color(wide ? Brand.paperHoney : Brand.paperOat))
            context.fill(Path(roundedRect: rect(0.08, 0.10, 0.26, 0.48), cornerRadius: 6), with: .color(Brand.paperSage))
            context.fill(Path(rect(0.205, 0.10, 0.008, 0.48)), with: .color(Brand.paper))
            let cx: CGFloat = wide ? 0.62 : 0.68
            let head = (wide ? 0.13 : 0.2) * h
            let top: CGFloat = wide ? 0.40 : 0.28
            context.fill(Path(roundedRect: CGRect(x: cx * w - head / 2, y: top * h, width: head, height: head), cornerRadius: head * 0.34),
                         with: .color(Brand.paperTerracotta))
            let body = CGRect(x: cx * w - head, y: top * h + head * 1.08, width: head * 2, height: h)
            context.fill(Path(roundedRect: body, cornerRadius: head * 0.6), with: .color(Brand.deep))
            context.fill(Path(rect(0, 0.78, 1, 0.22)), with: .color(Brand.night))
            context.fill(Path(roundedRect: rect(wide ? 0.55 : 0.60, 0.70, 0.16, 0.09), cornerRadius: 4), with: .color(Brand.paperMuted))
        }
    }
}

/// The presenter's slide, the shared screen.
struct SampleSlide: View {
    var scale: CGFloat = 1

    var body: some View {
        ZStack(alignment: .topLeading) {
            Brand.paper
            VStack(alignment: .leading, spacing: 16 * scale) {
                Text(SampleData.slideTitle).font(.system(size: 46 * scale, weight: .semibold)).foregroundStyle(Brand.deep)
                    .frame(maxWidth: 560 * scale, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text(SampleData.slideLine).font(.system(size: 20 * scale)).foregroundStyle(Brand.paperMuted)
            }
            .padding(.horizontal, 70 * scale)
            .padding(.top, 64 * scale)
            HStack(alignment: .bottom, spacing: 14 * scale) {
                bar(54, Brand.paperSage); bar(88, Brand.paperHoney); bar(120, Brand.paperTerracotta); bar(172, Brand.paperLime)
            }
            .padding(.leading, 70 * scale)
            .padding(.bottom, 60 * scale)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
    }

    private func bar(_ height: CGFloat, _ color: Color) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: 8 * scale, topTrailingRadius: 8 * scale)
            .fill(color)
            .frame(width: 54 * scale, height: height * scale)
    }
}

/// A frame of a recording, for the list pages. Fill the tile you give it.
struct SampleStill: View {
    let still: RoomStill

    var body: some View {
        Group {
            switch still {
            case .none: Brand.quietDeep   // seen on a sand card too
            case .slide: SampleCanvas { SampleSlide() }
            case .person: SampleCamera(wide: true)
            case .you: SampleCamera()
            case .hall:
                Canvas { context, size in
                    let w = size.width, h = size.height
                    context.fill(Path(CGRect(x: 0, y: 0, width: w, height: h)), with: .color(Brand.deep))
                    context.fill(Path(roundedRect: CGRect(x: w * 0.22, y: h * 0.12, width: w * 0.56, height: h * 0.46), cornerRadius: 4),
                                 with: .color(Brand.paper))
                    for row in 0..<2 {
                        for seat in 0..<8 {
                            let r = CGRect(x: w * (0.08 + 0.11 * CGFloat(seat)), y: h * (0.68 + 0.17 * CGFloat(row)), width: w * 0.07, height: h * 0.12)
                            context.fill(Path(roundedRect: r, cornerRadius: 3), with: .color(row == 0 ? Brand.paperOat : Brand.paperHoney))
                        }
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A square that looks like a code and leads nowhere, for sample screens.
struct SampleCodeSquare: View {
    var side: CGFloat

    var body: some View {
        Canvas { context, size in
            let k = size.width / 21
            func cell(_ x: Int, _ y: Int, _ w: Int = 1, _ h: Int = 1) -> CGRect {
                CGRect(x: CGFloat(x) * k, y: CGFloat(y) * k, width: CGFloat(w) * k, height: CGFloat(h) * k)
            }
            var path = Path()
            var seed = 11
            for y in 0..<21 {
                for x in 0..<21 {
                    seed = (seed * 73 + 41) % 1009
                    let finder = (x < 7 && y < 7) || (x > 13 && y < 7) || (x < 7 && y > 13)
                    if !finder && seed % 5 < 2 { path.addRect(cell(x, y)) }
                }
            }
            for (x, y) in [(0, 0), (14, 0), (0, 14)] {
                path.addRect(cell(x, y, 7))
                path.addRect(cell(x, y + 6, 7))
                path.addRect(cell(x, y + 1, 1, 5))
                path.addRect(cell(x + 6, y + 1, 1, 5))
                path.addRect(cell(x + 2, y + 2, 3, 3))
            }
            context.fill(path, with: .color(Brand.night))
        }
        .frame(width: side, height: side)
        .accessibilityLabel("Sample QR code")
    }
}

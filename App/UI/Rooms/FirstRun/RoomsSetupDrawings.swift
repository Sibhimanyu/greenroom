//
//  RoomsSetupDrawings.swift
//  Greenroom Rooms
//
//  The right half of each setup page: the person's own picture and level, the switch to turn on in System
//  Settings drawn, the sign-in code, the three things of a first day, or one of the brand's pictures.
//

import SwiftUI

struct RoomsSetupSide: View {
    let flow: RoomsSetupFlow
    let devices: RoomsSetupDevices
    let meter: RoomsSettingsMeter
    let actions: RoomsSetupActions
    let picture: AnyView?

    var body: some View {
        switch flow.page {
        case .hello: RoomsArtFill(art: .speaker, focus: .trailing)
        case .camera: camera
        case .screen: sand { RoomsSwitchDrawing(pane: "Screen & System Audio Recording", on: flow.facts.screen) }
        case .signIn:
            if case .signingIn(let code) = flow.facts.account, !code.isEmpty {
                sand { codeCard(code) }
            } else {
                RoomsArtFill(art: .twoArmchairs)
            }
        case .zoom: RoomsArtFill(art: .smallMeeting)
        case .name: sand { cards }
        }
    }

    private func sand<Inside: View>(@ViewBuilder _ inside: () -> Inside) -> some View {
        inside()
            .padding(RoomsSpace.x6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Brand.quiet)
            .roomsOnCard()
    }

    // MARK: Camera and microphone

    @ViewBuilder private var camera: some View {
        let facts = flow.facts
        if facts.camera == .denied || facts.mic == .denied {
            sand {
                RoomsSwitchDrawing(pane: facts.camera == .denied ? "Camera" : "Microphone", on: false)
            }
        } else if facts.camera == .allowed {
            sand { live }
        } else {
            sand { waiting }
        }
    }

    private var waiting: some View {
        screen {
            VStack(spacing: RoomsSpace.x4) {
                Image(systemName: "person.crop.rectangle").font(.system(size: 54, weight: .light)).foregroundStyle(Brand.sketch)
                    .accessibilityHidden(true)
                Text("Your picture shows here").font(.rooms(.heading, .medium)).foregroundStyle(Brand.muted)
            }
        }
    }

    /// The picture\u{2019}s 16:9 place, filled or not.
    private func screen<Inside: View>(_ fill: Color = Brand.surface, @ViewBuilder _ inside: () -> Inside) -> some View {
        fill
            .aspectRatio(16.0 / 9, contentMode: .fit)
            .overlay(inside())
            .clipShape(RoundedRectangle(cornerRadius: RoomsCorner.roomSmall, style: .continuous))
    }

    private var live: some View {
        VStack(spacing: RoomsSpace.x2) {
            screen(Brand.quietDeep) {
                if let picture {
                    picture
                } else {
                    Text(noPicture).font(.rooms(.body, .medium)).foregroundStyle(Brand.muted)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Your camera picture")
            .padding(.bottom, RoomsSpace.x2)
            RoomsSetupLevel(meter: meter)
            pick("Camera", devices.cameraName, devices.cameras, actions.chooseCamera)
            if flow.facts.mic == .allowed { pick("Microphone", devices.micName, devices.mics, actions.chooseMic) }
        }
    }

    private var noPicture: String {
        if flow.facts.noCamera { return "No camera is connected" }
        return flow.note == SetupStepRules.staleCopyWords ? "No picture yet" : "Starting your camera\u{2026}"
    }

    private func pick(_ name: String, _ answer: String, _ choices: [RoomsSettingsChoice],
                      _ choose: @escaping (String) -> Void) -> some View {
        RoomsMenuButton(name: name, rows: {
            choices.map { choice in RoomsMenuRow(title: choice.name, isChosen: choice.isChosen) { choose(choice.id) } }
        }) {
            HStack(spacing: RoomsSpace.x2) {
                Text(name).font(.rooms(.body, .semibold)).layoutPriority(1)
                Spacer(minLength: RoomsSpace.x2)
                Text(answer).font(.rooms(.body)).foregroundStyle(Brand.muted).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, RoomsSpace.x4)
            .frame(height: 44)
            .background(Brand.surface, in: Capsule())
            .contentShape(Capsule())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(answer)")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Sign in

    private func codeCard(_ code: String) -> some View {
        VStack(spacing: RoomsSpace.x3) {
            Text("The page in your browser shows").font(.rooms(.body)).foregroundStyle(Brand.muted)
            Text(code).font(.rooms(.displayShort, weight: 700)).tracking(3).textSelection(.enabled)
                .lineLimit(1).minimumScaleFactor(0.5)
            Text("Check that it is the same code.").font(.rooms(.body)).foregroundStyle(Brand.muted)
        }
        .multilineTextAlignment(.center)
        .padding(RoomsSpace.x8)
        .frame(maxWidth: .infinity)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.roomSmall, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: The first day

    private var cards: some View {
        VStack(spacing: RoomsSpace.x3) {
            card(RoomsSymbol.people, "Add people", "One link brings them in.")
            card(RoomsSymbol.share, "Share", "Your screen, a window or your slides.")
            card(RoomsSymbol.record, "Record", "One press. The video is saved on this Mac.")
        }
    }

    private func card(_ symbol: String, _ title: String, _ line: String) -> some View {
        HStack(spacing: RoomsSpace.x4) {
            RoomsIcon(symbol)
                .frame(width: 48, height: 48)
                .background(Brand.liveSoft, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.rooms(.heading, .semibold))
                Text(line).font(.rooms(.small)).foregroundStyle(Brand.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(RoomsSpace.x4)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.roomSmall, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// The microphone as you speak: a row of bars that fills from the left.
private struct RoomsSetupLevel: View {
    @ObservedObject var meter: RoomsSettingsMeter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let bars = 28

    var body: some View {
        HStack(spacing: RoomsSpace.x3) {
            RoomsIcon(RoomsSymbol.mic, small: true).foregroundStyle(Brand.muted)
            HStack(spacing: 3) {
                ForEach(0..<Self.bars, id: \.self) { i in
                    Capsule().fill(Double(i) < meter.level * Double(Self.bars) ? Brand.live : Brand.line)
                        .frame(maxWidth: .infinity)
                        .frame(height: 14)
                }
            }
        }
        .padding(.horizontal, RoomsSpace.x4)
        .frame(height: 32)
        .animation(reduceMotion ? nil : .linear(duration: 0.1), value: meter.level)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Microphone level")
        .accessibilityValue("\(Int(meter.level * 100)) percent")
    }
}

/// System Settings, drawn: where Greenroom is and which switch to turn on.
struct RoomsSwitchDrawing: View {
    let pane: String
    let on: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(Brand.quietDeep).frame(width: 10, height: 10) }
                }
                .padding(.bottom, RoomsSpace.x3)
                Text("Privacy & Security").font(.rooms(.small)).foregroundStyle(Brand.muted)
                Text(pane).font(.rooms(.heading, .semibold)).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, RoomsSpace.x3)
                row(on: on, ringed: true) {
                    RoomsMark(height: 17).frame(width: 30, height: 30)
                        .background(Brand.quiet, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    Text(AppIdentity.appName).font(.rooms(.body, .semibold))
                }
                row(on: false, ringed: false) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Brand.quiet).frame(width: 30, height: 30)
                    Capsule().fill(Brand.quiet).frame(width: 90, height: 10)
                }
            }
            .padding(RoomsSpace.x5)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.roomSmall, style: .continuous))
            Text(on ? "It is on." : "Turn on the switch beside \(AppIdentity.appName).")
                .font(.rooms(.small, .medium)).foregroundStyle(Brand.muted)
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: 360)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("A drawing of System Settings, Privacy and Security, \(pane): the switch beside \(AppIdentity.appName)\(on ? " is on" : " to turn on")")
    }

    private func row<Name: View>(on: Bool, ringed: Bool, @ViewBuilder name: () -> Name) -> some View {
        HStack(spacing: RoomsSpace.x3) {
            name()
            Spacer(minLength: RoomsSpace.x2)
            Capsule().fill(on ? Brand.live : Brand.quietDeep).frame(width: 40, height: 24)
                .overlay(alignment: on ? .trailing : .leading) { Circle().fill(Brand.surface).padding(2) }
                .padding(4)
                .overlay(Capsule().strokeBorder(ringed && !on ? Brand.act : Color.clear, lineWidth: 2))
        }
        .padding(.vertical, RoomsSpace.x2)
    }
}

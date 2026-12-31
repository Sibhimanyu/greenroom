#!/bin/bash
# Several microphones (docs/specs/multiple-mics.md) off screen, SAMPLE names only: Settings > Devices > Microphone with the
# "Also record on their own tracks" switches (several on, none on, one input only), and the editor's "Main microphone" menu
# in the Sound section (a Record take and a meeting take, plus the off state). Light and dark.
# Usage: scripts/render/multiple-mics.sh [outdir]   (default $TMPDIR/greenroom-render/multiple-mics)
NAME=multiple-mics; source "$(dirname "$0")/lib.sh"
write_brand
cut=$(grep -n '^struct MicrophoneContent' App/UI/MicrophoneSection.swift | cut -d: -f1)
{ echo "import SwiftUI"; echo "import Foundation"
  echo 'enum LocalDeviceResolver { struct Microphone: Identifiable, Hashable { let id: String; let name: String; let isBuiltIn: Bool } }'
  sed -n "${cut},\$p" App/UI/MicrophoneSection.swift; } > "$STAGE/MicrophoneContent.swift"
# Only the pure rules of the editor's voices (the model object needs the take on disk).
{ echo "import SwiftUI"; echo 'enum InspectorRules { static func voicesLine(on: Bool, people: Int) -> String { on ? "Each person is a lane under the video. Open Voices to mute, solo or turn one up." : "The recording'"'"'s own mixed sound is used." } }'; sed -n '/^\/\/\/ The switch from plain values/,/^\/\/\/ Peaks as mirrored bars/p' App/Editor/EditorVoicesView.swift | sed '$d'; } > "$STAGE/VoicesContent.swift"
# The voices list's entry and the few VoiceRules values the mix rules read (VoiceRules itself needs the take's file names).
{ echo "import Foundation"; echo 'enum VoiceRules { static let sampleRate = 48_000 }'; sed -n '/^\/\/\/ R7: one line of `voices.json`/,/^}/p' App/Recording/VoiceRules.swift; } > "$STAGE/VoiceEntry.swift"
render multiple-mics-render multiple-mics-main.swift "$STAGE/Brand.swift" "$STAGE/MicrophoneContent.swift" "$STAGE/VoicesContent.swift" \
  App/Recording/ExtraMicRules.swift App/Editor/VoiceTracksRules.swift "$STAGE/VoiceEntry.swift"
finish

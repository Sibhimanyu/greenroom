#!/bin/bash
# Frames of the room-screen cards in motion (S9.10: question hop and line reveal, the flip-board QR and flipping digits, the glides to
# side by side, reduced motion), drawn the way the Mac draws them for the Projector and the recording, over a stand-in room picture.
# Off screen, PNGs only: nothing is launched and no window is shown. Also prints what one painted frame costs.
# Usage: scripts/render/card-motion.sh [outdir] [width]   (default $TMPDIR/greenroom-render/card-motion, 1920)
NAME=card-motion; source "$(dirname "$0")/lib.sh"
cp scripts/render/swift/card-motion-main.swift "$STAGE/main.swift"
printf 'enum StageKnockRules { static let codeLine = ""; static func browserLine(label: String, browser: String) -> String? { nil } }\nenum StageFrame { static let ink = (red: 16.0 / 255, green: 24.0 / 255, blue: 40.0 / 255) }\n' > "$STAGE/Stub.swift"
swiftc -O -o "$STAGE/card-motion" "$STAGE/main.swift" "$STAGE/Stub.swift" App/Presentation/StageCardDrawing.swift App/Presentation/StageCardPainter.swift \
  App/Questions/QuestionsRules.swift App/Questions/CardMotionRules.swift App/Questions/QuestionPlacementRules.swift App/Presentation/PresentationRules.swift App/Presentation/HopRules.swift App/WifiCam/QRCodeImage.swift \
  App/Recording/QuestionLogRules.swift App/Recording/QuestionLog.swift App/Recording/TakeFiles.swift 2>"$STAGE/err.txt" || { cat "$STAGE/err.txt"; exit 1; }
"$STAGE/card-motion" "$OUT" "${2:-1920}"
echo "$OUT"

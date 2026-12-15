#!/bin/bash
# Frames of the Stage question and join cards coming in and going out (stage-mode S9.10), off screen, as PNGs over a flat
# sample slide. Nothing is launched and no window is shown.
# Usage: scripts/render/card-motion.sh [outdir]   (default $TMPDIR/greenroom-render/card-motion)
NAME=card-motion; source "$(dirname "$0")/lib.sh"
cp scripts/render/swift/card-motion-main.swift "$STAGE/main.swift"
swiftc -O -o "$STAGE/card-motion" "$STAGE/main.swift" App/Presentation/StageCardDrawing.swift \
  App/Questions/QuestionsRules.swift App/Questions/CardMotionRules.swift App/Presentation/PresentationRules.swift 2>"$STAGE/err.txt" || { cat "$STAGE/err.txt"; exit 1; }
"$STAGE/card-motion" "$OUT"
echo "$OUT"

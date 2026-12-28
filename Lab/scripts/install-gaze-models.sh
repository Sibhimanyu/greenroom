#!/bin/bash
# Puts the converted gaze models (docs/specs/lab.md R44) where Greenroom Lab looks for them:
#   ~/Library/Application Support/Greenroom Lab/Models/   (or $GREENROOM_LAB_MODELS_DIR)
# Usage: Lab/scripts/install-gaze-models.sh <folder with the converted Core ML models>
# The folder holds UniGazeH14 / unigaze_h14 and UniGazeB16 / unigaze_b16, each an .mlpackage or an .mlmodelc.
#
# The weights are NON-COMMERCIAL (ModelGo Attribution-NonCommercial-ResponsibleAI 2.0). This copies them on this Mac only.
# Never put them in the repository, the app, a release or anywhere online.
set -euo pipefail

[ $# -eq 1 ] && [ -d "$1" ] || { echo "usage: $0 <folder with the converted models>" >&2; exit 64; }
FROM="$1"
TO="${GREENROOM_LAB_MODELS_DIR:-$HOME/Library/Application Support/Greenroom Lab/Models}"

# name, the other spelling, smallest and largest size in MB
MODELS=("UniGazeH14 unigaze_h14 1100 1450" "UniGazeB16 unigaze_b16 140 220")
found=0
for entry in "${MODELS[@]}"; do
  read -r name other low high <<<"$entry"
  source=""
  for candidate in "$name.mlmodelc" "$name.mlpackage" "$other.mlmodelc" "$other.mlpackage"; do
    [ -d "$FROM/$candidate" ] && { source="$FROM/$candidate"; break; }
  done
  if [ -z "$source" ]; then echo "$name: not in $FROM, skipped"; continue; fi
  # The bytes in the files, not the blocks they take, so a compressed or cloned copy measures the same.
  mb=$(( $(find "$source" -type f -exec stat -f %z {} + | awk '{s+=$1} END {print s+0}') / 1000000 ))
  if [ "$mb" -lt "$low" ] || [ "$mb" -gt "$high" ]; then
    echo "$name: $source is $mb MB, expected $low to $high MB. Not copied." >&2
    exit 1
  fi
  extension="${source##*.}"
  mkdir -p "$TO"
  # Copied beside the target and then renamed, so Lab never sees half a model.
  rm -rf "$TO/.$name.partial"
  cp -R "$source" "$TO/.$name.partial"
  rm -rf "$TO/$name.mlpackage" "$TO/$name.mlmodelc" "$TO/Compiled/$name.mlmodelc"
  mv "$TO/.$name.partial" "$TO/$name.$extension"
  echo "$name: $mb MB -> $TO/$name.$extension"
  found=$((found + 1))
done
[ "$found" -gt 0 ] || { echo "No model found in $FROM." >&2; exit 1; }
echo "Done. Reopen Greenroom Lab to use them."

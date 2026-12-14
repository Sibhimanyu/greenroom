#!/bin/bash
# Green screen or person finding, chosen by itself (studio-recording R67). SAMPLE pictures only: a generated figure (head,
# neck, shoulders, an arm) over a green field with uneven light and a little noise; never a real frame. For each scene it runs
# the real GreenScreenTracker (watch: found after ~2 s, the key, the mask united with a stand-in for Vision's guard mask, the
# spill pulled off the person) and draws the Cutout with the real CameraEffects.cutout. Scenes: a full green screen, green
# clothes in front of it, a partial screen (the person half outside it), no green at all, and the screen going away.
# Prints per-scene found/lost and the key's cost per frame.
# Usage: scripts/render/green-screen.sh [outdir]   (default $TMPDIR/greenroom-render/green-screen; the owner's copy: .context/green-screen-*.png)
NAME=green-screen; source "$(dirname "$0")/lib.sh"
render green-screen-render green-screen-main.swift \
  App/Stage/GreenScreenRules.swift App/Stage/GreenScreenKey.swift App/Stage/CameraEffects.swift App/Stage/MainPersonSelector.swift \
  App/Stage/CameraBackgroundChoice.swift App/Stage/CameraShapeRules.swift App/Layout/UnitRect.swift
finish

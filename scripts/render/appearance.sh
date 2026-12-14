#!/bin/bash
# Light and dark renders, off screen, sample data: Home's dock and name field and the
# Home pop-outs (frosted and solid, and the Mac switching appearance after launch),
# Settings -> Layouts, and the meeting bar.
# Usage: scripts/render/appearance.sh [outdir]   (default $TMPDIR/greenroom-render/appearance)
NAME=appearance; source "$(dirname "$0")/lib.sh"
stage_panels
# The dock buttons and mic meters are their own file now (App/UI/HomeDock.swift).
printf 'import AppKit\nenum WindowBackdrop: Equatable { case frosted, solid; static func transitionDuration(reduceMotion: Bool) -> TimeInterval { 0 } }\nenum WindowShareController { static func attach(to: NSWindow, dark: Bool, accessory: Bool = true) {} }\n' > "$STAGE/Stub.swift"
render home-render appearance-main.swift $PANEL_FILES App/UI/HomeDock.swift App/UI/WindowFrost.swift "$STAGE/Stub.swift" App/UI/Fields.swift App/UI/SolidSheet.swift App/Audio/MicLevelMonitor.swift App/UI/MicBarRules.swift
stage_layouts
render layouts-render appearance-layouts-main.swift $LAYOUT_FILES
render bar-render appearance-bar-main.swift $LAYOUT_FILES
finish

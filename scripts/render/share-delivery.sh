#!/bin/bash
# The Share pop-out's "How everyone sees it" row and Home's preview header with the merged label (spec studio-recording R69.2,
# R69.3), off screen with sample data. Usage: scripts/render/share-delivery.sh [outdir]
# (default $TMPDIR/greenroom-render/share-delivery)
NAME=share-delivery; source "$(dirname "$0")/lib.sh"
stage_layouts
render share-delivery-render share-delivery-main.swift $LAYOUT_FILES App/Stage/RecordTileRules.swift App/UI/PreviewModeViews.swift App/UI/PreviewModeRules.swift App/UI/Segmented.swift App/UI/SegmentedMath.swift App/WifiCam/WifiCamWire.swift App/WifiCam/WifiDeviceRules.swift
finish

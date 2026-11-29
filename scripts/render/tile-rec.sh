#!/bin/bash
# A video tile's name strip with the REC mark off screen (MeetingTileChrome, real source):
# wide, narrow, long name, muted, hand up. Usage: scripts/render/tile-rec.sh [outdir]
NAME=tile-rec; source "$(dirname "$0")/lib.sh"
write_brand
render tile-rec-render tile-rec-main.swift "$STAGE/Brand.swift" App/UI/MeetingTileChrome.swift App/UI/MeetingTheme.swift
finish

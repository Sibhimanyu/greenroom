#!/bin/bash
# The crash prompt off screen: the sheet collapsed, with "Show what's included" open
# (the whole summary, built by the real CrashSummary from a synthetic run with names in
# its logs, so the redaction shows), sent, and a failed send; light and dark. Nothing
# is launched and nothing is sent. The sheet is the real CrashReportSheetContent.
# Usage: scripts/render/crash-report.sh [outdir] (default $TMPDIR/greenroom-render/crash-report)
NAME=crash-report; source "$(dirname "$0")/lib.sh"
write_brand
render crash-report-render crash-report-main.swift "$STAGE/Brand.swift" App/UI/CrashReportSheet.swift \
  App/CrashReport/CrashReportRules.swift App/CrashReport/CrashIPS.swift App/CrashReport/LogRedaction.swift \
  App/CrashReport/LogSeverityRules.swift
finish

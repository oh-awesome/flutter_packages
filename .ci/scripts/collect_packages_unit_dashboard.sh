#!/bin/bash
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.

# 'Collect Dashboard Data' step entry: aggregate one round into a
# framework-data record. OBS daily-file archiving (--archive) runs only
# for daily builds; PR gate runs collect locally for the run log but do
# NOT upload to OBS (the dashboard tracks daily trends, not per-PR runs).
# Non-fatal: any failure only prints a warning.
# Ported from flutter_flutter ci/scripts/collect_sdk_unit_dashboard.sh.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ -n "${PR_FILE_PATHS:-}" ] || [ -n "${PR_URL:-}" ]; then
    # PR gate: local collection only, no OBS upload.
    python3 "$SCRIPT_DIR/collect_packages_unit_dashboard.py" "$@" \
        || echo "[$(date +%H:%M:%S)] WARN: packages dashboard collection failed (non-fatal)"
else
    # Daily build: collect + archive to the OBS daily file.
    python3 "$SCRIPT_DIR/collect_packages_unit_dashboard.py" --archive "$@" \
        || echo "[$(date +%H:%M:%S)] WARN: packages dashboard collection failed (non-fatal)"
fi
exit 0

#!/bin/bash
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.
#
# USE IN CI
# compileCMD: sh ./third_party/flutter_packages/.ci/compile.sh

# Get script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Check if Python 3 is available
if ! command -v python3 &> /dev/null; then
    echo "[ERROR] Python 3 is required but not installed."
    exit 1
fi

# Clear last round's HAPs: measure_hap_artifacts has no mtime filter, so a
# plugin that fails today would otherwise report yesterday's HAP as fresh.
WORK_DIR="${WORK_DIR:-$(pwd)}"
ARCHIVE_DIR="$WORK_DIR/Archive/out"
mkdir -p "$ARCHIVE_DIR"
rm -f "$ARCHIVE_DIR"/*-default-unsigned.hap

# Run the Python runner
python3 "$SCRIPT_DIR/build_hap_for_changed_packages.py"

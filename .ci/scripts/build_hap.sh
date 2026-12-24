#!/bin/bash
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

# Build HAP file
function build_hap() {
    WORK_DIR=$(pwd)
    PROJECT_DIR="$WORK_DIR/third_party"
    ARCHIVE_DIR="$WORK_DIR/Archive/out"
    # Fixed release mode: the dashboard sizeInfo trend must compare
    # like-for-like HAPs (a random debug/profile/release pick made the
    # daily size trend meaningless noise).
    BUILD_MODE="release"
    local project_name="$1"
    local hap_name="${2:-entry}"

    log_info "Checking Flutter environment"
    run_cmd "flutter doctor -v"

    cd "$PROJECT_DIR/$project_name" || {
        log_error "Cannot enter project directory: $PROJECT_DIR/$project_name"
        exit 1
    }

    local build_start_epoch
    build_start_epoch=$(date +%s)

    log_info "Building hap for $project_name in $BUILD_MODE mode"
    local build_cmd="flutter build hap --$BUILD_MODE"
    # Don't abort on the build exit code: `flutter build hap` returns non-zero
    # without a signing config (the compile node has none) yet still produces
    # the unsigned HAP. Success is judged by the fresh HAP below, not the exit.
    run_cmd "$build_cmd"

    # Archive HAP file
    local hap_source="$PROJECT_DIR/$project_name/ohos/entry/build/default/outputs/default/entry-default-unsigned.hap"
    local hap_dest="$ARCHIVE_DIR/$hap_name-default-unsigned.hap"

    if [[ ! -f "$hap_source" ]]; then
        log_error "HAP file not found: $hap_source"
        exit 1
    fi

    # Reject a stale HAP left over from an earlier build: its mtime must
    # be at or after this build's start, otherwise sizeInfo would measure
    # an old artifact.
    local hap_mtime
    hap_mtime=$(stat -c %Y "$hap_source" 2>/dev/null || stat -f %m "$hap_source" 2>/dev/null)
    if [[ -z "$hap_mtime" || "$hap_mtime" -lt "$build_start_epoch" ]]; then
        log_error "Stale HAP (mtime=${hap_mtime:-unknown} < build start=$build_start_epoch): $hap_source"
        exit 1
    fi

    log_info "Copying HAP file to archive"
    run_cmd "cp $hap_source $hap_dest"

    log_info "Tester compiled successfully"
}

build_hap "$@"

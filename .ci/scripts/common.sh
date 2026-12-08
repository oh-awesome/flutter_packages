#!/bin/bash
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.
#
# Common functions for CI scripts

# Logging functions
log_info() {
    echo "[INFO] $*"
}

log_warn() {
    echo "[WARN] $*"
}

log_error() {
    echo "[ERROR] $*" >&2
}

log_step() {
    echo "\n========================================"
    echo "$*"
    echo "========================================\n"
}

# Command execution wrapper
run_cmd() {
    local cmd="$1"
    echo "$ $cmd"
    eval "$cmd"
}

# Extract the PR number from a gitcode MR/PR URL. Accepts both
# merge_requests/<n> and pull/<n> forms (same as the dashboard
# collector's PR_NO_RE). Echoes the number, or nothing when absent.
extract_pr_no() {
    local url="${1:-}"
    [ -n "$url" ] || return 0
    echo "$url" | grep -oE '(merge_requests|pull)/[0-9]+' | grep -oE '[0-9]+' | head -n 1
}

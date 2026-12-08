#!/bin/bash
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.
#
# Dart analyze for changed packages (PR mode) - the flutter_packages
# counterpart of flutter_flutter's engine_analyze.sh (analyze before the
# expensive build so failures surface in minutes).
#
# RESERVED: not wired into any pipeline stage yet (the static-check
# steps were removed from the gate); kept for a future opt-in.
#
# Uses the repository's own tooling (script/tool flutter_plugin_tools.dart
# analyze --packages ...), same as the upstream .ci/targets/analyze.yaml.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/common.sh"

# 1. Ensure the repo tool's dependencies are installed (idempotent: only
#    re-runs pub get when pubspec.yaml is newer than pubspec.lock).
TOOL_DIR="$REPO_ROOT/script/tool"
if [ ! -f "$TOOL_DIR/pubspec.yaml" ]; then
    log_error "Tool pubspec.yaml not found: $TOOL_DIR"
    exit 1
fi

if [ ! -f "$TOOL_DIR/pubspec.lock" ] || \
   [ "$TOOL_DIR/pubspec.yaml" -nt "$TOOL_DIR/pubspec.lock" ]; then
    log_info "Installing tool dependencies"
    (cd "$TOOL_DIR" && dart pub get) || {
        log_error "dart pub get failed for script/tool"
        exit 1
    }
fi

# 2. Enumerate changed packages (any package touched by the PR, not only
#    those with tests - analyze applies to all package code).
# Falls back to the daily_packages list when PR_FILE_PATHS is not set
# (daily builds), so analyze always has packages to check.
if [ -n "${PR_FILE_PATHS:-}" ]; then
    LIST_MODE="--changed"
else
    LIST_MODE="--daily"
fi
# Fail closed on enumeration errors (e.g. malformed PR_FILE_PATHS):
# process substitution would swallow the exit code and silently analyze
# zero packages. Same pattern as run_parallel_shards.sh.
LIST_OUTPUT=$(python3 "$SCRIPT_DIR/list_changed_packages.py" "$LIST_MODE") || {
    log_error "Package enumeration failed; failing closed (malformed PR_FILE_PATHS?)"
    exit 1
}
PACKAGES=()
while IFS= read -r line; do
    [ -n "$line" ] && PACKAGES+=("$line")
done <<< "$LIST_OUTPUT"

if [ ${#PACKAGES[@]} -eq 0 ]; then
    log_info "No packages to analyze; skipping"
    exit 0
fi

# 3. Convert package roots (packages/<dir>/<sub>) to package names for the
#    repo tool's --packages argument.
PKG_NAMES=()
for pkg in "${PACKAGES[@]}"; do
    PKG_NAMES+=("$(basename "$pkg")")
done

log_info "Analyzing ${#PKG_NAMES[@]} package(s): ${PKG_NAMES[*]}"

cd "$REPO_ROOT"
dart run script/tool/bin/flutter_plugin_tools.dart analyze \
    --packages "$(IFS=,; echo "${PKG_NAMES[*]}")"
exit $?

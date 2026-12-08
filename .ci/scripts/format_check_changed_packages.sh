#!/bin/bash
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.
#
# Format check for changed packages (PR mode) - fast-fail before the build,
# mirroring flutter_flutter's format-before-build ordering. Follows the
# repository's existing dart-format idiom (see plugin_tools_format.sh).
#
# RESERVED: not wired into any pipeline stage yet (the static-check
# steps were removed from the gate); kept for a future opt-in.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/common.sh"

if [ -n "${PR_FILE_PATHS:-}" ]; then
    LIST_MODE="--changed"
else
    LIST_MODE="--daily"
fi
# Fail closed on enumeration errors (e.g. malformed PR_FILE_PATHS):
# process substitution would swallow the exit code and silently check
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
    log_info "No packages to check; skipping format check"
    exit 0
fi

FAILED=()

for pkg in "${PACKAGES[@]}"; do
    pkg_dir="$REPO_ROOT/$pkg"
    targets=()
    [ -d "$pkg_dir/lib" ] && targets+=("lib")
    [ -d "$pkg_dir/test" ] && targets+=("test")
    if [ ${#targets[@]} -eq 0 ]; then
        continue
    fi
    log_info "Format check: $pkg (${targets[*]})"
    (cd "$pkg_dir" && dart format --set-exit-if-changed --output=none "${targets[@]}") || {
        FAILED+=("$pkg")
    }
done

if [ ${#FAILED[@]} -gt 0 ]; then
    log_error "Format check failed for: ${FAILED[*]}"
    log_error "Run 'dart format lib test' in each package above and include the result in your PR."
    exit 1
fi

log_info "Format check passed for ${#PACKAGES[@]} package(s)"
exit 0

#!/bin/bash
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.
#
# 'Initialize Test Environment' test-step entry.
# Adapted from flutter_flutter ci/scripts/init_flutter_test_env.sh.
# Bootstraps the flutter tool, sets up the shared PUB_CACHE, and
# pre-warms pub dependencies for all packages that will be tested.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/test_utils.sh"

WORK_DIR="${WORK_DIR:-$(pwd)}"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
LOG_DIR="$WORK_DIR/Archive/out/unit_tests_logs"
LOG_FILE="$LOG_DIR/init_env_$TIMESTAMP.log"

# Set up shared PUB_CACHE (all shards use this to avoid concurrent pub gets)
SHARED_PUB_CACHE="$WORK_DIR/pub_cache_shared"
export PUB_CACHE="$SHARED_PUB_CACHE"

mkdir -p "$LOG_DIR"
mkdir -p "$PUB_CACHE"

# Save PUB_CACHE path for the shard runner
PUB_CACHE_FILE="$LOG_DIR/pub_cache_path.txt"
echo "$SHARED_PUB_CACHE" > "$PUB_CACHE_FILE"

print_log_on_exit() {
    echo "========== LOG FILE CONTENT ($LOG_FILE) =========="
    cat "$LOG_FILE"
    echo "========== END OF LOG FILE =========="
}

trap print_log_on_exit EXIT

log_step "Initializing Flutter Test Environment"
log_info "PUB_CACHE: $SHARED_PUB_CACHE | Log: $LOG_FILE"

log_step "Step 1/3: Pre-warm Flutter tool"
flutter --version >> "$LOG_FILE" 2>&1
exit_code=$?
if [ $exit_code -eq 0 ]; then
    log_info "Flutter tool ready"
else
    log_error "Flutter tool not available (exit code: $exit_code)"
    exit 1
fi

log_step "Step 2/3: Pre-warm pub dependencies for test packages"

# Use the same package list mode as the shards that follow
if [ -n "${PR_FILE_PATHS:-}" ]; then
    LIST_MODE="--changed-test"
else
    LIST_MODE="--daily-test"
fi

# Fail closed on enumeration errors (e.g. malformed PR_FILE_PATHS).
LIST_OUTPUT=$(python3 "$SCRIPT_DIR/list_changed_packages.py" "$LIST_MODE") || {
    log_error "Package enumeration failed; failing closed (malformed PR_FILE_PATHS?)"
    exit 1
}
PACKAGES=()
while IFS= read -r line; do
    [ -n "$line" ] && PACKAGES+=("$line")
done <<< "$LIST_OUTPUT"

if [ ${#PACKAGES[@]} -eq 0 ]; then
    log_info "No packages to pre-warm"
    exit 0
fi

log_info "Pre-warming ${#PACKAGES[@]} package(s)"

FAILED=()
for pkg in "${PACKAGES[@]}"; do
    pkg_path="$REPO_ROOT/$pkg"
    if ! init_package "$pkg_path" 300 "$LOG_FILE"; then
        FAILED+=("$(basename "$pkg")")
    fi
done

if [ ${#FAILED[@]} -gt 0 ]; then
    # Daily builds must not abort on a single package's init failure:
    # that would skip the shards AND the dashboard collection, leaving
    # no report at all. Continue; the affected package's test shard
    # reports its own failure, and the dashboard records every package.
    log_warn "Failed to initialize: ${FAILED[*]} (their shards will report the failure; continuing)"
    write_log "$LOG_FILE" "WARN" "Initialized $((${#PACKAGES[@]}-${#FAILED[@]}))/${#PACKAGES[@]} package(s); ${#FAILED[@]} failed: ${FAILED[*]}"
else
    write_log "$LOG_FILE" "INFO" "All ${#PACKAGES[@]} package(s) initialized successfully"
fi

log_step "Step 3/3: Clean Flutter tool locks"
# The locks live in the Flutter SDK root, not the packages repo;
# resolve the SDK from the flutter executable on PATH.
FLUTTER_CMD_PATH=$(command -v flutter || true)
if [ -n "$FLUTTER_CMD_PATH" ]; then
    FLUTTER_SDK_ROOT=$(cd "$(dirname "$FLUTTER_CMD_PATH")/.." && pwd)
    clean_flutter_locks "$FLUTTER_SDK_ROOT"
else
    log_warn "flutter not found on PATH; skipping lock cleanup"
fi

log_step "Complete: all packages initialized"

trap - EXIT

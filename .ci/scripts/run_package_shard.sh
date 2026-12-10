#!/bin/bash
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.
#
# Per-package shard runner - the flutter_packages counterpart of
# flutter_flutter's run_shard_test.sh (which drives dev/bots/test.dart).
#
# Usage: run_package_shard.sh <package-root>
#   package-root: path relative to the repo root,
#                 e.g. packages/url_launcher/url_launcher_ohos
#
# Automatically retries on segfault (exit code 134/139) caused by
# concurrent flutter test processes competing for shared caches,
# and on asset write conflicts. Sets FLUTTER_ALREADY_LOCKED and
# uses the shared PUB_CACHE from init_test_env.sh.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/test_utils.sh"

PKG_ROOT="${1:?Usage: run_package_shard.sh <package-root>}"

if [[ ! -f "$REPO_ROOT/$PKG_ROOT/pubspec.yaml" ]]; then
    log_error "pubspec.yaml not found: $REPO_ROOT/$PKG_ROOT"
    exit 1
fi

export OHOS_CI=true
export FLUTTER_ALREADY_LOCKED=true

# Use the shared PUB_CACHE set up by init_test_env.sh
export PUB_CACHE="$(get_shared_pub_cache)"

MAX_RETRIES=2

LOG_DIR="$WORK_DIR/Archive/out/unit_tests_logs"
mkdir -p "$LOG_DIR"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
PKG_NAME=$(basename "$PKG_ROOT")
LOG_FILE="$LOG_DIR/shard_${PKG_NAME}_$TIMESTAMP.log"

# Coverage output: per-shard lcov inside the package's coverage dir; the
# scheduler collects lcov_*.info files after all shards finish.
COVERAGE_DIR="$REPO_ROOT/$PKG_ROOT/coverage"
COVERAGE_OUT="$COVERAGE_DIR/lcov_${PKG_NAME}.info"

# Machine report (dart-test JSON Lines protocol) for the OBS dashboard
# collector: reports/<shard>/metrics_<epoch_us>.json
REPORT_DIR="$LOG_DIR/reports/$PKG_NAME"
mkdir -p "$REPORT_DIR"
METRICS_EPOCH_US=$(date +%s%6N)
METRICS_FILE="$REPORT_DIR/metrics_${METRICS_EPOCH_US}.json"

echo "[$(date +%H:%M:%S)] START: shard=$PKG_NAME ($PKG_ROOT)" | tee "$LOG_FILE"

# Pure Dart packages (no flutter dependency, e.g. pigeon) must run on
# the standalone VM: dart:mirrors is unavailable under flutter test.
# Mirrors script/tool DartTestCommand's requiresFlutter() routing, which
# checks both dependencies and dev_dependencies.
requires_flutter() {
    python3 -c "
import sys, yaml
d = yaml.safe_load(open(sys.argv[1], encoding='utf-8'))
deps = d.get('dependencies') or {}
dev_deps = d.get('dev_dependencies') or {}
sys.exit(0 if 'flutter' in deps or 'flutter' in dev_deps else 1)
" "$REPO_ROOT/$PKG_ROOT/pubspec.yaml"
}

# Compute once (python3 + PyYAML cold start is not free); retries and the
# coverage hint below reuse the cached result.
USE_FLUTTER=false
requires_flutter && USE_FLUTTER=true

run_test() {
    cd "$REPO_ROOT/$PKG_ROOT"
    # The metrics file is truncated per attempt so a retry cannot append
    # a second attempt's cases to the first one's.
    : > "$METRICS_FILE"
    if [ "$USE_FLUTTER" = true ]; then
        # init_test_env.sh pre-warmed this exact package set; only re-run
        # pub get when the package config is missing (avoids redundant
        # shared-PUB_CACHE lock contention across concurrent shards).
        [ -f .dart_tool/package_config.json ] || flutter pub get >> "$LOG_FILE" 2>&1 || {
            log_error "flutter pub get failed for $PKG_ROOT"
            return 1
        }
        # stdout = pure dart-test JSON Lines protocol (dashboard input);
        # stderr (build progress/warnings) goes only to the human log.
        # 20-minute cap so a hung test cannot consume the round's budget.
        timeout 1200 flutter test --branch-coverage --machine \
            --coverage-path="$COVERAGE_OUT" 2>> "$LOG_FILE" \
            | tee "$METRICS_FILE" >> "$LOG_FILE"
        return ${PIPESTATUS[0]}
    fi
    [ -f .dart_tool/package_config.json ] || dart pub get >> "$LOG_FILE" 2>&1 || {
        log_error "dart pub get failed for $PKG_ROOT"
        return 1
    }
    # The OHOS standalone VM does not support the VM-service coverage
    # flags, so pure Dart shards run without coverage (the scheduler
    # tolerates a missing lcov file).
    echo "[$(date +%H:%M:%S)] INFO: pure Dart package - dart test on the standalone VM (no coverage)" | tee -a "$LOG_FILE"
    timeout 1200 dart test --reporter=json 2>> "$LOG_FILE" \
        | tee "$METRICS_FILE" >> "$LOG_FILE"
    return ${PIPESTATUS[0]}
}

attempt=0
exit_code=0

while [ $attempt -le $MAX_RETRIES ]; do
    log_offset=$(wc -c < "$LOG_FILE")
    run_test
    exit_code=$?

    # SIGABRT: exit code 134 (signal 6), SIGSEGV: exit code 139 (signal 11)
    if [ $exit_code -eq 134 ] || [ $exit_code -eq 139 ]; then
        attempt=$((attempt + 1))
        if [ $attempt -le $MAX_RETRIES ]; then
            echo "[$(date +%H:%M:%S)] RETRY ($attempt/$MAX_RETRIES): shard=$PKG_NAME (segfault exit=$exit_code)" | tee -a "$LOG_FILE"
            sleep 10
            continue
        fi
    fi

    # Transient concurrent-build conflicts (same class as the
    # flutter_flutter shard runner): exit 1 with a race signature in the
    # current attempt's log.
    if [ $exit_code -eq 1 ] && tail -c +$((log_offset + 1)) "$LOG_FILE" | grep -Eq "Could not write file to|Cannot copy file to|failed to copy file"; then
        attempt=$((attempt + 1))
        if [ $attempt -le $MAX_RETRIES ]; then
            echo "[$(date +%H:%M:%S)] RETRY ($attempt/$MAX_RETRIES): shard=$PKG_NAME (asset write/copy conflict)" | tee -a "$LOG_FILE"
            sleep 15
            continue
        fi
    fi

    break
done

if [ -f "$COVERAGE_OUT" ]; then
    echo "[$(date +%H:%M:%S)] COVERAGE: $COVERAGE_OUT" | tee -a "$LOG_FILE"
elif [ "$USE_FLUTTER" = true ]; then
    echo "[$(date +%H:%M:%S)] WARN: no coverage file at $COVERAGE_OUT" | tee -a "$LOG_FILE"
else
    echo "[$(date +%H:%M:%S)] INFO: pure Dart shard runs without coverage (by design)" | tee -a "$LOG_FILE"
fi

if [ $exit_code -eq 0 ]; then
    echo "[$(date +%H:%M:%S)] PASS: shard=$PKG_NAME" | tee -a "$LOG_FILE"
else
    echo "[$(date +%H:%M:%S)] FAIL: shard=$PKG_NAME (exit=$exit_code, log=$LOG_FILE)" | tee -a "$LOG_FILE"
fi

exit $exit_code

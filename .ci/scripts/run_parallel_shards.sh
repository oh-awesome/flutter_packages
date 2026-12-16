#!/bin/bash
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.
#
# Single-machine bounded-concurrency shard scheduler - the flutter_packages
# counterpart of flutter_flutter's run_parallel_shards.sh.
#
# Strategy: bounded concurrency pool with heavy-first (LPT) ordering -
# launch the packages with the most test files first, keeping at most
# MAX_CONCURRENT_SHARDS (default 8) shards running at any time. This caps
# peak resource usage regardless of package count and avoids the blind
# fixed-delay stagger of the former two-wave scheduler.
#
# Every shard runs with --branch-coverage; after all shards finish the
# shard lcov files are merged into lcov.info and an HTML report is
# generated (genhtml), archived under $WORK_DIR/Archive/out.
#
# Usage: run_parallel_shards.sh [--all|--daily]
#   default: PR mode - changed packages from PR_FILE_PATHS
#   --all:   full mode - every package with a test/ directory
#   --daily: daily mode - daily_packages list from .ci_ohos.yaml

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/test_utils.sh"

MODE="--changed-test"
if [ "${1:-}" = "--all" ]; then
    MODE="--all-test"
elif [ "${1:-}" = "--daily" ]; then
    MODE="--daily-test"
elif [ -z "${PR_FILE_PATHS:-}" ]; then
    # No PR context (daily builds): fall back to the daily_packages list
    MODE="--daily-test"
fi

export OHOS_CI=true
export FLUTTER_ALREADY_LOCKED=true
export PUB_CACHE="$(get_shared_pub_cache)"

# Round identity for the dashboard coverage status
ROUND_START_EPOCH=$(date +%s)
ROUND_ID=$(date -d "@$ROUND_START_EPOCH" +unit_tests_%Y%m%d_%H%M%S 2>/dev/null || date -r "$ROUND_START_EPOCH" +unit_tests_%Y%m%d_%H%M%S)

LOG_DIR="$WORK_DIR/Archive/out/unit_tests_logs"
mkdir -p "$LOG_DIR"

# Round window marker for the dashboard collector, and removal of the
# previous round's per-shard metrics so stale files cannot leak into
# this round's record.
echo "$ROUND_START_EPOCH" > "$LOG_DIR/round_start_epoch.txt"
find "$LOG_DIR/reports" -mindepth 2 -maxdepth 2 -type f -name 'metrics_*.json' -delete 2>/dev/null || true

# --- Remove stale per-shard lcov files before launching --------------------
find "$REPO_ROOT/packages" -type f -name 'lcov_*.info' -delete 2>/dev/null || true

# --- Enumerate packages for this mode -------------------------------------

# Fail closed on enumeration errors (e.g. malformed PR_FILE_PATHS):
# a required gate step must not silently pass with zero cases.
LIST_OUTPUT=$(python3 "$SCRIPT_DIR/list_changed_packages.py" "$MODE") || {
    log_error "Package enumeration failed; failing closed (malformed PR_FILE_PATHS?)"
    exit 1
}
PACKAGES=()
while IFS= read -r line; do
    [ -n "$line" ] && PACKAGES+=("$line")
done <<< "$LIST_OUTPUT"

if [ ${#PACKAGES[@]} -eq 0 ]; then
    log_info "No packages to test in this mode ($MODE); nothing to do"
    exit 0
fi

log_info "Testing ${#PACKAGES[@]} package(s) in mode $MODE"

# --- Sort by test-file count (heavy first) ---------------------------------

declare -A TEST_COUNTS=()
for pkg in "${PACKAGES[@]}"; do
    count=$(find "$REPO_ROOT/$pkg/test" -name '*_test.dart' -type f 2>/dev/null | wc -l)
    TEST_COUNTS[$pkg]=$count
done

SORTED_PACKAGES=$(for pkg in "${PACKAGES[@]}"; do
    echo "${TEST_COUNTS[$pkg]} $pkg"
done | sort -r -n | awk '{print $2}')

# --- Helper: launch a shard -------------------------------------------------

# Keyed by the full package path: basenames can collide across federated
# plugin families (e.g. two <name>_ohos leaves), which would lose PIDs.
declare -A SHARD_PIDS

launch_shard() {
    local pkg="$1"
    bash "$SCRIPT_DIR/run_package_shard.sh" "$pkg" &
    local pid=$!
    SHARD_PIDS[$pkg]=$pid
    echo "[$(date +%H:%M:%S)] START: $(basename "$pkg") (pid=$pid)"
}

# --- Bounded concurrency pool (heavy first) ----------------------------------
# Peak concurrency is capped at MAX_CONCURRENT regardless of package count;
# a new shard launches as soon as a slot frees up (no blind fixed delay).

MAX_CONCURRENT="${MAX_CONCURRENT_SHARDS:-8}"

mapfile -t SORTED_ARR <<< "$SORTED_PACKAGES"

echo "[$(date +%H:%M:%S)] Launching ${#SORTED_ARR[@]} shard(s), max $MAX_CONCURRENT concurrent"
for ((i = 0; i < ${#SORTED_ARR[@]}; i++)); do
    while [ "$(jobs -rp | wc -l)" -ge "$MAX_CONCURRENT" ]; do sleep 5; done
    launch_shard "${SORTED_ARR[$i]}"
done

# --- Wait for all shards ------------------------------------------------------

FAILED_SHARDS=()
PASSED_SHARDS=()

for pkg in "${!SHARD_PIDS[@]}"; do
    pid=${SHARD_PIDS[$pkg]}
    if wait "$pid"; then
        PASSED_SHARDS+=("$pkg")
    else
        FAILED_SHARDS+=("$pkg")
    fi
done

# --- Merge sharded coverage data & generate HTML report ---------------------
#
# Notes (verified against lcov 1.16 behaviour):
#  - `lcov --add-tracefile` rewrites tracefiles and DROPS BRDA branch
#    records unless --rc lcov_branch_coverage=1 is passed. Since shards
#    collect branch coverage, the rc flag is mandatory here.
#  - Fallback (lcov unavailable): plain concatenation of the shard files.

LCOV_FILES=()
while IFS= read -r f; do
    [ -n "$f" ] && LCOV_FILES+=("$f")
done < <(find "$REPO_ROOT/packages" -type f -name 'lcov_*.info' 2>/dev/null)

if [ ${#LCOV_FILES[@]} -gt 0 ]; then
    mkdir -p "$LOG_DIR/reports"
    MERGED_LCOV="$LOG_DIR/reports/lcov.info"

    # Ensure lcov is available; install if missing
    if ! command -v lcov >/dev/null 2>&1 || ! command -v genhtml >/dev/null 2>&1; then
        if command -v apt-get >/dev/null 2>&1; then
            log_info "lcov not found, attempting installation..."
            apt-get update -qq 2>/dev/null || true
            apt-get install -y lcov 2>/dev/null || log_warn "apt-get install lcov failed"
        else
            log_warn "apt-get not available, cannot install lcov; falling back to concatenation"
        fi
    fi

    # Normalize each shard lcov: prepend TN + absolute SF paths
    NORM_DIR=$(mktemp -d)
    NORM_FILES=()
    for f in "${LCOV_FILES[@]}"; do
        pkg_dir=$(cd "$(dirname "$(dirname "$f")")" && pwd)
        norm="$NORM_DIR/$(basename "$f")"
        echo "TN:dart_unit_tests" > "$norm"
        sed "s|^SF:|SF:$pkg_dir/|" "$f" >> "$norm"
        NORM_FILES+=("$norm")
    done

    if command -v lcov >/dev/null 2>&1; then
        lcov_args=()
        for f in "${NORM_FILES[@]}"; do
            lcov_args+=(--add-tracefile "$f")
        done
        lcov "${lcov_args[@]}" --rc lcov_branch_coverage=1 \
            --output-file "$MERGED_LCOV" 2>/dev/null \
            || cat "${NORM_FILES[@]}" > "$MERGED_LCOV"
    else
        cat "${NORM_FILES[@]}" > "$MERGED_LCOV"
    fi
    rm -rf "$NORM_DIR"
    echo "[$(date +%H:%M:%S)] Coverage: merged ${#LCOV_FILES[@]} file(s) -> $MERGED_LCOV"

    # Exclude code-generated Dart sources so the HTML report and BRDA status
    # match the dashboard. Rules come from the shared patterns file also read
    # by collect_packages_unit_dashboard.py (_is_generated_source), so the two
    # cannot drift. Filter whole SF sections; works on lcov-merged and
    # concatenated tracefiles alike.
    GEN_PATTERNS="$REPO_ROOT/.ci/resources/generated_source_patterns.txt"
    FILTERED_LCOV="$MERGED_LCOV.filtered"
    awk -F: -v pfile="$GEN_PATTERNS" '
        BEGIN {
            n = 0;
            while ((getline line < pfile) > 0) {
                sub(/#.*/, "", line);
                gsub(/^[ \t]+|[ \t]+$/, "", line);
                if (line != "") pats[++n] = line;
            }
            close(pfile);
        }
        /^SF:/ {
            sf = tolower(substr($0, 4)); gsub(/\\/, "/", sf);
            skip = 0;
            for (i = 1; i <= n; i++) if (sf ~ pats[i]) { skip = 1; break }
        }
        { if (!skip) print }
    ' "$MERGED_LCOV" > "$FILTERED_LCOV" && mv "$FILTERED_LCOV" "$MERGED_LCOV"

    HTML_REPORT_DIR="$LOG_DIR/reports/coverage_html"
    GENHTML_OK=true
    if command -v genhtml >/dev/null 2>&1; then
        genhtml "$MERGED_LCOV" -o "$HTML_REPORT_DIR" \
            --branch-coverage --no-function-coverage \
            --ignore-errors source 2>/dev/null \
            && echo "[$(date +%H:%M:%S)] Coverage: HTML report -> $HTML_REPORT_DIR/index.html" \
            || { GENHTML_OK=false; echo "[$(date +%H:%M:%S)] WARN: genhtml failed"; }
    else
        echo "[$(date +%H:%M:%S)] WARN: genhtml not available, skipping HTML report"
    fi

    # Coverage status for the OBS dashboard collector
    # (reports/coverage_runs/<run_id>/status.txt): unique BRDA records in
    # the merged lcov, the repo HEAD they were measured at, and the run
    # status.
    SOURCE_HEAD=$(git -C "$REPO_ROOT" rev-parse HEAD 2>/dev/null || echo unknown)
    read -r BRDA_TOTAL BRDA_HIT <<< "$(
        awk -F: '
            /^SF:/ { sf = substr($0, 4) }
            /^BRDA:/ {
                split(substr($0, 6), a, ",");
                key = sf SUBSEP a[1] SUBSEP a[2] SUBSEP a[3];
                taken = (a[4] != "-" && a[4] + 0 > 0) ? 1 : 0;
                if (!(key in seen)) {
                    seen[key] = taken; total++;
                } else {
                    # Same branch recorded by several shards: hit if ANY
                    # shard took it (first-record-wins would undercount).
                    seen[key] = seen[key] || taken;
                }
            }
            END {
                for (k in seen) hit += seen[k];
                printf "%d %d\n", total + 0, hit + 0
            }
        ' "$MERGED_LCOV")"
    STATUS_DIR="$LOG_DIR/reports/coverage_runs/$ROUND_ID"
    mkdir -p "$STATUS_DIR"
    STATUS="complete"
    if [ "$GENHTML_OK" != "true" ]; then
        STATUS="report_failed"
    fi
    {
        echo "run_id=$ROUND_ID"
        echo "source_head=$SOURCE_HEAD"
        echo "brda=$BRDA_TOTAL"
        echo "brda_hit=$BRDA_HIT"
        echo "status=$STATUS"
    } > "$STATUS_DIR/status.txt"
    echo "[$(date +%H:%M:%S)] Coverage: dashboard status $STATUS (BRDA $BRDA_HIT/$BRDA_TOTAL) -> $STATUS_DIR/status.txt"
else
    echo "[$(date +%H:%M:%S)] Coverage: no shard lcov files found"
fi

# --- Summary -------------------------------------------------------------------

TOTAL_SHARDS=$((${#PASSED_SHARDS[@]} + ${#FAILED_SHARDS[@]}))

echo ""
echo "=========================================="
echo "  Parallel Shard Test Summary"
echo "=========================================="
echo "  Mode: $MODE"
echo "  Passed: ${#PASSED_SHARDS[@]} / $TOTAL_SHARDS"
for label in "${PASSED_SHARDS[@]}"; do
    echo "    PASS: $label"
done
if [ ${#FAILED_SHARDS[@]} -gt 0 ]; then
    echo "  Failed: ${#FAILED_SHARDS[@]} / $TOTAL_SHARDS"
    for label in "${FAILED_SHARDS[@]}"; do
        echo "    FAIL: $label"
    done
fi
echo ""
echo "  Logs: $LOG_DIR"
echo "  Reports: $LOG_DIR/reports/"

if [ ${#FAILED_SHARDS[@]} -gt 0 ]; then
    echo "  RESULT: FAIL (${#FAILED_SHARDS[@]} shard(s) failed)"
    exit 1
fi

echo "  RESULT: ALL PASSED"
exit 0

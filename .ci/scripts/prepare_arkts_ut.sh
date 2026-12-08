#!/bin/bash
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.
#
# Prepare the ArkTS UT resource package (route A: device-machine rebuild).
#
# The compile node does NOT build ohosTest HAPs here: coverage
# instrumentation (hvigor GenerateDeviceCoverage) requires a signed HAP at
# build time, and signing lives on the device machine. So this step only
# enumerates the plugins with an ohosTest example, writes the resource
# config + packages.list, and clones the tests@packages_UT driver. The
# device machine (testcases/ArktsUt.py) checks out the flutter_packages
# source, injects signing, rebuilds each ohosTest via `hvigorw onDeviceTest`
# (signed + instrumented), installs and runs `aa test -s coverage true`.
# This mirrors flutter_flutter's flutter_UT flow (ArkTSUnitTest.py).
#
# Resource package layout (contract for the device driver):
#   Archive/out/tests/resource/
#     flutter.version          flutter branch under test
#     packages.base_branch     flutter_packages base branch (daily checkout)
#     packages.pr_no           PR number (when PR_URL is set; daily: absent)
#     packages.list            plugin leaf names with an ohosTest example
#
# Usage: prepare_arkts_ut.sh [--all|--daily] [tests-branch]
#   default: PR mode (changed packages with ohosTest)
#   --all:   every package with ohosTest
#   --daily: the daily_packages list
#   tests-branch: CPF-Flutter/tests branch to clone (default packages_UT);
#          pass '' for a resource-only package without cloning.
# Environment:
#   PR_URL - optional MR URL to extract the PR number from

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/common.sh"

WORK_DIR=$(pwd)
PROJECT_DIR="$WORK_DIR/third_party"
ARCHIVE_DIR="$WORK_DIR/Archive/out"
TESTS_URL="https://gitcode.com/CPF-Flutter/tests.git"

MODE="--changed"
if [ "${1:-}" = "--all" ]; then
    MODE="--all"
    shift
elif [ "${1:-}" = "--daily" ]; then
    MODE="--daily"
    shift
elif [ -z "${PR_FILE_PATHS:-}" ]; then
    MODE="--daily"
fi
TESTS_BRANCH="${1-packages_UT}"

# --- Enumerate ohosTest example projects -------------------------------------
# Fail closed on enumeration errors (e.g. malformed PR_FILE_PATHS).
PROJECTS_OUTPUT=$(python3 "$SCRIPT_DIR/locate_ohos_test_projects.py" "$MODE") || {
    log_error "ohosTest project enumeration failed; failing closed (malformed PR_FILE_PATHS?)"
    exit 1
}
PROJECTS=()
while IFS=$'\t' read -r pkg_root project_dir module_name test_rel; do
    [ -n "$pkg_root" ] && PROJECTS+=("$pkg_root|$project_dir|$module_name|$test_rel")
done <<< "$PROJECTS_OUTPUT"

# Only example app projects are buildable ohosTest hosts; the plugin's own
# ohos HAR module (project_dir=ohos) has no app build infrastructure.
BUILDABLE=()
for entry in "${PROJECTS[@]}"; do
    IFS='|' read -r pkg_root project_dir module_name test_rel <<< "$entry"
    if [ "$project_dir" = "ohos" ]; then
        log_info "Skipping HAR-module ohosTest (device rebuilds the example): $pkg_root"
        continue
    fi
    BUILDABLE+=("$pkg_root")
done

if [ ${#BUILDABLE[@]} -eq 0 ]; then
    log_info "No example ohosTest projects in this mode ($MODE); nothing to do"
    exit 0
fi

log_info "Preparing ArkTS UT resources for ${#BUILDABLE[@]} package(s) (device-machine rebuild)"

# --- Optional: clone the tests repo (driver) ---------------------------------

if [ -n "$TESTS_BRANCH" ]; then
    log_info "Cloning tests repo (branch: $TESTS_BRANCH)"
    (cd "$PROJECT_DIR" && git clone -b "$TESTS_BRANCH" "$TESTS_URL") || {
        log_error "Failed to clone $TESTS_URL@$TESTS_BRANCH"
        exit 1
    }
fi

if [ -n "$TESTS_BRANCH" ]; then
    RESOURCE_DIR="$PROJECT_DIR/tests/resource"
else
    RESOURCE_DIR="$ARCHIVE_DIR/tests/resource"
fi
mkdir -p "$RESOURCE_DIR"

# --- Config files -------------------------------------------------------------

flutter_version=""
if [ -d "$PROJECT_DIR/flutter_flutter" ]; then
    flutter_version=$(git -C "$PROJECT_DIR/flutter_flutter" rev-parse --abbrev-ref HEAD 2>/dev/null)
fi
echo "$flutter_version" > "$RESOURCE_DIR/flutter.version"

base_branch="${TARGET_BRANCH:-oh-3.44.9-dev}"
echo "$base_branch" > "$RESOURCE_DIR/packages.base_branch"

if [ -n "${PR_URL:-}" ]; then
    pr_no=$(echo "$PR_URL" | grep -oP 'merge_requests/\K[0-9]+')
    if [ -n "$pr_no" ]; then
        echo "$pr_no" > "$RESOURCE_DIR/packages.pr_no"
    fi
fi

# Plugin leaf names (the device driver resolves each to its example project).
for pkg_root in "${BUILDABLE[@]}"; do
    basename "$pkg_root"
done > "$RESOURCE_DIR/packages.list"

# Move the assembled package (cloned driver + resources) into Archive.
if [ -n "$TESTS_BRANCH" ]; then
    mkdir -p "$ARCHIVE_DIR"
    rm -rf "$ARCHIVE_DIR/tests"
    run_cmd "mv $PROJECT_DIR/tests $ARCHIVE_DIR/tests"
fi

log_info "ArkTS UT resource package prepared at $RESOURCE_DIR"
log_info "Packages: $(tr '\n' ' ' < "$RESOURCE_DIR/packages.list")"
exit 0
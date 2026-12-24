#!/bin/bash
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

WORK_DIR=$(pwd)
PROJECT_DIR="$WORK_DIR/third_party"
ARCHIVE_DIR="$WORK_DIR/Archive/out"

prepare_integration_test() {
    local base_branch="$1"

    if [[ -z "$base_branch" ]]; then
        log_error "base_branch is required"
        exit 1
    fi

    local tests_dir="$PROJECT_DIR/tests"
    if [[ ! -d "$tests_dir" ]]; then
        log_error "tests directory not found: $tests_dir"
        exit 1
    fi

    local resource_dir="$tests_dir/resource"
    run_cmd "mkdir -p $resource_dir"

    log_info "Generating config files for integration test"

    local flutter_version=""
    local flutter_dir="$PROJECT_DIR/flutter_flutter"
    if [[ -d "$flutter_dir" ]]; then
        flutter_version=$(git -C "$flutter_dir" rev-parse --abbrev-ref HEAD 2>/dev/null)
    fi
    if [[ -z "$flutter_version" || "$flutter_version" == "HEAD" ]]; then
        # No flutter checkout (standalone integration pipeline without
        # preCompile) or a detached HEAD ("HEAD"). This dedicated branch
        # is locked to the SDK that Prepare Flutter clones in
        # .ci_ohos.yaml (args[1]); the packages branch name is not a
        # valid flutter_flutter ref. Hardcoded default mirrors the
        # base_branch pattern in prepare_arkts_ut.sh, whose own
        # flutter_version fallback still writes base_branch.
        flutter_version="oh-3.44.9-dev"
        log_info "flutter_flutter missing/detached; flutter.version fallback: $flutter_version"
    fi
    log_info "flutter.version: $flutter_version"
    echo "$flutter_version" > "$resource_dir/flutter.version"

    log_info "packages.base_branch: $base_branch"
    echo "$base_branch" > "$resource_dir/packages.base_branch"

    # PR number is optional: daily builds have no PR_URL and the driver
    # falls back to the synced branch when packages.pr_no is absent.
    local pr_no=""
    if [[ -n "${PR_URL:-}" ]]; then
        pr_no=$(extract_pr_no "$PR_URL")
    fi
    if [[ -n "$pr_no" ]]; then
        log_info "packages.pr_no: $pr_no"
        echo "$pr_no" > "$resource_dir/packages.pr_no"
    else
        log_info "No PR number (daily mode); packages.pr_no omitted"
    fi

    # Daily mode: write the specified plugin list (daily_packages from
    # .ci_ohos.yaml, filtered to packages with Dart integration tests and
    # an ohos example) so the device driver runs the curated list instead
    # of scanning the checkout — the same packages.list contract as the
    # ArkTS UT round (prepare_arkts_ut.sh). PR mode omits the list: the
    # driver derives changed packages from the PR diff. Fail closed on
    # enumeration errors (e.g. malformed daily_packages config).
    if [[ -z "$pr_no" && -z "${PR_FILE_PATHS:-}" ]]; then
        local list_output
        list_output=$(python3 "$SCRIPT_DIR/list_changed_packages.py" --daily-integration-test) || {
            log_error "Integration plugin enumeration failed; failing closed"
            exit 1
        }
        local leaves=()
        while IFS= read -r pkg_root; do
            [[ -n "$pkg_root" ]] && leaves+=("$(basename "$pkg_root")")
        done <<< "$list_output"
        if [[ ${#leaves[@]} -gt 0 ]]; then
            printf '%s\n' "${leaves[@]}" > "$resource_dir/packages.list"
        else
            : > "$resource_dir/packages.list"
        fi
        log_info "packages.list (${#leaves[@]} plugin(s)): $(tr '\n' ' ' < "$resource_dir/packages.list")"
    else
        log_info "PR mode; packages.list omitted (driver uses the PR diff)"
    fi

    log_info "Moving tests to archive directory"
    mkdir -p "$ARCHIVE_DIR"
    rm -rf "$ARCHIVE_DIR/tests"
    run_cmd "mv $PROJECT_DIR/tests $ARCHIVE_DIR/" || {
        log_error "Failed to move tests to $ARCHIVE_DIR"
        exit 1
    }

    log_info "Integration test preparation completed"
}

prepare_integration_test "$@"

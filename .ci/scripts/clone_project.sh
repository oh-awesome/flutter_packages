#!/bin/bash
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common.sh"

# clone project (idempotent: an existing checkout is fetched, switched to
# the target branch and reset to the fetched remote tip - a plain checkout
# of an existing local branch does not fast-forward, which would silently
# run daily builds on stale code when the workspace is reused)
function clone_project() {
    WORK_DIR=$(pwd)
    PROJECT_DIR="$WORK_DIR/third_party"
    local project_url="$1"
    local target_branchs="$2"
    local target_branch=$(echo $target_branchs | tr ',' '\n' | shuf -n 1)
    local project_name=$(basename "$project_url" .git)

    cd "$PROJECT_DIR" || {
        log_error "Cannot enter project directory: $PROJECT_DIR"
        exit 1
    }

    if [ -d "$project_name" ]; then
        log_info "$project_name already exists; fetching and checking out $target_branch"
        cd "$project_name" || {
            log_error "Cannot enter existing checkout: $PROJECT_DIR/$project_name"
            exit 1
        }
        run_cmd "git fetch origin" || {
            log_error "git fetch failed for $project_name"
            exit 1
        }
        run_cmd "git checkout $target_branch" || {
            log_error "git checkout $target_branch failed for $project_name"
            exit 1
        }
        run_cmd "git reset --hard origin/$target_branch" || {
            log_error "git reset --hard origin/$target_branch failed for $project_name"
            exit 1
        }
    else
        run_cmd "git clone -b $target_branch $project_url" || {
            log_error "git clone failed: $project_url (branch: $target_branch)"
            exit 1
        }
        cd "$project_name" || {
            log_error "Cannot enter cloned checkout: $PROJECT_DIR/$project_name"
            exit 1
        }
    fi
    run_cmd "git branch"
}

clone_project "$@"

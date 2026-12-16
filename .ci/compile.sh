#!/bin/bash
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.
#
# USE IN CI
# compileCMD: sh ./third_party/flutter_packages/.ci/compile.sh
# testCMD:   sh ./third_party/flutter_packages/.ci/compile.sh test

# Get script directory. Uses $0 (not BASH_SOURCE): the platform invokes
# this entry via `sh compile.sh`, where BASH_SOURCE is unavailable.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
RUNNER="$SCRIPT_DIR/scripts/runner.py"

# Check if Python 3 is available
if ! command -v python3 &> /dev/null; then
    echo "[ERROR] Python 3 is required but not installed."
    exit 1
fi

# Check if PyYAML is installed
python3 -c "import yaml" 2>/dev/null || {
    echo "[ERROR] PyYAML is not installed. Run: pip install pyyaml"
    exit 1
}

# Run the Python runner.
#
# Usage: compile.sh [command|tests_branch]
#   (no argument): compilation stage - the original gate behavior: HAP
#                 builds + compile-side dashboard record. The integration
#                 resource package is assembled in preparation (unchanged),
#                 so Archive/out/tests stays the integration package.
#   test        : test stage - Dart unit tests in parallel shards with
#                 coverage + dashboard. Serves both the PR gate (changed
#                 packages) and daily builds (daily_packages), auto-detected
#                 via PR_FILE_PATHS. Replaces the former test.sh entry.
#   packages_UT : arkts_ut stage - ArkTS UT resource packaging only
#                 (source list + tests@packages_UT driver). Its own
#                 pipeline/machine; the device rebuilds ohosTest.
#   other branch: integration stage - assemble the integration test
#                 resource package from that CPF-Flutter/tests branch
#                 (e.g. `compile.sh packages`), no HAP builds. Mirrors
#                 flutter_flutter's integration_gate/daily_integration
#                 stages, which only run prepare_tests.sh <branch>.
case "${1:-}" in
    test)
        python3 "$RUNNER" "test"
        ;;
    packages_UT)
        python3 "$RUNNER" "arkts_ut"
        ;;
    "")
        python3 "$RUNNER" "compilation"
        ;;
    *)
        export TESTS_BRANCH="$1"
        python3 "$RUNNER" "integration"
        ;;
esac


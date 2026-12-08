#!/usr/bin/env python3
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.
#
# Locate ArkTS ohosTest projects for unit-test packaging.
#
# Modes:
#   --changed   PR mode: changed packages (PR_FILE_PATHS) with ohosTest
#   --all       Full mode: all packages with ohosTest
#
# Output: one TSV line per ohosTest project:
#   <package_root>\t<ohos_project_dir>\t<module_name>\t<test_hap_hint>
# An empty module_name is emitted as the placeholder '-': shell consumers
# read with IFS=$'\t', which collapses consecutive tabs (IFS whitespace)
# and would shift the remaining columns.
#
# Two project layouts exist in this repository:
#   Type A - the plugin's own ohos module (e.g.
#            packages/image_picker/image_picker_ohos/ohos with
#            src/ohosTest): module name read from src/main/module.json5.
#   Type B - an example app project (e.g. .../example/ohos with
#            entry/src/ohosTest): module name is "entry".

import os
import re
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).parent.parent.parent
sys.path.insert(0, str(Path(__file__).parent))
from list_changed_packages import (
    changed_packages_from_pr, all_packages, daily_packages, OHOS_TEST_TEMPLATES,
)


def _project_tuple(test_rel: str):
    """Derive (project_dir, module_json5_rel) from an ohosTest path.

    The ohosTest module dir = the path without its /src/ohosTest suffix:
    - package ohos module ('ohos/src/ohosTest'): the module IS the project
      root ('ohos'), module.json5 at ohos/src/main/module.json5
    - example project ('example[/app]/ohos/entry/src/ohosTest'): the
      ohosTest lives in the entry module; the project root is the dir
      without /entry, and module.json5 sits in the entry module.
    """
    module_dir = test_rel[: -len('/src/ohosTest')]
    if module_dir.endswith('/entry'):
        project_dir = module_dir[: -len('/entry')]
    else:
        project_dir = module_dir
    return project_dir, f'{module_dir}/src/main/module.json5'


def extract_module_name(module_json5: Path) -> str:
    """Best-effort extraction of the module "name" field from a
    module.json5 (tolerates JSON5 comments/formatting).
    """
    try:
        text = module_json5.read_text(encoding='utf-8', errors='replace')
    except OSError:
        return ''
    match = re.search(r'"name"\s*:\s*"([^"]+)"', text)
    return match.group(1) if match else ''


def locate_projects(packages):
    """Locate ohosTest projects for the given package roots.

    Returns one (pkg, project_dir, module_name, test_rel) tuple per
    ohosTest project found.
    """
    rows = []
    for pkg in sorted(packages):
        pkg_dir = REPO_ROOT / pkg
        for test_rel in OHOS_TEST_TEMPLATES:
            if (pkg_dir / test_rel).is_dir():
                project_dir, module_rel = _project_tuple(test_rel)
                module_name = extract_module_name(pkg_dir / module_rel)
                rows.append((pkg, project_dir, module_name, test_rel))
    return rows


def main() -> int:
    """Entry point: print ohosTest project rows for the selected mode."""
    mode = sys.argv[1] if len(sys.argv) > 1 else '--changed'

    if mode in ('--changed', '--daily'):
        if mode == '--daily':
            packages = daily_packages()
        else:
            packages = changed_packages_from_pr()
    elif mode == '--all':
        packages = all_packages()
    else:
        print(f'[ERROR] Unknown mode: {mode}', file=sys.stderr)
        return 1

    rows = locate_projects(packages)
    for pkg, project_dir, module_name, test_rel in rows:
        print(f'{pkg}\t{project_dir}\t{module_name or "-"}\t{test_rel}')
    return 0


if __name__ == '__main__':
    sys.exit(main())

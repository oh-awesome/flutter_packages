#!/usr/bin/env python3
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.
#
# Enumerate packages relevant to unit-test stages. Used by
# run_parallel_shards.sh / analyze_changed_packages.sh /
# format_check_changed_packages.sh / prepare_arkts_ut.sh.
#
# Modes:
#   --changed-test   PR mode: changed packages (PR_FILE_PATHS) that have a
#                    Dart test/ directory. Default mode.
#   --changed        PR mode: all changed packages (no test-dir filter) -
#                    for analyze/format which apply to any package.
#   --changed-ohos-test
#                    PR mode: changed packages that have an ArkTS ohosTest
#                    directory (either the package ohos module or an
#                    example project).
#   --changed-integration-test
#                    PR mode: changed packages with Dart integration tests
#                    and an ohos example project.
#   --all-test       Full mode: every package with a test/ directory.
#   --all-ohos-test  Full mode: every package with an ohosTest directory.
#   --daily-integration-test
#                    Daily mode: daily_packages with Dart integration tests
#                    and an ohos example project (the integration round's
#                    specified plugin list).
#
# Output: one package root (relative to repo root, e.g.
# "packages/url_launcher/url_launcher_ohos") per line.

import json
import os
import sys
from pathlib import Path

import yaml

REPO_ROOT = Path(__file__).parent.parent.parent

# ohosTest location templates (relative to the package root):
#  - package ohos module (e.g. image_picker_ohos/ohos)  -> real ArkTS tests
#  - example app ohos project (two upstream layouts)
OHOS_TEST_TEMPLATES = [
    'ohos/src/ohosTest',
    'example/ohos/entry/src/ohosTest',
    'example/app/ohos/entry/src/ohosTest',
]

# Integration-test location templates (relative to the package root):
# (integration_test dir, ohos example project dir) pairs. The example/app
# layout is pigeon's; the integration round runs drive-examples against
# these example projects.
INTEGRATION_TEST_TEMPLATES = [
    ('example/integration_test', 'example/ohos'),
    ('example/app/integration_test', 'example/app/ohos'),
]


def daily_packages() -> set:
    """Read the daily_packages list from .ci_ohos.yaml.

    Fail closed on a malformed config: a broken daily list must not
    silently turn required daily gates into zero-case passes.
    """
    config_file = REPO_ROOT / '.ci_ohos.yaml'
    if not config_file.exists():
        return set()
    try:
        with open(config_file, 'r', encoding='utf-8') as f:
            config = yaml.safe_load(f)
    except Exception as e:
        print(f'[ERROR] Failed to parse daily_packages from yaml: {e}', file=sys.stderr)
        sys.exit(1)
    if not isinstance(config, dict):
        print('[ERROR] .ci_ohos.yaml is not a mapping', file=sys.stderr)
        sys.exit(1)
    packages = config.get('daily_packages', [])
    if packages is None:
        return set()
    if not isinstance(packages, list):
        print('[ERROR] daily_packages in .ci_ohos.yaml is not a list', file=sys.stderr)
        sys.exit(1)
    return set(packages)


def changed_packages_from_pr() -> set:
    """Extract modified packages from PR_FILE_PATHS (JSON with a
    'flutter_packages' list of changed file paths).
    """
    raw = os.environ.get('PR_FILE_PATHS')
    if not raw:
        return set()

    try:
        pr_file_paths = json.loads(raw)
    except json.JSONDecodeError as e:
        # Fail closed: a malformed platform-injected PR_FILE_PATHS must
        # not silently turn the required unit-test gate into a zero-case
        # pass. Callers check this exit code.
        print(f'[ERROR] PR_FILE_PATHS JSON parse error: {e}', file=sys.stderr)
        sys.exit(1)
    if not isinstance(pr_file_paths, dict):
        print('[ERROR] PR_FILE_PATHS is not a JSON object', file=sys.stderr)
        sys.exit(1)

    flutter_files = pr_file_paths.get('flutter_packages', [])
    if not isinstance(flutter_files, list):
        print('[ERROR] PR_FILE_PATHS.flutter_packages is not a list', file=sys.stderr)
        sys.exit(1)
    packages = set()
    for file_path in flutter_files:
        parts = file_path.split('/')
        if len(parts) >= 2 and parts[0] == 'packages':
            # A package root is packages/<name> or packages/<name>/<sub>
            # (federated plugins nest implementation packages one level
            # deeper; presence of pubspec.yaml decides which).
            if len(parts) >= 3 and (REPO_ROOT / 'packages' / parts[1] / parts[2] / 'pubspec.yaml').is_file():
                packages.add(f'packages/{parts[1]}/{parts[2]}')
            elif (REPO_ROOT / 'packages' / parts[1] / 'pubspec.yaml').is_file():
                packages.add(f'packages/{parts[1]}')
            # else: a container dir (no pubspec.yaml) is not a package; skip.
    return packages


def has_test_dir(pkg_root: str) -> bool:
    """Return True when the package root has a Dart test/ directory."""
    return (REPO_ROOT / pkg_root / 'test').is_dir()


def has_ohos_test(pkg_root: str) -> bool:
    """Return True when the package has an ArkTS ohosTest directory."""
    for template in OHOS_TEST_TEMPLATES:
        if (REPO_ROOT / pkg_root / template).is_dir():
            return True
    return False


def has_integration_test(pkg_root: str) -> bool:
    """Return True when the package has Dart integration tests and an ohos
    example project (the integration round's eligibility rule, mirroring
    the device driver's legacy checkout scan). Plugins without integration
    tests are excluded because drive-examples reports them as failures.
    """
    for it_rel, ohos_rel in INTEGRATION_TEST_TEMPLATES:
        it_dir = REPO_ROOT / pkg_root / it_rel
        if (it_dir.is_dir() and any(it_dir.glob('*.dart'))
                and (REPO_ROOT / pkg_root / ohos_rel).is_dir()):
            return True
    return False


def is_app_facing(pkg_root: str) -> bool:
    """App-facing federated package (packages/<name>/<name>): excluded from
    integration runs — the plugin tool builds their fully specified
    identifier with backslashes on Windows while --packages input uses
    POSIX separators, so drive-examples enumerates 0 packages and
    ghost-passes. The family's _ohos implementation package carries the
    integration coverage.
    """
    parts = pkg_root.split('/')
    return len(parts) > 2 and parts[-1] == parts[1]


def all_packages() -> set:
    """All package roots: directories under packages/ containing a
    pubspec.yaml, up to two levels deep, excluding example dirs.
    """
    packages = set()
    top = REPO_ROOT / 'packages'
    for child in sorted(top.iterdir()):
        if not child.is_dir():
            continue
        if (child / 'pubspec.yaml').is_file():
            packages.add(f'packages/{child.name}')
        for sub in sorted(child.iterdir()):
            if not sub.is_dir() or sub.name == 'example':
                continue
            if (sub / 'pubspec.yaml').is_file():
                packages.add(f'packages/{child.name}/{sub.name}')
    return packages


def main() -> int:
    """Entry point: print the package list for the selected mode."""
    mode = sys.argv[1] if len(sys.argv) > 1 else '--changed-test'

    if mode in ('--changed', '--changed-test', '--changed-ohos-test',
                '--changed-integration-test',
                '--daily', '--daily-test', '--daily-ohos-test',
                '--daily-integration-test'):
        if mode.startswith('--daily'):
            packages = daily_packages()
            if not packages:
                print('[WARN] No daily_packages configured in .ci_ohos.yaml', file=sys.stderr)
        else:
            packages = changed_packages_from_pr()
            if not packages:
                print('[WARN] No changed packages found (PR_FILE_PATHS unset or empty)', file=sys.stderr)
        if mode in ('--changed-test', '--daily-test'):
            packages = {p for p in packages if has_test_dir(p)}
        elif mode in ('--changed-ohos-test', '--daily-ohos-test'):
            packages = {p for p in packages if has_ohos_test(p)}
        elif mode in ('--changed-integration-test', '--daily-integration-test'):
            packages = {p for p in packages
                        if has_integration_test(p) and not is_app_facing(p)}
    elif mode == '--all-test':
        packages = {p for p in all_packages() if has_test_dir(p)}
    elif mode == '--all-ohos-test':
        packages = {p for p in all_packages() if has_ohos_test(p)}
    else:
        print(f'[ERROR] Unknown mode: {mode}', file=sys.stderr)
        return 1

    for pkg in sorted(packages):
        print(pkg)
    return 0


if __name__ == '__main__':
    sys.exit(main())

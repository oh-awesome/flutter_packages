#!/usr/bin/env python3
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.

import os
import sys
import json
import time
import subprocess
from pathlib import Path
from typing import List, Tuple, Set, Optional
from logger import Logger

# Reuse the single fail-closed PR_FILE_PATHS / daily_packages parser
# (same precedent as locate_ohos_test_projects.py): malformed platform
# input must fail the build, not silently produce zero HAPs.
sys.path.insert(0, str(Path(__file__).parent))
from list_changed_packages import changed_packages_from_pr, daily_packages

# Possible ohos example path templates, keyed by the top-level package name.
PATH_TEMPLATES = [
    'packages/{pkg_name}/example/ohos',
    'packages/{pkg_name}/{pkg_name}_ohos/example/ohos',
    'packages/{pkg_name}/example/app/ohos',
]


def extract_packages_from_pr() -> List[Tuple[str, str]]:
    """Extract modified packages via list_changed_packages (fail-closed on
    malformed PR_FILE_PATHS / daily yaml). Falls back to the daily_packages
    list from .ci_ohos.yaml when PR_FILE_PATHS is not set (daily builds).
    """
    if not os.environ.get('PR_FILE_PATHS'):
        Logger.info('PR_FILE_PATHS not set; using daily_packages from .ci_ohos.yaml')
        package_roots = daily_packages()
    else:
        package_roots = changed_packages_from_pr()

    project_root = Path(__file__).parent.parent.parent
    return resolve_example_packages(package_roots, project_root)


def resolve_example_packages(
    package_roots: List[str],
    project_root: Path
) -> List[Tuple[str, str]]:
    """Map changed package roots to (owner_leaf, ohos_example_path) pairs.

    The HAP archive name / dashboard recordId / sizeInfo key must be the
    plugin that actually OWNS the located example, not the changed sub-package:
    find_ohos_example_path resolves the example by family name and always hits
    the family's _ohos leaf (e.g. a camera_android change builds the camera_ohos
    example). Deriving the owner from the example path keeps the archive name
    aligned with the built artifact, and dedups multiple changed sub-packages
    of one family that share a single example.
    """
    packages: Set[Tuple[str, str]] = set()
    for pkg_root in package_roots:
        parts = pkg_root.split('/')
        if len(parts) < 2 or parts[0] != 'packages':
            continue
        pkg_name = parts[1]
        ohos_path = find_ohos_example_path(project_root, pkg_name, PATH_TEMPLATES)
        if ohos_path:
            owner = example_owner_leaf(ohos_path, project_root)
            packages.add((owner, str(ohos_path)))
        else:
            Logger.warn(f'{pkg_name} has no ohos example (may be Dart-only like pigeon)')
    return sorted(packages, key=lambda x: x[0])


def example_owner_leaf(ohos_path: Path, project_root: Path) -> str:
    """The plugin leaf owning an example: the path segment just before
    'example' (packages/camera/camera_ohos/example/ohos -> camera_ohos;
    packages/pigeon/example/app/ohos -> pigeon).
    """
    parts = Path(ohos_path).relative_to(project_root).parts
    if 'example' in parts:
        idx = parts.index('example')
        if idx > 0:
            return parts[idx - 1]
    # Unexpected layout: fall back to the leaf above the trailing ohos dir.
    return parts[-2] if len(parts) >= 2 else Path(ohos_path).name


def find_ohos_example_path(
    project_root: Path,
    pkg_name: str,
    path_templates: List[str]
) -> Optional[Path]:
    """Find the ohos example path for a package"""
    for template in path_templates:
        path = project_root / template.format(pkg_name=pkg_name)
        if path.exists():
            return path
    return None


def build_hap_for_package(package_info: Tuple[str, str], script_dir: Path) -> bool:
    """Build HAP for the specified package"""
    pkg_name, ohos_path = package_info
    Logger.info(f'Building HAP for {pkg_name}...')

    build_hap_script = script_dir / 'build_hap.sh'
    work_dir = script_dir.parent.parent.parent.parent

    relative_path = compute_relative_path(work_dir, ohos_path)

    cmd = ['bash', str(build_hap_script), relative_path, pkg_name]

    try:
        result = subprocess.run(
            cmd,
            cwd=str(work_dir),
            env=os.environ.copy(),
            capture_output=False,
            text=True,
            check=False
        )

        # Flush stdout to ensure logs are captured
        sys.stdout.flush()

        if result.returncode == 0:
            Logger.info(f'✓ {pkg_name} HAP build succeeded')
            return True
        else:
            Logger.error(f'✗ {pkg_name} HAP build failed, exit code: {result.returncode}')
            return False

    except subprocess.CalledProcessError as e:
        Logger.error(f'✗ {pkg_name} HAP build exception: {e}')
        return False
    except Exception as e:
        Logger.error(f'✗ {pkg_name} unknown error: {e}')
        return False


def compute_relative_path(work_dir: Path, ohos_path: str) -> str:
    """Calculate the relative path from third_party

    Args:
        work_dir: Working directory
        ohos_path: Full path to the ohos example

    Returns:
        Relative path (without trailing /ohos)
    """
    third_party_dir = work_dir / 'third_party'
    ohos_path_obj = Path(ohos_path)

    if ohos_path_obj.is_relative_to(third_party_dir):
        relative_path = ohos_path_obj.relative_to(third_party_dir)
        return str(relative_path.parent)  # Remove trailing /ohos, get example directory

    # If path is not as expected, use relative path directly and remove trailing ohos
    return str(ohos_path_obj.parent)


def main() -> int:
    """Main function"""
    packages = extract_packages_from_pr()

    if not packages:
        Logger.warn('No modified packages found')
        return 0

    script_dir = Path(__file__).parent
    Logger.step(f'Starting HAP build for {len(packages)} package(s)')

    # Per-plugin build windows so the compile dashboard collector can report
    # each plugin's own packaging duration instead of one whole-round window
    # shared by every record. Written next to build_haps.sh's round window.
    work_dir = script_dir.parent.parent.parent.parent
    log_dir = work_dir / 'Archive' / 'out' / 'unit_tests_logs'
    windows = {}

    success_count = 0
    for pkg in packages:
        start = int(time.time())
        ok = build_hap_for_package(pkg, script_dir)
        windows[pkg[0]] = {'start': start, 'end': int(time.time())}
        if ok:
            success_count += 1

    try:
        log_dir.mkdir(parents=True, exist_ok=True)
        (log_dir / 'compile_build_windows.json').write_text(
            json.dumps(windows, ensure_ascii=False, indent=2), encoding='utf-8')
    except OSError as e:
        Logger.warn(f'failed to write per-plugin build windows: {e}')

    fail_count = len(packages) - success_count
    Logger.step(f'Build complete: succeeded {success_count}, failed {fail_count}')

    return 0 if fail_count == 0 else 1


if __name__ == '__main__':
    sys.exit(main())
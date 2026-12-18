#!/usr/bin/env python3
# Copyright (c) 2025 Huawei Device Co., Ltd. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE_HW file.

"""Packages unit-test dashboard collector: one record per plugin per day,
plus OBS daily-file archiving (--archive).

Ported from flutter_flutter ci/scripts/collect_sdk_unit_dashboard.py and
adapted for flutter_packages: per-package shards, per-plugin records with
test-type blocks (dartTestInfo) and per-plugin example-HAP sizeInfo.

Contract schema (vendored, keep in sync with CPF-Flutter/tests docs):
.ci/resources/framework-data.schema.json (1.1.0)

The 'Collect Dashboard Data' test step runs this script once after the
shard step of every ci/compile.sh test round; a round is the execution logs the
shards leave under <unit_tests_logs> (dart-test machine reports
reports/<shard>/metrics_*.json, one JSON Lines file per `dart test`
invocation):

  round aggregation -> one record per plugin (recordId
    flutter-{branch}-{plugin}-{YYYYMMDD}-001, frameworkVersion
    {branch}/{plugin}) -> validation (zero write on failure)
    -> <unit_tests_logs>/framework-data.json
       + per-round copy dashboard/framework-data_<round_id>.json
    -> --archive then merges every pending per-round copy into the OBS
       daily file cloud_test://fluttertpc/daily_data/<yyyymmdd>/
       framework-data.json via the cipd `archive` CLI: recordId-keyed
       FIELD-LEVEL merge (same recordId: the incoming dartTestInfo /
       arktsTestInfo / integrationTestInfo / sizeInfo blocks overwrite
       their own type, other types are preserved, the main testInfo is
       recomputed from all type blocks, buildInfo/reportTime take the
       latest, customFields merge by key) with read-back verification;
       archived files move to dashboard/uploaded/, invalid ones to
       dashboard/rejected/. The CLI's $HOME obsutil config is
       self-bootstrapped with a best-effort `archive init` and, when this
       run created it, removed again with `archive uninstall` after the
       uploads.

The round window is --round-start/--round-end when given (metric files
are kept only inside [start, end]), else the scheduler's
$LOG_DIR/round_start_epoch.txt marker when present, else derived from the
metric files themselves (first invocation start .. last event end), which
matches a fresh per-round log dir.

Both phases never fail the test pipeline: errors print as notes/WARN lines
and the exit code is non-zero only so the caller can surface a warning.
"""

import argparse
import copy
import json
import os
import platform
import random
import re
import shutil
import subprocess
import sys
import tempfile
import time
from collections import OrderedDict
from datetime import datetime, timedelta, timezone
from pathlib import Path

FLUTTER_ROOT = Path(__file__).resolve().parents[2]  # flutter_packages repo root
TZ = timezone(timedelta(hours=8))  # record timestamps use +08 wall clock
MB = 1048576
MODULE = 'DartUt'
LIBRARY = 'flutter_packages'  # customFields.library: source library identity
SCHEMA_VERSION = '1.1.0'
SOURCE_REPO_URL = 'https://gitcode.com/CPF-Flutter/flutter_packages'
PR_URL_TEMPLATE = 'https://gitcode.com/CPF-Flutter/flutter_packages/pull/{}'
DEFAULT_BUILD_COMMAND = 'bash third_party/flutter_packages/.ci/compile.sh test'
# Device HAPs built by the compile stage (build_haps.sh) and archived under
# $WORK_DIR/Archive/out as {plugin}-default-unsigned.hap; each plugin
# record's sizeInfo measures its own example-app HAP (optional per record).
HAP_SUFFIX = '-default-unsigned.hap'
# Per-shard lcov written by run_package_shard.sh (COVERAGE_OUT) into the
# package's coverage dir: packages/<pkg_root>/coverage/lcov_<plugin>.info.
LCOV_NAME_RE = re.compile(r'^lcov_(.+)\.info$')
# basicInfo test-type blocks (schema 1.1.0); field-level merge overwrites
# each block as a whole and recomputes the main testInfo from all of them.
TEST_TYPE_BLOCKS = ('dartTestInfo', 'arktsTestInfo', 'integrationTestInfo')

# Per-plugin records use the fixed sequence 001 (one record per plugin per
# day, recordId flutter-{branch}-{plugin}-{YYYYMMDD}-001); the merge side
# still formats '%03d' for legacy fallback ids, which yields 4+ digits past
# 999, so validation accepts any width >= 3 (RECID_SEQ_RE uses \d+).
# recordId components are restricted to [A-Za-z0-9._-] (no slashes).
RECORD_ID_RE = re.compile(r'^([A-Za-z0-9._-]+)-(\d{8})-(\d{3,})$')
METRICS_NAME_RE = re.compile(r'^metrics_(\d{13,19})\.json$')
# Accept both gitcode MR URL forms: merge_requests/<n> and pull/<n>.
PR_NO_RE = re.compile(r'(?:merge_requests|pull)/(\d+)')
REASON_MAX = 480

# dart test machine-report protocol (protocolVersion 0.1.1): every suite has
# a hidden "loading" wrapper; wrappers and hidden lifecycle cases are
# excluded from counts, EXCEPT a wrapper whose suite failed to load (reports
# hidden=false result=error) which is a real counted failure. skip-metadata
# cases count as skippedCases. Started visible cases with no completion
# (crashed runner) surface via unfinishedCases and are not counted in
# totalCases.
# metrics file names carry the invocation start time as epoch microseconds.

# Suite-level lifecycle cases the protocol reports as hidden tests; they
# never count as started/unfinished cases.
HIDDEN_LIFECYCLE_NAMES = ('(setUpAll)', '(tearDownAll)')


def _hidden_case_name(name):
    """True for loading wrappers and hidden suite lifecycle cases."""
    return name.startswith('loading ') or name in HIDDEN_LIFECYCLE_NAMES


def now_iso():
    """Return the current time as an ISO 8601 string (+08)."""
    return datetime.now(TZ).isoformat()


def epoch_to_iso(epoch_secs):
    """Convert epoch seconds to an ISO 8601 string (+08)."""
    return datetime.fromtimestamp(epoch_secs, TZ).isoformat()


def duration_text(seconds):
    """Platform durationText format (Chinese h/m/s units).

    Per the schema, trailing zero units are omitted (3600 -> '1时',
    120 -> '2分', 3660 -> '1时01分'); non-zero lower units keep their
    leading zero padding (3725 -> '1时02分05秒', 3605 -> '1时00分05秒').
    """
    h, rest = divmod(int(seconds), 3600)
    m, s = divmod(rest, 60)
    if h:
        if m == 0 and s == 0:
            return '%d时' % h
        if s == 0:
            return '%d时%02d分' % (h, m)
        return '%d时%02d分%02d秒' % (h, m, s)
    if m:
        if s == 0:
            return '%d分' % m
        return '%d分%02d秒' % (m, s)
    return '%d秒' % s


def round_id_for(epoch_secs, prefix='unit_tests'):
    """Stable per-round identity from the round start (+08 wall clock)."""
    return prefix + '_' + datetime.fromtimestamp(
        epoch_secs, TZ).strftime('%Y%m%d_%H%M%S')


def date_key_for(epoch_secs):
    """Return the YYYYMMDD key for the given epoch seconds."""
    return datetime.fromtimestamp(epoch_secs, TZ).strftime('%Y%m%d')


# ---------------------------------------------------------------------------
# Per-file parsing
# ---------------------------------------------------------------------------

class FileStats(object):
    def __init__(self, shard, start_epoch):
        self.shard = shard
        self.start_epoch = start_epoch
        self.end_epoch = start_epoch
        self.suites = 0
        self.started = 0
        self.started_all = 0
        self.passed = 0
        self.failed = 0
        self.skipped = 0
        self.finished = 0
        self.unfinished = 0
        self.done_success = None
        self.failures = []
        self.parse_errors = 0


def _handle_test_done(stats, started, doned, errors_by_test, tid, ev):
    """Count one finished visible case; classify its result."""
    doned.add(tid)
    info = started.get(tid)
    if info is None or ev.get('hidden'):
        return  # never-started or hidden wrapper/lifecycle case
    stats.finished += 1
    result = ev.get('result')
    if result == 'failure' or result == 'error':
        stats.failed += 1
        reason = (errors_by_test.get(tid) or '').strip()
        name = info['name']
        if name.startswith('loading '):
            # Failed suite load: surface the file, not the wrapper.
            name = name[len('loading '):].strip().strip('"')
            name = name.rsplit('/', 1)[-1]
        stats.failures.append({
            'name': name,
            'suite': info['suite'],
            'reason': reason,
        })
    elif result == 'success' and info['skip']:
        stats.skipped += 1
    elif result == 'success':
        stats.passed += 1
    else:
        # Unknown result value: count as failed, keep visible.
        stats.failed += 1
        stats.failures.append({
            'name': info['name'],
            'suite': info['suite'],
            'reason': 'unrecognized testDone result: %r' % result,
        })


def _handle_metric_event(stats, started, doned, errors_by_test,
                         suite_paths, ev):
    """Update per-file state from one dart-test protocol event."""
    etype = ev.get('type')
    rel_ms = ev.get('time')
    if isinstance(rel_ms, (int, float)):
        stats.end_epoch = max(
            stats.end_epoch, stats.start_epoch + rel_ms / 1000.0)
    if etype == 'suite':
        suite = ev.get('suite')
        if not isinstance(suite, dict):
            suite = {}
        suite_paths[suite.get('id')] = suite.get('path') or ''
        # The protocol emits a path-less "loading" pseudo-suite per real
        # suite; only real test files count toward testSuites.
        if suite.get('path'):
            stats.suites += 1
    elif etype == 'testStart':
        test = ev.get('test')
        if not isinstance(test, dict):
            test = {}
        metadata = test.get('metadata')
        if not isinstance(metadata, dict):
            metadata = {}
        started[test.get('id')] = {
            'name': test.get('name') or '',
            'suite': suite_paths.get(test.get('suiteID'), ''),
            'skip': bool(metadata.get('skip')),
        }
        stats.started_all += 1
        if not _hidden_case_name(test.get('name') or ''):
            stats.started += 1
    elif etype == 'error':
        # A case can emit several error events (e.g. error + stack trace
        # frames); keep them all, REASON_MAX truncates at report time.
        tid = ev.get('testID')
        msg = ev.get('error') or ''
        prev = errors_by_test.get(tid)
        errors_by_test[tid] = prev + '\n' + msg if prev else msg
    elif etype == 'testDone':
        _handle_test_done(
            stats, started, doned, errors_by_test, ev.get('testID'), ev)
    elif etype == 'done':
        stats.done_success = bool(ev.get('success'))


def parse_metric_file(path, shard):
    """Parse one dart-test machine report (JSON Lines) into case stats."""
    m = METRICS_NAME_RE.match(path.name)
    start_epoch = int(m.group(1)) / 1e6 if m else 0
    stats = FileStats(shard, start_epoch)
    started = {}
    doned = set()
    errors_by_test = {}
    suite_paths = {}
    with open(path, encoding='utf-8', errors='replace') as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                ev = json.loads(line)
            except ValueError:
                stats.parse_errors += 1
                continue
            if not isinstance(ev, dict):
                stats.parse_errors += 1
                continue
            _handle_metric_event(
                stats, started, doned, errors_by_test, suite_paths, ev)
    # Only visible cases count as unfinished: hidden loading wrappers and
    # suite lifecycle cases routinely never report testDone and would
    # inflate unfinishedCases on every crashed run.
    stats.unfinished = sum(
        1 for tid, info in started.items()
        if tid not in doned and not _hidden_case_name(info['name']))
    return stats


# ---------------------------------------------------------------------------
# Round aggregation
# ---------------------------------------------------------------------------

def scan_metric_files(log_dir, round_start_epoch, round_end_epoch=None):
    """All metrics_*.json under reports/*, optionally scoped to one round.

    A file belongs to the round when its invocation start epoch is within
    [round_start_epoch, round_end_epoch]; either bound may be None (open).
    Returns (files, notes): files = [(path, shard_label)] sorted by shard.
    """
    notes = []
    reports_dir = Path(log_dir) / 'reports'
    if not reports_dir.is_dir():
        return [], ['skip: no reports dir under %s' % log_dir]
    files = []
    for shard_dir in sorted(p for p in reports_dir.iterdir() if p.is_dir()):
        for path in sorted(shard_dir.glob('metrics_*.json')):
            files.append((path, shard_dir.name))
    if round_start_epoch is None and round_end_epoch is None:
        if files:
            notes.append(
                'info: no round window given, scanning ALL %d metric file(s) '
                'in %s (a persistent log dir would fold older rounds in)' % (
                    len(files), reports_dir))
        return files, notes
    kept = []
    for path, shard in files:
        m = METRICS_NAME_RE.match(path.name)
        file_epoch = int(m.group(1)) / 1e6 if m else 0
        if round_start_epoch is not None and file_epoch < round_start_epoch:
            continue
        if round_end_epoch is not None and file_epoch > round_end_epoch:
            continue
        kept.append((path, shard))
    dropped = len(files) - len(kept)
    if dropped:
        notes.append('info: round window dropped %d metric file(s) outside '
                     'the round bounds' % dropped)
    return kept, notes


def read_round_start_marker(log_dir, notes):
    """Round start epoch written by the shard scheduler, or None.

    $LOG_DIR/round_start_epoch.txt lets a persistent log dir scope the
    scan to the current round even when --round-start is not passed.
    """
    marker = Path(log_dir) / 'round_start_epoch.txt'
    try:
        value = float(marker.read_text(encoding='utf-8').strip())
    except (OSError, ValueError):
        return None
    notes.append('info: round start epoch %d read from %s'
                 % (int(value), marker))
    return value


def read_compile_build_window(log_dir, notes):
    """(start, end) epochs of the packaging build, or (None, None).

    build_haps.sh writes $LOG_DIR/compile_build_window.txt around the HAP
    build so the compile record reports the real build duration instead of
    a zero-width now/now default.
    """
    marker = Path(log_dir) / 'compile_build_window.txt'
    try:
        parts = marker.read_text(encoding='utf-8').split()
        start, end = int(parts[0]), int(parts[1])
    except (OSError, ValueError, IndexError):
        return None, None
    notes.append('info: compile build window %d..%d read from %s'
                 % (start, end, marker))
    return start, end


def read_compile_build_windows(log_dir, notes):
    """Per-plugin compile build windows {plugin: (start, end)}.

    build_hap_for_changed_packages.py writes compile_build_windows.json around
    each plugin's HAP build so every compile record reports its own packaging
    duration. Returns {} when absent/malformed; the collector then falls back to
    the whole-round window (read_compile_build_window).
    """
    marker = Path(log_dir) / 'compile_build_windows.json'
    try:
        data = json.loads(marker.read_text(encoding='utf-8'))
    except (OSError, ValueError):
        return {}
    windows = {}
    if isinstance(data, dict):
        for plugin, win in data.items():
            if not isinstance(win, dict):
                continue
            try:
                start, end = int(win['start']), int(win['end'])
            except (KeyError, TypeError, ValueError):
                continue
            if end >= start:
                windows[plugin] = (start, end)
    if windows:
        notes.append('info: per-plugin compile build windows read for %d '
                     'plugin(s) from %s' % (len(windows), marker))
    return windows


def collect_round(files):
    """Aggregate per-file stats into round totals + per-shard stats."""
    shards = OrderedDict()
    totals = {
        'files': 0, 'suites': 0, 'started': 0, 'passed': 0, 'failed': 0,
        'skipped': 0, 'finished': 0, 'unfinished': 0,
        'first_start': None, 'last_end': None,
        'parse_errors': 0,
    }
    for path, shard in files:
        stats = parse_metric_file(path, shard)
        totals['files'] += 1
        totals['suites'] += stats.suites
        totals['started'] += stats.started
        totals['passed'] += stats.passed
        totals['failed'] += stats.failed
        totals['skipped'] += stats.skipped
        totals['finished'] += stats.finished
        totals['unfinished'] += stats.unfinished
        totals['parse_errors'] += stats.parse_errors
        if stats.start_epoch and (totals['first_start'] is None or
                                  stats.start_epoch < totals['first_start']):
            totals['first_start'] = stats.start_epoch
        if stats.end_epoch and (totals['last_end'] is None or
                                stats.end_epoch > totals['last_end']):
            totals['last_end'] = stats.end_epoch
        agg = shards.setdefault(shard, {
            'label': shard, 'files': 0, 'suites': 0, 'passed': 0,
            'failed': 0, 'skipped': 0, 'run_failed': False, 'failures': [],
            'unfinished': 0, 'parse_errors': 0,
            'first_start': None, 'last_end': None,
        })
        agg['files'] += 1
        agg['suites'] += stats.suites
        agg['passed'] += stats.passed
        agg['failed'] += stats.failed
        agg['skipped'] += stats.skipped
        agg['failures'].extend(stats.failures)
        agg['unfinished'] += stats.unfinished
        agg['parse_errors'] += stats.parse_errors
        if stats.start_epoch and (agg['first_start'] is None or
                                  stats.start_epoch < agg['first_start']):
            agg['first_start'] = stats.start_epoch
        if stats.end_epoch and (agg['last_end'] is None or
                                stats.end_epoch > agg['last_end']):
            agg['last_end'] = stats.end_epoch
        if stats.done_success is not True:
            agg['run_failed'] = True  # failed run or no 'done' at all
    for agg in shards.values():
        agg['total'] = agg['passed'] + agg['failed'] + agg['skipped']
    return shards, totals


# ---------------------------------------------------------------------------
# Environment facts (git identity, engine artifacts, PR)
# ---------------------------------------------------------------------------

def git_identity():
    """Return the (branch, commit) of the packages repo checkout."""
    branch = commit = ''
    for args, setter in (
        (['rev-parse', '--abbrev-ref', 'HEAD'], 'branch'),
        (['rev-parse', 'HEAD'], 'commit'),
    ):
        try:
            res = subprocess.run(
                ['git', '-C', str(FLUTTER_ROOT)] + args,
                capture_output=True, text=True, timeout=30)
        except (OSError, subprocess.SubprocessError):
            break
        if res.returncode == 0 and res.stdout.strip():
            if setter == 'branch':
                branch = res.stdout.strip()
            else:
                commit = res.stdout.strip()
    if not branch or branch == 'HEAD':
        # Detached HEAD (how PR pipelines check out) carries no branch
        # name; fall back to TARGET_BRANCH, the same source runner.py
        # sets from config precisely because git is unreliable there.
        branch = os.environ.get('TARGET_BRANCH', 'unknown')
    return branch, commit


def _flutter_sdk_root_from_path():
    """The flutter_flutter SDK root located via PATH, or None.

    Only the SDK's own bin dir matches (normalized path suffix), never a
    nested bin such as .../bin/cache/dart-sdk/bin, which a substring
    match would wrongly pick up.
    """
    for p in os.environ.get('PATH', '').split(os.pathsep):
        p_norm = p.replace('\\', '/').rstrip('/')
        if p_norm.endswith('flutter_flutter/bin'):
            sdk_root = Path(p).parent
            if sdk_root.is_dir():
                return sdk_root
    return None


def measure_hap_artifacts():
    """Per-plugin HAP sizes: {plugin_name: bytes} from the archive dir.

    The compile stage (build_haps.sh) archives each example-app HAP as
    $WORK_DIR/Archive/out/{plugin}-default-unsigned.hap; the plugin name
    is the file-name prefix before HAP_SUFFIX. A plugin without an
    archived HAP is simply absent from the dict (its record then omits
    sizeInfo, which schema 1.1.0 allows). Empty dict when WORK_DIR is
    unset or the archive dir holds no HAPs.
    """
    sizes = {}
    work_dir = os.environ.get('WORK_DIR', '')
    if not work_dir:
        return sizes
    root = Path(work_dir) / 'Archive/out'
    if not root.is_dir():
        return sizes
    for path in sorted(root.glob('*' + HAP_SUFFIX)):
        plugin = path.name[:-len(HAP_SUFFIX)]
        if not plugin:
            continue
        try:
            sizes[plugin] = path.stat().st_size
        except OSError:
            pass
    return sizes


def dart_sdk_version():
    """Return the bundled dart-sdk version string, or ''.

    FLUTTER_ROOT is the packages repo root and has no bin/cache; the
    dart-sdk ships inside the flutter_flutter SDK located via PATH, the
    same source measure_hap_artifacts uses for its size fallback.
    """
    sdk_root = _flutter_sdk_root_from_path()
    if sdk_root is None:
        return ''
    version_file = sdk_root / 'bin/cache/dart-sdk/version'
    try:
        return version_file.read_text(encoding='utf-8').strip()
    except OSError:
        return ''


def extract_pr_no():
    """Extract the PR number from the PR_URL env var, or None."""
    url = os.environ.get('PR_URL', '').strip()
    if not url:
        return None
    m = PR_NO_RE.search(url)
    return m.group(1) if m else None


# ---------------------------------------------------------------------------
# Record building + validation
# ---------------------------------------------------------------------------

def _failed_case_details(failures):
    """failedCaseDetails list from one plugin's failure items."""
    details = []
    for item in failures:
        cid = '%s#%s' % (item['suite'], item['name'])
        detail = {'caseId': cid, 'caseName': item['name'],
                  'module': MODULE}
        reason = item['reason']
        if reason:
            if len(reason) > REASON_MAX:
                reason = reason[:REASON_MAX] + '...'
            detail['reason'] = reason
        details.append(detail)
    return details


def _pr_fields(pr_no):
    """prNo/prUrl customFields (only when the gate exports PR_URL)."""
    if not pr_no:
        return []
    return [
        {'key': 'prNo', 'label': 'PR号', 'valueType': 'string',
         'value': pr_no,
         'description': 'Gate run merge request number (PR_URL)'},
        {'key': 'prUrl', 'label': 'PR链接', 'valueType': 'string',
         'value': PR_URL_TEMPLATE.format(pr_no),
         'description': 'Merge request page link (gitcode.com)'},
    ]


def scan_plugin_lcov_files(repo_root, round_start=None):
    """Map plugin name -> its per-shard lcov file under packages/.

    run_package_shard.sh writes COVERAGE_OUT =
    <pkg_root>/coverage/lcov_<plugin>.info where plugin = basename of the
    package root; package roots sit one or two levels below packages/
    (packages/pigeon, packages/camera/camera_ohos). When round_start is
    given, files whose mtime predates it are stale leftovers and skipped
    (the scheduler also deletes them before each round). On a basename
    collision the newest mtime wins.
    """
    found = {}
    packages_dir = Path(repo_root) / 'packages'
    if not packages_dir.is_dir():
        return found
    for pattern in ('*/coverage/lcov_*.info', '*/*/coverage/lcov_*.info'):
        for path in packages_dir.glob(pattern):
            m = LCOV_NAME_RE.match(path.name)
            if not m:
                continue
            try:
                modified = path.stat().st_mtime
            except OSError:
                continue
            if round_start is not None and modified < round_start:
                continue
            plugin = m.group(1)
            prev = found.get(plugin)
            if prev is None or modified > prev.stat().st_mtime:
                found[plugin] = path
    return found


GENERATED_SOURCE_PATTERNS_FILE = (
    FLUTTER_ROOT / '.ci' / 'resources' / 'generated_source_patterns.txt')


def _load_generated_patterns():
    """Regex rules from the shared patterns file (also read by the awk filter
    in run_parallel_shards.sh). Missing file -> no rules, matching the awk
    behavior, so the two readers never diverge."""
    try:
        lines = GENERATED_SOURCE_PATTERNS_FILE.read_text(encoding='utf-8').splitlines()
    except OSError:
        return []
    rules = []
    for line in lines:
        rule = line.split('#', 1)[0].strip()
        if rule:
            rules.append(rule)
    return rules


_GENERATED_SOURCE_PATTERNS = _load_generated_patterns()


def _is_generated_source(sf):
    """True for code-generated Dart sources excluded from coverage.

    pigeon / json_serializable / freezed emit *.g.dart / *.freezed.dart
    boilerplate that is not hand-written and rarely unit-tested; counting it
    would drag the plugin's coverage down and misrepresent the source quality.

    Rules come from .ci/resources/generated_source_patterns.txt, the single
    source shared with the merged-lcov awk filter in run_parallel_shards.sh,
    so the dashboard percentages and the HTML report cannot drift.
    """
    low = sf.lower().replace('\\', '/')
    return any(re.search(p, low) for p in _GENERATED_SOURCE_PATTERNS)


def parse_lcov_file(path):
    """Parse one lcov tracefile into (hit, total) per coverage dimension.

    Returns {'branch': (hit, total), 'line': (hit, total),
             'function': (hit, total)}.

    Generated sources (.g.dart / .freezed.dart) are excluded so coverage
    reflects the hand-written plugin code, not untested boilerplate.

    - BRDA: unique (SF, line, block, branch) records; a branch is hit when
      ANY record reports taken > 0 ('-' = not taken), matching the merged
      coverage awk algorithm.
    - DA: unique (SF, line) records; hit when any count > 0.
    - Functions: FNF/FNH summary records when present (summed across file
      sections); otherwise FN records define the function set and FNDA
      execution counts mark hits. Dart's own lcov output carries no
      function records, so function coverage is (0, 0) -> null there.

    Unparsable lines are skipped; an unreadable file yields all zeros.
    """
    branch_seen = {}
    line_seen = {}
    fn_seen = {}
    fnf_total = fnh_total = 0
    has_fn_summary = False
    sf = ''
    skip_file = False
    try:
        fh = open(path, encoding='utf-8', errors='replace')
    except OSError:
        return {'branch': (0, 0), 'line': (0, 0), 'function': (0, 0)}
    with fh:
        for line in fh:
            line = line.strip()
            if line.startswith('SF:'):
                sf = line[3:]
                skip_file = _is_generated_source(sf)
            elif skip_file:
                continue
            elif line.startswith('BRDA:'):
                parts = line[5:].split(',')
                if len(parts) < 4:
                    continue
                try:
                    taken = parts[3] != '-' and int(parts[3]) > 0
                except ValueError:
                    continue
                key = (sf, parts[0], parts[1], parts[2])
                branch_seen[key] = branch_seen.get(key, False) or taken
            elif line.startswith('DA:'):
                parts = line[3:].split(',')
                if len(parts) < 2:
                    continue
                try:
                    hit = int(parts[1]) > 0
                except ValueError:
                    continue
                key = (sf, parts[0])
                line_seen[key] = line_seen.get(key, False) or hit
            elif line.startswith('FNF:'):
                try:
                    fnf_total += int(line[4:])
                    has_fn_summary = True
                except ValueError:
                    pass
            elif line.startswith('FNH:'):
                try:
                    fnh_total += int(line[4:])
                    has_fn_summary = True
                except ValueError:
                    pass
            elif line.startswith('FN:'):
                # FN:<line>,<name> (lcov <= 1.x) or FN:<start>,<end>,<name>
                parts = line[3:].split(',')
                if len(parts) >= 2:
                    fn_seen[(sf, parts[-1])] = False
            elif line.startswith('FNDA:'):
                parts = line[5:].split(',')
                if len(parts) >= 2:
                    try:
                        hit = int(parts[0]) > 0
                    except ValueError:
                        continue
                    key = (sf, parts[1])
                    fn_seen[key] = fn_seen.get(key, False) or hit
    if has_fn_summary:
        function = (fnh_total, fnf_total)
    else:
        function = (sum(1 for hit in fn_seen.values() if hit), len(fn_seen))
    return {
        'branch': (sum(1 for hit in branch_seen.values() if hit),
                   len(branch_seen)),
        'line': (sum(1 for hit in line_seen.values() if hit),
                 len(line_seen)),
        'function': function,
    }


def _coverage_percent(hit, total):
    """hit/total as a 0~100 percentage (2 decimals); null without data."""
    return round(hit / total * 100, 2) if total > 0 else None


# Raw hit/total per dimension, kept in the type blocks (testTypeBlock allows
# extra fields) so the daily merge can sum them across languages.
_COVERAGE_COUNT_KEYS = (
    ('branch', 'branchHit', 'branchTotal'),
    ('line', 'lineHit', 'lineTotal'),
    ('function', 'functionHit', 'functionTotal'))


def _coverage_count_fields(counts):
    """Raw hit/total per dimension from a {dim: (hit, total)} lcov map."""
    fields = {}
    for dim, hit_key, total_key in _COVERAGE_COUNT_KEYS:
        hit, total = counts.get(dim, (0, 0))
        if total > 0:
            fields[hit_key] = hit
            fields[total_key] = total
    return fields


def _coverage_count(value):
    """Raw coverage count as int; a malformed remote value counts as 0."""
    return value if isinstance(value, int) and not isinstance(value, bool) else 0


def _combined_unit_coverage_fields(basic):
    """Combined dart+arkts unit-test coverage (summed hit/total per dimension)
    as customFields; recomputed on every merge. Integration is not a unit
    test and is excluded.
    """
    blocks = [basic.get(k) for k in ('dartTestInfo', 'arktsTestInfo')]
    blocks = [b for b in blocks if isinstance(b, dict)]
    fields = []
    for dim, hit_key, total_key in _COVERAGE_COUNT_KEYS:
        hit = sum(_coverage_count(b.get(hit_key, 0)) for b in blocks)
        total = sum(_coverage_count(b.get(total_key, 0)) for b in blocks)
        if total <= 0:
            continue
        pct = round(hit / total * 100, 2)
        fields.append({
            'key': 'unitTest' + dim[0].upper() + dim[1:] + 'CoveragePercent',
            'label': 'Unit Test %s Coverage %%' % dim.capitalize(),
            'valueType': 'number', 'value': pct, 'unit': '%',
            'description': 'Combined Dart + ArkTS unit-test %s coverage '
                           '(summed hit/total across languages)' % dim})
    return fields


# Legacy libboard display keys read by Framework_Dashboard transform.js
# (flutterRoundOf -> coverage). The stock rounds view renders only these keys,
# so they must carry the COMBINED dart+arkts unit-test coverage for the panel to
# show the merged value instead of Dart alone. Key names are the legacy dashboard
# contract (renaming them needs a dashboard change); the label/description state
# the merged scope. Per-language values stay in the type blocks and the
# dart*/arkts* customFields.
_LEGACY_COVERAGE_KEYS = (
    'dartBranchCoverage', 'dartBranchCoverageDetail', 'dartCoverageStatus')


def _legacy_display_coverage_fields(basic):
    """Combined dart+arkts branch coverage under the legacy display keys.

    Recomputed on every merge; returns [] when neither language carries branch
    data (the keys are then dropped, never a fabricated 0).
    """
    blocks = [basic.get(k) for k in ('dartTestInfo', 'arktsTestInfo')]
    blocks = [b for b in blocks if isinstance(b, dict)]
    hit = sum(_coverage_count(b.get('branchHit', 0)) for b in blocks)
    total = sum(_coverage_count(b.get('branchTotal', 0)) for b in blocks)
    if total <= 0:
        return []
    return [
        {'key': 'dartBranchCoverage', 'label': 'Unit Test Branch Coverage',
         'valueType': 'number', 'value': round(hit / total * 100, 2),
         'unit': '%',
         'description': 'Combined Dart + ArkTS unit-test branch coverage '
                        '(summed hit/total); legacy display key read by libboard'},
        {'key': 'dartBranchCoverageDetail',
         'label': 'Unit Test Branch Coverage Detail',
         'valueType': 'string', 'value': '%d/%d' % (hit, total),
         'description': 'Covered/total branch outcomes summed across '
                        'Dart + ArkTS'},
        {'key': 'dartCoverageStatus', 'label': 'Unit Test Coverage Status',
         'valueType': 'string', 'value': 'complete',
         'description': 'Combined Dart + ArkTS unit-test branch coverage '
                        'present'},
    ]


def _plugin_coverage_fields(lcov_path):
    """Coverage fields of one plugin's dartTestInfo from its shard lcov.

    Percentages are always present (null when there is no data -- never a
    fabricated 0). coverageStatus is derived per plugin: 'complete' when
    branch data exists, 'missing_branch_data' when the lcov carries no
    BRDA records; omitted entirely when there is no coverage data at all
    (e.g. pure-Dart shards run without coverage by design).
    """
    counts = parse_lcov_file(lcov_path) if lcov_path else {
        'branch': (0, 0), 'line': (0, 0), 'function': (0, 0)}
    fields = {
        'branchCoveragePercent': _coverage_percent(*counts['branch']),
        'lineCoveragePercent': _coverage_percent(*counts['line']),
        'functionCoveragePercent': _coverage_percent(*counts['function']),
    }
    if any(total > 0 for _hit, total in counts.values()):
        fields['coverageStatus'] = (
            'complete' if counts['branch'][1] > 0 else 'missing_branch_data')
    fields.update(_coverage_count_fields(counts))
    return fields


def _custom_fields(plugin, shard, ctx, dart_block=None):
    """customFields list: identity, library/plugin, PR link, shard counters.

    Coverage and per-type case counts are ALSO surfaced here (not only in
    the dartTestInfo block) so the stock frameworkboard panel — which renders
    customFields but not the schema-1.1.0 type blocks — shows them without
    any dashboard code change.
    """
    custom_fields = [
        {'key': 'runnerModule', 'label': 'Test Runner', 'valueType': 'string',
         'value': MODULE,
         'description': 'SDK unit-test round collector (one record per '
                        'plugin per day)'},
        {'key': 'sourceRunId', 'label': 'Source Run', 'valueType': 'string',
         'value': ctx['round_id'],
         'description': 'Round identity derived from the round start (+08)'},
        {'key': 'buildHost', 'label': 'Build Host', 'valueType': 'string',
         'value': platform.node(),
         'description': 'Host that executed the unit-test round'},
        {'key': 'library', 'label': 'Source Library', 'valueType': 'string',
         'value': LIBRARY,
         'description': 'Source library this record family belongs to'},
        {'key': 'plugin', 'label': 'Plugin', 'valueType': 'string',
         'value': plugin,
         'description': 'Plugin (shard label) this record measures'},
    ]
    custom_fields.extend(_pr_fields(extract_pr_no()))
    if shard is not None:
        custom_fields.extend([
            {'key': 'testSuites', 'label': 'Test Suites',
             'valueType': 'number', 'value': shard['suites'],
             'description': 'dart test suites (test files) executed for '
                            'this plugin'},
            {'key': 'unfinishedCases', 'label': 'Unfinished Cases',
             'valueType': 'number', 'value': shard['unfinished'],
             'description': 'Started visible cases that never reported '
                            'completion (crash smoke tests); hidden loading/'
                            'lifecycle cases excluded; not counted in '
                            'totalCases'},
        ])
    if dart_block:
        for key, label in (
                ('branchCoveragePercent', 'Dart Branch Coverage %'),
                ('lineCoveragePercent', 'Dart Line Coverage %'),
                ('functionCoveragePercent', 'Dart Function Coverage %')):
            value = dart_block.get(key)
            if value is not None:
                custom_fields.append({
                    'key': 'dart' + key[0].upper() + key[1:],
                    'label': label, 'valueType': 'number', 'value': value,
                    'description': 'Per-plugin Dart coverage (shard lcov)'})
        # Legacy keys the libboard transform reads (dartBranchCoverage /
        # dartBranchCoverageDetail / dartCoverageStatus); kept alongside the
        # *CoveragePercent keys above so both dashboard views render coverage.
        branch_pct = dart_block.get('branchCoveragePercent')
        if branch_pct is not None:
            custom_fields.append({
                'key': 'dartBranchCoverage', 'label': 'Dart Branch Coverage',
                'valueType': 'number', 'value': branch_pct, 'unit': '%',
                'description': 'Per-plugin Dart branch coverage (shard lcov)'})
        bh = dart_block.get('branchHit', 0)
        bt = dart_block.get('branchTotal', 0)
        if bt > 0:
            custom_fields.append({
                'key': 'dartBranchCoverageDetail',
                'label': 'Dart Branch Coverage Detail',
                'valueType': 'string', 'value': '%d/%d' % (bh, bt),
                'description': 'Covered/total branch outcomes'})
        if dart_block.get('coverageStatus'):
            custom_fields.append({
                'key': 'dartCoverageStatus', 'label': 'Dart Coverage Status',
                'valueType': 'string', 'value': dart_block['coverageStatus'],
                'description': 'Per-plugin Dart coverage run status'})
        for key, label in (
                ('totalCases', 'Dart Total Cases'),
                ('passedCases', 'Dart Passed Cases'),
                ('failedCases', 'Dart Failed Cases')):
            custom_fields.append({
                'key': 'dart' + key[0].upper() + key[1:],
                'label': label, 'valueType': 'number',
                'value': dart_block.get(key, 0),
                'description': 'Per-plugin Dart unit-test case count'})
    return custom_fields


def _plugin_remark(plugin, shard, ctx):
    """remark: provenance + plugin-specific notes."""
    if ctx.get('compile_mode'):
        return ('Packages compile round %s, plugin %s: sizeInfo measured '
                'from the archived example-app HAP; Dart unit tests run in '
                'the test pipeline (testInfo is notRun).'
                % (ctx['round_id'], plugin))
    remark = (
        'Packages unit-test round %s, plugin %s: aggregated from %d '
        'dart-test machine reports by .ci/scripts/'
        'collect_packages_unit_dashboard.py (one record per plugin per '
        'day). Hidden suite-loading wrappers and hidden lifecycle cases '
        'are excluded from case counts; cases skipped by test metadata '
        'count as skippedCases.'
        % (ctx['round_id'], plugin, shard['files'] if shard else 0))
    if shard is None or shard['total'] == 0:
        remark += (' No counted dart test cases for this plugin '
                   '(testInfo is notRun).')
    if shard and shard['parse_errors']:
        remark += ' (%d unparsable JSON lines skipped)' % (
            shard['parse_errors'])
    if shard and shard['run_failed']:
        remark += (' The dart test invocation did not complete successfully '
                   '(run_failed); buildInfo.status stays success because this '
                   'form compiles no HAP — the crash is a test-run outcome.')
    return remark


def _build_info_block(branch, commit, ctx, build_status, duration):
    """buildInfo: window, duration, status, command, environment."""
    env_parts = ['%s %s' % (platform.system(), platform.release())]
    dart_ver = dart_sdk_version()
    if dart_ver:
        env_parts.append('dart-sdk %s' % dart_ver)
    return {
        'buildNumber': None,
        'branch': branch,
        **({'commitId': commit} if commit else {}),
        'startTime': epoch_to_iso(ctx['round_start']),
        'endTime': epoch_to_iso(ctx['round_end']),
        'durationSeconds': duration,
        'durationText': duration_text(duration),
        'status': build_status,
        'buildCommand': ctx.get('build_command') or
                        DEFAULT_BUILD_COMMAND,
        'buildEnv': ' · '.join(env_parts),
    }


def _case_summary(passed, failed, skipped):
    """Shared case-count identity: total, passRate, testStatus."""
    total = passed + failed + skipped
    return {
        'totalCases': total,
        'passedCases': passed,
        'failedCases': failed,
        'skippedCases': skipped,
        'passRate': round(passed / total * 100, 2) if total else None,
        'testStatus': 'failed' if failed else (
            'passed' if total else 'notRun'),
    }


def _dart_test_info_block(shard, duration, lcov_path):
    """dartTestInfo (testTypeBlock) for one plugin's shard stats + lcov."""
    block = _case_summary(shard['passed'], shard['failed'], shard['skipped'])
    block['testDurationSeconds'] = duration
    details = _failed_case_details(shard['failures'])
    if details:
        block['failedCaseDetails'] = details
    block.update(_plugin_coverage_fields(lcov_path))
    return block


def _test_info_from_blocks(blocks, duration=None):
    """Main testInfo: summary across the present test-type blocks.

    totalCases/passed/failed/skipped are the sums over the blocks,
    passRate is recomputed, testStatus follows failedCases; durations sum
    (falling back to the given duration when no block carries one) and
    failedCaseDetails concatenate. With no blocks at all the result is a
    notRun summary (compile-mode records).
    """
    blocks = [b for b in blocks if isinstance(b, dict)]
    passed = sum(_coverage_count(b.get('passedCases', 0)) for b in blocks)
    failed = sum(_coverage_count(b.get('failedCases', 0)) for b in blocks)
    skipped = sum(_coverage_count(b.get('skippedCases', 0)) for b in blocks)
    info = _case_summary(passed, failed, skipped)
    info['testProject'] = MODULE
    durations = [b['testDurationSeconds'] for b in blocks
                 if isinstance(b.get('testDurationSeconds'), int)]
    if durations:
        info['testDurationSeconds'] = sum(durations)
    elif duration is not None:
        info['testDurationSeconds'] = duration
    details = [d for b in blocks for d in b.get('failedCaseDetails') or []]
    if details:
        info['failedCaseDetails'] = details
    return info


def _size_info_block(hap_bytes, plugin):
    """sizeInfo for one plugin's archived example-app HAP."""
    breakdown = {'exampleHap': round(hap_bytes / MB, 2)}
    description = (
        'Example-app HAP of plugin %s built by the compile stage and '
        'archived as $WORK_DIR/Archive/out/%s%s; the UT round runs on the '
        'host VM, and the size metric is measured from this archive.'
        % (plugin, plugin, HAP_SUFFIX))
    return {
        'totalSizeMB': round(sum(breakdown.values()), 2),
        'unit': 'MB',
        'measureDescription': description,
        'breakdown': breakdown,
    }


def _id_component(text):
    """Sanitize one recordId component to [A-Za-z0-9._-] (no slashes)."""
    return re.sub(r'[^A-Za-z0-9._-]', '-', text)


def _plugin_duration(shard, round_duration):
    """Per-plugin test duration from its metric files, else round window."""
    if shard and shard.get('first_start') and shard.get('last_end'):
        return max(0, int(shard['last_end'] - shard['first_start']))
    return round_duration


def build_plugin_records(shards, ctx, branch, commit,
                         hap_sizes, lcov_map, plugins, build_windows=None):
    """One record per plugin: (records, notes).

    Test mode: plugins are the shard labels; each record carries the
    plugin's dartTestInfo (case counts + per-shard lcov coverage) and its
    own example-HAP sizeInfo when archived. A shard with zero counted
    cases still emits a record (testStatus=notRun), keeping the old
    no-metrics semantics per plugin.

    Compile mode: plugins come from the archived HAP names; records carry
    only sizeInfo (testInfo=notRun, no dartTestInfo).

    recordId = flutter-{branch}-{plugin}-{YYYYMMDD}-001 (components
    sanitized to [A-Za-z0-9._-]); frameworkVersion = {branch}/{plugin}.
    The main testInfo summarizes the type blocks this collector produces
    (dartTestInfo only); the daily merge recomputes it across all types.
    """
    notes = []
    records = []
    round_duration = int(ctx['round_end'] - ctx['round_start'])
    date_key = date_key_for(ctx['round_start'])
    for plugin in plugins:
        shard = shards.get(plugin)
        duration = _plugin_duration(shard, round_duration)
        # Compile form: prefer this plugin's own packaging window over the
        # whole-round window so each record shows its real build duration.
        bi_ctx, bi_duration = ctx, round_duration
        if build_windows and plugin in build_windows:
            win_start, win_end = build_windows[plugin]
            bi_ctx = dict(ctx, round_start=win_start, round_end=win_end)
            bi_duration = max(0, win_end - win_start)
        dart_block = None
        if shard is not None:
            dart_block = _dart_test_info_block(
                shard, duration, lcov_map.get(plugin))
        blocks = [dart_block] if dart_block is not None else []
        # buildInfo.status reflects package (HAP) compilation, never test
        # outcomes. The sdk-unit form runs Dart tests on the host VM and
        # compiles no HAP, so its build status is success; test crashes and
        # case failures live in testStatus / dartTestInfo. HAP compilation
        # success is carried by the compile form: a plugin whose HAP build
        # fails has no archived HAP and therefore no compile record.
        build_status = 'success'
        hap_bytes = hap_sizes.get(plugin)
        basic_info = {
            'frameworkType': 'flutter',
            'frameworkVersion': '%s/%s' % (branch, plugin),
            'targetPlatform': '%s (host)' % platform.system(),
            'buildMode': 'debug',
            'buildInfo': _build_info_block(
                branch, commit, bi_ctx, build_status, bi_duration),
            'testInfo': _test_info_from_blocks(blocks, round_duration),
        }
        if dart_block is not None:
            basic_info['dartTestInfo'] = dart_block
        if hap_bytes:
            basic_info['sizeInfo'] = _size_info_block(hap_bytes, plugin)
        else:
            notes.append('info: plugin %s has no archived %s%s, sizeInfo '
                         'omitted' % (plugin, plugin, HAP_SUFFIX))
        records.append({
            'recordId': 'flutter-%s-%s-%s-001' % (
                _id_component(branch), _id_component(plugin), date_key),
            'reportTime': now_iso(),
            'basicInfo': basic_info,
            'extensionInfo': {
                'links': {'sourceRepoUrl': SOURCE_REPO_URL},
                'tags': ['HarmonyOS', 'sdk-unit'],
                'customFields': _custom_fields(plugin, shard, ctx, dart_block),
                'remark': _plugin_remark(plugin, shard, ctx),
            },
        })
    return records, notes


def _schema_errors(record, schema):
    """Optional schema validation through the document's records[] slot."""
    if not schema:
        return []
    try:
        import jsonschema
    except ImportError:
        return ['warn: jsonschema not installed, schema check '
                'skipped (business rules only)']
    # Validate through the document's records[] slot so internal
    # $refs resolve against the root schema.
    try:
        jsonschema.validate({
            'schemaVersion': SCHEMA_VERSION,
            'generatedAt': record.get('reportTime') or now_iso(),
            'records': [record],
        }, schema, format_checker=jsonschema.FormatChecker())
    except jsonschema.ValidationError as exc:
        return ['schema: %s (path: %s)' % (
            exc.message, list(exc.absolute_path))]
    return []


def _parse_iso_tz(value):
    """Parse an ISO 8601 string into an aware datetime, or None.

    Any timezone offset is accepted (including a trailing Z); a naive,
    empty or unparsable value returns None so callers can enforce the
    schema's timezone requirement without mandating a specific +08 suffix.
    """
    if not isinstance(value, str) or not value:
        return None
    text = value[:-1] + '+00:00' if value.endswith('Z') else value
    try:
        dt = datetime.fromisoformat(text)
    except ValueError:
        return None
    if dt.tzinfo is None or dt.tzinfo.utcoffset(dt) is None:
        return None
    return dt


def _time_errors(record):
    """R1/R5: timezone-aware build window, duration math, status enum.

    Remote daily-file buildInfo may use any ISO 8601 offset (the schema
    only requires a timezone, e.g. Z) and may omit the optional
    durationText, so those are validated only when present. This
    collector's own output always carries +08 times and a durationText,
    so the relaxation does not weaken self-validation.
    """
    rid = record.get('recordId', '')
    errors = []
    bi = record['basicInfo']['buildInfo']
    status = bi.get('status')
    if status == 'running':
        if bi.get('endTime') is not None or bi.get('durationSeconds') is not None:
            errors.append('R5: %s running must have null endTime/duration' % rid)
        return errors
    if status not in ('success', 'failed', 'canceled', 'timeout'):
        errors.append('R5: %s unexpected buildInfo.status' % rid)
    st = _parse_iso_tz(bi.get('startTime'))
    et = _parse_iso_tz(bi.get('endTime'))
    if st is None or et is None:
        errors.append('R1: %s build times must be timezone-aware ISO '
                      'strings' % rid)
    elif isinstance(bi.get('durationSeconds'), int) and \
            int((et - st).total_seconds()) != bi['durationSeconds']:
        errors.append('R1: %s durationSeconds != endTime-startTime' % rid)
    ds = bi.get('durationSeconds')
    dt = bi.get('durationText')
    if dt is not None and isinstance(ds, int) and dt != duration_text(ds):
        errors.append('R1: %s durationText inconsistent' % rid)
    return errors


def _test_info_errors(record):
    """R2/R3/R4/R7: case-count identities and status consistency.

    passRate and failedCaseDetails are optional per the schema, so they
    are validated only when present. The main testInfo's failedCaseDetails
    is the concatenation of the type blocks' details, and a remote block
    may legitimately omit its own details, so the main count may be a
    subset of failedCases (it must never exceed it).
    """
    rid = record.get('recordId', '')
    errors = []
    ti = record['basicInfo']['testInfo']
    if ti['totalCases'] != ti['passedCases'] + ti['failedCases'] + \
            ti.get('skippedCases', 0):
        errors.append('R2: %s totalCases != passed+failed+skipped' % rid)
    if ti['totalCases'] == 0:
        if ti.get('passRate') is not None:
            errors.append('R3: %s passRate must be null when totalCases=0'
                          % rid)
        if ti['testStatus'] != 'notRun':
            errors.append('R4: %s testStatus must be notRun when '
                          'totalCases=0' % rid)
    else:
        if ti.get('passRate') is not None:
            expected_rate = round(ti['passedCases'] / ti['totalCases'] * 100, 2)
            if ti['passRate'] != expected_rate:
                errors.append('R3: %s passRate calculation mismatch' % rid)
        expected_status = 'failed' if ti['failedCases'] else 'passed'
        if ti['testStatus'] != expected_status:
            errors.append('R4: %s testStatus should be %s' % (
                rid, expected_status))
    if 'failedCaseDetails' in ti:
        details = ti['failedCaseDetails'] or []
        if not isinstance(details, list) or len(details) > ti['failedCases']:
            errors.append('R7: %s failedCaseDetails count exceeds failedCases'
                          % rid)
    return errors


def _size_and_field_errors(record):
    """R6/R7: size math and customFields key uniqueness."""
    rid = record.get('recordId', '')
    errors = []
    si = record['basicInfo'].get('sizeInfo')
    if si is not None:
        # sizeInfo is optional per record (schema 1.1.0): a plugin without
        # an archived example HAP simply omits it.
        if si['totalSizeMB'] <= 0:
            errors.append('R6: %s totalSizeMB must be > 0' % rid)
        if abs(sum(si.get('breakdown', {}).values()) -
               si['totalSizeMB']) > 0.01:
            errors.append('R6: %s breakdown sum != totalSizeMB' % rid)
    keys = [cf['key'] for cf in
            record['extensionInfo'].get('customFields') or []]
    if len(keys) != len(set(keys)):
        errors.append('R7: %s customFields key duplicated' % rid)
    return errors


def _test_type_errors(record):
    """R2/R3/R4/R7 per test-type block + R8 main-vs-blocks consistency."""
    rid = record.get('recordId', '')
    errors = []
    basic = record['basicInfo']
    blocks = []
    for key in TEST_TYPE_BLOCKS:
        block = basic.get(key)
        if block is None:
            continue
        # Type blocks may come from remote daily-file records: a broken
        # shape must fail validation, never raise and abort the merge.
        if not isinstance(block, dict):
            errors.append('R7: %s %s is not an object' % (rid, key))
            continue
        total = block.get('totalCases')
        passed = block.get('passedCases')
        failed = block.get('failedCases')
        if not all(isinstance(v, int) and not isinstance(v, bool)
                   for v in (total, passed, failed)):
            errors.append('R2: %s %s missing/invalid case counts'
                          % (rid, key))
            continue
        skipped = block.get('skippedCases', 0)
        if not isinstance(skipped, int) or isinstance(skipped, bool):
            errors.append('R2: %s %s invalid skippedCases' % (rid, key))
            continue
        blocks.append(block)
        if total != passed + failed + skipped:
            errors.append('R2: %s %s totalCases != passed+failed+skipped'
                          % (rid, key))
        if total == 0:
            if block.get('passRate') is not None:
                errors.append('R3: %s %s passRate must be null when '
                              'totalCases=0' % (rid, key))
            if block.get('testStatus') != 'notRun':
                errors.append('R4: %s %s testStatus must be notRun when '
                              'totalCases=0' % (rid, key))
        else:
            if block.get('passRate') is not None and \
                    block['passRate'] != round(passed / total * 100, 2):
                errors.append('R3: %s %s passRate calculation mismatch'
                              % (rid, key))
            expected = 'failed' if failed else 'passed'
            if block.get('testStatus') != expected:
                errors.append('R4: %s %s testStatus should be %s'
                              % (rid, key, expected))
        # failedCaseDetails is optional per the schema: a remote block may
        # omit it, so the count identity is enforced only when present.
        if 'failedCaseDetails' in block:
            details = block['failedCaseDetails'] or []
            if not isinstance(details, list) or len(details) != failed:
                errors.append('R7: %s %s failedCaseDetails count != '
                              'failedCases' % (rid, key))
        for field in ('branchCoveragePercent', 'lineCoveragePercent',
                      'functionCoveragePercent'):
            value = block.get(field)
            if value is not None and (
                    not isinstance(value, (int, float))
                    or isinstance(value, bool)
                    or not (0 <= value <= 100)):
                errors.append('R6: %s %s %s out of 0~100 range'
                              % (rid, key, field))
    if blocks:
        # R8: the main testInfo must summarize all present type blocks
        # (the daily merge recomputes it; collectors emit their own part).
        ti = basic['testInfo']
        for field in ('totalCases', 'passedCases', 'failedCases'):
            if ti[field] != sum(b[field] for b in blocks):
                errors.append('R8: %s testInfo.%s != sum of test-type blocks'
                              % (rid, field))
        if ti.get('skippedCases', 0) != sum(
                b.get('skippedCases', 0) for b in blocks):
            errors.append('R8: %s testInfo.skippedCases != sum of '
                          'test-type blocks' % rid)
    return errors


def validate_record(record, schema):
    """Business-rule self-check + optional schema validation. [] = clean."""
    errors = _schema_errors(record, schema)
    rid = record.get('recordId', '')
    if not RECORD_ID_RE.match(rid):
        errors.append('R7: recordId malformed: %r' % rid)
    errors.extend(_time_errors(record))
    errors.extend(_test_info_errors(record))
    errors.extend(_test_type_errors(record))
    errors.extend(_size_and_field_errors(record))
    return errors


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------

def write_json_atomic(path, payload):
    """Write JSON atomically (unique tmp + os.replace)."""
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name('%s.%d.tmp' % (path.name, os.getpid()))
    tmp.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + '\n',
                   encoding='utf-8')
    os.replace(str(tmp), str(path))


def resolve_log_dir(args_log_dir):
    """Resolve the unit_tests_logs dir from --log-dir or WORK_DIR."""
    if args_log_dir:
        return Path(args_log_dir)
    work_dir = os.environ.get('WORK_DIR', '')
    if work_dir:
        return Path(work_dir) / 'Archive/out/unit_tests_logs'
    return FLUTTER_ROOT.parents[1] / 'Archive/out/unit_tests_logs'


def print_notes(notes):
    """Print the collected notes, one per line."""
    for note in notes:
        print(note)


def build_parser():
    """Build the argparse parser for the collector."""
    parser = argparse.ArgumentParser(
        description='Collect one framework-data record per plugin per day '
                    'from an SDK unit-test round (see module docstring for '
                    'the data flow).')
    parser.add_argument('--log-dir', default=None,
                        help='unit_tests_logs dir (default: '
                             '$WORK_DIR/Archive/out/unit_tests_logs)')
    parser.add_argument('--round-start', type=float, default=None,
                        help='round start epoch seconds (default: '
                             '$LOG_DIR/round_start_epoch.txt when present, '
                             'else derived from the metric files)')
    parser.add_argument('--round-end', type=float, default=None,
                        help='round end epoch seconds (default: now with '
                             '--round-start, else the last metric event)')
    parser.add_argument('--schema', default=None,
                        help='framework-data schema (default: '
                             'ci/resources/framework-data.schema.json)')
    parser.add_argument('--archive', action='store_true',
                        help='after collecting the round, also merge every '
                             'pending per-round dashboard file into the '
                             'OBS daily file (archived ones move to '
                             'dashboard/uploaded/)')
    parser.add_argument('--compile', action='store_true',
                        help='compile-pipeline mode: emit one sizeInfo-only '
                             'record per archived plugin HAP '
                             '(testInfo=notRun), without test metrics')
    parser.add_argument('--dry-run', action='store_true',
                        help='validate only, write/upload nothing')
    return parser


def derive_round_window(log_dir, files, args, notes):
    """Derive the round window from the metric files themselves.

    Returns (round_start, round_end, files) or None when no window can be
    derived; prints the skip reason itself in that case.
    """
    if not files:
        print_notes(notes)
        print('skip: no metrics files under %s, cannot define a round'
              % log_dir)
        return None
    _, probe = collect_round(files)
    round_start = round_end = None
    if probe['first_start'] is not None:
        round_start = int(probe['first_start'])
        if args.round_end is not None:
            round_end = int(args.round_end)
        elif probe['last_end'] is not None:
            round_end = int(probe['last_end'])
    if round_start is None:
        print_notes(notes)
        print('skip: cannot determine round window')
        return None
    # The derived window covers exactly the scanned files; re-scan scoped
    # to keep one code path and drop nothing. The upper bound uses the
    # untruncated last event end (not int(round_end)) so a zero-duration
    # file whose fractional start equals last_end is not dropped by the
    # int truncation; no file can start after last_end by definition.
    scan_end = args.round_end if args.round_end is not None \
        else probe['last_end']
    files, more_notes = scan_metric_files(log_dir, round_start, scan_end)
    notes.extend(more_notes)
    return round_start, round_end, files


def load_schema(args, notes):
    """Contract schema from --schema or the vendored default; None=warn."""
    schema_path = Path(args.schema) if args.schema else \
        FLUTTER_ROOT / '.ci' / 'resources' / 'framework-data.schema.json'
    if not schema_path.is_file():
        notes.append('warn: schema not found: %s' % schema_path)
        return None
    try:
        return json.loads(schema_path.read_text(encoding='utf-8'))
    except (OSError, ValueError) as exc:
        notes.append('warn: schema unreadable (%s): %s'
                     % (schema_path, exc))
        return None


def emit_dataset(log_dir, ctx, records, args, notes):
    """Print the per-plugin summaries and write the dataset files."""
    dataset = {
        'schemaVersion': SCHEMA_VERSION,
        'generatedAt': now_iso(),
        'dataSource': (
            'flutter_packages unit-test round (.ci/scripts/'
            'collect_packages_unit_dashboard.py): one record per plugin per '
            'day, assembled from dart test machine reports, per-shard lcov '
            'and archived example HAPs'),
        'records': records,
    }
    print_notes(notes)
    print('records: %d plugin(s)' % len(records))
    for record in records:
        ti = record['basicInfo']['testInfo']
        size_mb = (record['basicInfo'].get('sizeInfo') or {}).get(
            'totalSizeMB')
        print('record: %s cases=%d passed=%d failed=%d skipped=%d '
              'status=%s sizeMB=%s' % (
                  record['recordId'], ti['totalCases'], ti['passedCases'],
                  ti['failedCases'], ti.get('skippedCases', 0),
                  ti['testStatus'],
                  '-' if size_mb is None else size_mb))
    if args.dry_run:
        print('dry-run: dataset validated, nothing written')
        return 0
    out_main = log_dir / 'framework-data.json'
    out_round = log_dir / 'dashboard' / (
        'framework-data_%s.json' % ctx['round_id'])
    # The per-round copy is the only archiving credential: write it first
    # so a failure on the convenience main file can never leave this round
    # permanently unarchived.
    try:
        write_json_atomic(out_round, dataset)
    except OSError as exc:
        print('warn: per-round dataset write failed: %s' % exc)
        return 1
    print('written: %s' % out_round)
    try:
        write_json_atomic(out_main, dataset)
    except OSError as exc:
        print('warn: main dataset write failed (per-round copy kept for '
              'archiving): %s' % exc)
        return 1
    print('written: %s' % out_main)
    return 0


def _validate_and_emit(log_dir, ctx, records, args, notes):
    """Schema + business-rule validation of every record, then print/write.

    Any invalid record fails the whole batch (zero write), keeping the
    dataset all-or-nothing. Exit code.
    """
    schema = load_schema(args, notes)
    errors = []
    for record in records:
        findings = validate_record(record, schema)
        errors.extend(e for e in findings if not e.startswith('warn'))
        notes.extend(e for e in findings if e.startswith('warn'))
    if errors:
        notes.extend(errors)
        notes.append('VALIDATION FAILED - zero write')
        print_notes(notes)
        return 1
    return emit_dataset(log_dir, ctx, records, args, notes)


def run_compile_collect(log_dir, args, notes):
    """Compile-pipeline flow: one sizeInfo-only record per archived HAP.

    The compile node builds HAPs but runs no Dart tests, so the round
    window defaults to now and each plugin record carries only its own
    example-HAP sizeInfo (testInfo=notRun, no dartTestInfo); plugins are
    the archived HAP name prefixes. buildInfo.status is success because
    this step only runs after the required HAP build step passed.
    """
    now = int(time.time())
    win_start, win_end = read_compile_build_window(log_dir, notes)
    round_start = int(args.round_start) if args.round_start is not None \
        else (win_start if win_start is not None else now)
    round_end = int(args.round_end) if args.round_end is not None \
        else (win_end if win_end is not None else now)
    if round_end < round_start:
        round_end = round_start
    hap_sizes = measure_hap_artifacts()
    if not hap_sizes:
        notes.append('skip: no archived HAPs under Archive/out, no '
                     'per-plugin compile records to build')
        print_notes(notes)
        return 1
    shards = OrderedDict()
    ctx = {
        'log_dir': log_dir,
        'round_start': round_start,
        'round_end': round_end,
        'round_id': round_id_for(round_start, 'compile'),
        'no_metrics': True,
        'compile_mode': True,
        'build_command': 'bash third_party/flutter_packages/.ci/compile.sh',
    }
    branch, commit = git_identity()
    build_windows = read_compile_build_windows(log_dir, notes)
    records, build_notes = build_plugin_records(
        shards, ctx, branch, commit, hap_sizes, {}, sorted(hap_sizes),
        build_windows=build_windows)
    notes.extend(build_notes)
    return _validate_and_emit(log_dir, ctx, records, args, notes)


def run_collect(log_dir, args, notes):
    """Collect-mode flow: one dashboard record per plugin of the round."""
    if args.compile:
        return run_compile_collect(log_dir, args, notes)
    round_start_arg = args.round_start
    if round_start_arg is None:
        # The shard scheduler drops round_start_epoch.txt into the log
        # dir; it scopes persistent log dirs without an explicit flag.
        round_start_arg = read_round_start_marker(log_dir, notes)
    window_given = round_start_arg is not None
    files, scan_notes = scan_metric_files(
        log_dir, round_start_arg, args.round_end)
    notes.extend(scan_notes)
    round_end = None
    if window_given:
        round_start = int(round_start_arg)
    else:
        # No explicit window: derive it from the metric files themselves
        # (first file start .. last file end); a fresh log dir contains
        # exactly one round.
        derived = derive_round_window(log_dir, files, args, notes)
        if derived is None:
            return 0
        round_start, round_end, files = derived
    if round_end is None:
        round_end = int(args.round_end if args.round_end is not None
                        else time.time())
    if round_end < round_start:
        round_end = round_start

    shards, _totals = collect_round(files)
    no_metrics = not files
    if no_metrics and not window_given:
        # An empty scan cannot even define a round (handled above);
        # keep this guard for safety.
        print_notes(notes)
        print('skip: no metric files for the derived round window')
        return 0
    if no_metrics:
        notes.append('warn: no dart test machine reports in the round '
                     'window (every invocation failed before reporting?)')
    ctx = {
        'log_dir': log_dir,
        'round_start': round_start,
        'round_end': round_end,
        'round_id': round_id_for(round_start),
        'no_metrics': no_metrics,
    }

    plugins = list(shards.keys())
    if not plugins:
        # No shard reported any metrics: there is no plugin to emit a
        # record for (the notRun semantics apply per plugin, and a shard
        # with zero counted cases still emits its own notRun record).
        print_notes(notes)
        print('skip: no plugin shards with metric files, no per-plugin '
              'records to build')
        return 0
    branch, commit = git_identity()
    hap_sizes = measure_hap_artifacts()
    lcov_map = scan_plugin_lcov_files(FLUTTER_ROOT, round_start)
    records, build_notes = build_plugin_records(
        shards, ctx, branch, commit, hap_sizes, lcov_map, plugins)
    notes.extend(build_notes)
    return _validate_and_emit(log_dir, ctx, records, args, notes)


def main(argv=None):
    """Entry point: collect (and archive with --archive) one round."""
    args = build_parser().parse_args(argv)
    if args.archive and (os.environ.get('PR_FILE_PATHS', '').strip() or
                         os.environ.get('PR_URL', '').strip()):
        # PR gate runs never upload (the wrapper also strips --archive);
        # guard here so a direct invocation cannot bypass the policy.
        print('note: PR gate run detected (PR_FILE_PATHS/PR_URL set), '
              '--archive disabled (the dashboard tracks daily trends)')
        args.archive = False
    notes = []
    log_dir = resolve_log_dir(args.log_dir)
    if args.compile:
        # The compile node has no test logs; the dir only hosts the
        # emitted dataset files.
        log_dir.mkdir(parents=True, exist_ok=True)
    if not log_dir.is_dir():
        print('skip: unit-test log dir not found: %s' % log_dir)
        return 0
    rc = run_collect(log_dir, args, notes)
    if args.archive:
        # Collect first, then archive: this round's per-round file (plus
        # any older pending one) merges into the OBS daily file; a
        # collect failure never stops the catch-up archiving.
        mark = len(notes)
        rc |= run_archive(log_dir, args, notes)
        print_notes(notes[mark:])
    return rc


# ---------------------------------------------------------------------------
# --archive: pending per-round copies -> OBS daily file (cipd archive CLI)
# ---------------------------------------------------------------------------

# cloud_test://<path> maps to obs://flutter-ohos-test/<path>. Packages
# records use the fluttertpc/ prefix (separate daily files from the
# framework's flutter/ prefix, so the two record families never mix).
# Measured CLI contract (stub-obsutil matrix, 2026-11-24): success -> rc=0
# with passthrough output; EVERY failure (auth / network / missing object /
# bad config) -> rc=1 with empty output. `archive init` is the only way a
# fresh CI pod can obtain the $HOME/.obsutilconfig the CLI relies on.
ARCHIVE_DAILY_KEY = 'cloud_test://fluttertpc/daily_data/%s/framework-data.json'
# Own fixed key for the write-read probe; overwritten each run, never read
# by dashboard consumers.
ARCHIVE_PROBE_KEY = 'cloud_test://fluttertpc/.write_probe.json'
ARCHIVE_ROUND_RE = re.compile(
    r'^framework-data_(?:unit_tests|compile)_(\d{8})_\d{6}\.json$')
RECID_SEQ_RE = re.compile(r'-(\d{8})-(\d+)$')  # recordId tail: -<date>-<seq>
UPLOADED_SUBDIR = 'uploaded'
REJECTED_SUBDIR = 'rejected'
ARCHIVE_CALL_TIMEOUT = 30    # per CLI call; one retry attempt makes at
                             # most 3 calls (download, upload, verify)
ARCHIVE_UPLOAD_RETRIES = 3   # read-merge-upload-verify attempts per date


def archive_cli():
    """cipd archive CLI from PATH, falling back to the direct repo path."""
    exe = shutil.which('archive')
    if exe:
        return exe
    # PATH expansion may not pick up third_party/cipd/bin on this node.
    work_dir = os.environ.get('WORK_DIR', '')
    if work_dir:
        cand = Path(work_dir) / 'third_party/cipd/bin/archive'
        if cand.is_file():
            return str(cand)
    return None


def archive_init_cli(exe, notes):
    """Best-effort `archive init` (idempotent): writes the $HOME
    .obsutilconfig that the CLI's obsutil invocations rely on -- a fresh
    CI pod has none. Failure is WARN-only: a pre-configured host keeps
    working, a broken one becomes diagnosable instead of silent.
    """
    rc, out = run_archive_cli(exe, ['init'])
    if rc == 0:
        notes.append('archive: init ok')
        return True
    notes.append('WARN: archive init failed, obsutil config may be missing '
                 'on this host [rc=%s out=%r]'
                 % (rc, (out or '').strip()[-200:]))
    return False


def obsutil_config_path():
    """The $HOME/.obsutilconfig that `archive init` writes and
    `archive uninstall` removes.
    """
    return Path.home() / '.obsutilconfig'


def archive_uninstall_cli(exe, notes):
    """Best-effort `archive uninstall` once uploading is done: drops the
    $HOME/.obsutilconfig bootstrapped by `archive init` so the CLI's
    credentials never linger on the host. Only called when this run
    bootstrapped the file itself; failure is WARN-only.
    """
    rc, out = run_archive_cli(exe, ['uninstall'])
    if rc == 0:
        notes.append('archive: uninstall ok')
        return True
    notes.append('WARN: archive uninstall failed [rc=%s out=%r]'
                 % (rc, (out or '').strip()[-200:]))
    return False


def run_archive_cli(exe, args):
    """Run the archive CLI; returns (rc, combined output) or (None, reason)."""
    try:
        res = subprocess.run(
            [exe] + list(args), capture_output=True, text=True,
            encoding='utf-8', errors='replace', timeout=ARCHIVE_CALL_TIMEOUT)
    except subprocess.TimeoutExpired:
        return None, 'archive timeout after %ds' % ARCHIVE_CALL_TIMEOUT
    except OSError as exc:
        return None, 'archive exec failed: %s' % exc
    return res.returncode, (res.stdout or '') + (res.stderr or '')


def archive_missing(rc, out):
    """True when the CLI reported 'object does not exist' (rc 6 / 404 text).

    The current archive CLI normalizes every obsutil failure to rc=1 with
    empty output, so this never fires and a fresh day's missing object is
    deliberately classified as 'error' instead: wrongly guessing 'missing'
    would overwrite the existing daily file and destroy other writers'
    records. Patterns stay for forward compatibility -- the moment the
    CLI passes rc/text through, fresh-day detection works on its own.
    """
    if rc == 0:
        return False
    if 'NoSuchBucket' in out:
        return False
    return rc == 6 or 'NoSuchKey' in out or 'Status [404]' in out \
        or 'does not exist' in out


def archive_download(exe, remote, local):
    """Download an OBS object to a local file."""
    return run_archive_cli(exe, ['cp', remote, str(local)])


def archive_upload(exe, local, remote):
    """Upload a local file to an OBS object."""
    return run_archive_cli(exe, ['cp', str(local), remote])


def probe_write_read(exe, temp_dir, notes):
    """Round-trip a tiny object on our own key to test write+read auth.

    The archive CLI normalizes every failure to rc=1 with empty output,
    so a failed daily download cannot be classified as 'missing object'
    on its own. A successful probe round-trip proves credentials and
    network work, leaving 'the daily object does not exist yet' (fresh
    day) as the only plausible cause of the download failure.
    """
    probe_local = temp_dir / 'write_probe.json'
    probe_local.write_text('{"probe": %d}\n' % int(time.time()),
                           encoding='utf-8')
    rc, out = archive_upload(exe, probe_local, ARCHIVE_PROBE_KEY)
    if rc != 0:
        notes.append('WARN: write probe upload failed [rc=%s out=%r]'
                     % (rc, (out or '').strip()[-160:]))
        return False
    back = temp_dir / 'write_probe_back.json'
    rc, out = archive_download(exe, ARCHIVE_PROBE_KEY, back)
    if rc != 0 or not back.is_file():
        notes.append('WARN: write probe download failed [rc=%s out=%r]'
                     % (rc, (out or '').strip()[-160:]))
        return False
    return True


def _next_day_seq(existing_records, notes=None):
    """Next day-global sequence number for fallback recordIds.

    Per-plugin records carry the fixed sequence 001; the counter only
    serves incoming records without a usable recordId. Malformed
    pre-existing records (non-string recordId, broken shapes) are skipped
    with a WARN instead of aborting the whole daily merge.
    """
    seqs = []
    for idx, rec in enumerate(existing_records):
        if not isinstance(rec, dict):
            continue
        try:
            m = RECID_SEQ_RE.search(rec.get('recordId') or '')
            if m:
                seqs.append(int(m.group(2)))
        except (TypeError, ValueError, AttributeError) as exc:
            if notes is not None:
                notes.append('WARN: skipping malformed daily record at '
                             'index %d (%s)' % (idx, exc))
    return max(seqs) + 1 if seqs else 1


def _record_id_index(existing_records):
    """recordId -> index map of the well-formed existing records."""
    index = {}
    for idx, rec in enumerate(existing_records):
        if isinstance(rec, dict) and isinstance(rec.get('recordId'), str):
            index.setdefault(rec['recordId'], idx)
    return index


def _iso_newer(candidate, current):
    """True when the candidate ISO timestamp should win over current.

    Ties go to the candidate (a re-merge of the same round stays
    idempotent); an unparsable current never blocks a parsable candidate.
    """
    if not candidate:
        return False
    if not current:
        return True
    try:
        return datetime.fromisoformat(candidate) >= \
            datetime.fromisoformat(current)
    except (TypeError, ValueError):
        return True


def _merge_custom_fields(old_fields, new_fields):
    """customFields merged by key: new entries overwrite same-key old ones.

    Old-only keys survive (complementary collectors), order is stable:
    old order first, then new-only keys. Non-dict entries are skipped.
    """
    merged = []
    positions = {}
    for cf in old_fields if isinstance(old_fields, list) else []:
        if isinstance(cf, dict) and cf.get('key') and \
                cf['key'] not in positions:
            positions[cf['key']] = len(merged)
            merged.append(copy.deepcopy(cf))
    for cf in new_fields if isinstance(new_fields, list) else []:
        if not isinstance(cf, dict) or not cf.get('key'):
            continue
        if cf['key'] in positions:
            merged[positions[cf['key']]] = copy.deepcopy(cf)
        else:
            positions[cf['key']] = len(merged)
            merged.append(copy.deepcopy(cf))
    return merged


def merge_record_fields(old, new):
    """Field-level merge of two records sharing one recordId (pure).

    - Each present test-type block (dartTestInfo/arktsTestInfo/
      integrationTestInfo) and sizeInfo of the incoming record overwrites
      its own slot as a whole; slots the incoming record lacks keep the
      existing value (complementary merge across collectors).
    - The main testInfo is recomputed from ALL type blocks present after
      the merge (sums, passRate, testStatus by failedCases, summed
      durations, concatenated failedCaseDetails).
    - buildInfo and reportTime take the latest (by startTime/reportTime).
    - customFields merge by key; links/tags/remark take the incoming ones.
    """
    merged = copy.deepcopy(old)
    new_basic = new.get('basicInfo')
    new_basic = new_basic if isinstance(new_basic, dict) else {}
    basic = merged.get('basicInfo')
    if not isinstance(basic, dict):
        basic = {}
        merged['basicInfo'] = basic
    for key in ('frameworkType', 'frameworkVersion', 'targetPlatform',
                'buildMode'):
        if key in new_basic:
            basic[key] = copy.deepcopy(new_basic[key])
    for key in TEST_TYPE_BLOCKS + ('sizeInfo',):
        if key in new_basic:
            basic[key] = copy.deepcopy(new_basic[key])
    blocks = [basic[key] for key in TEST_TYPE_BLOCKS
              if isinstance(basic.get(key), dict)]
    old_ti = basic.get('testInfo')
    fallback_duration = old_ti.get('testDurationSeconds') \
        if isinstance(old_ti, dict) else None
    if blocks:
        basic['testInfo'] = _test_info_from_blocks(blocks, fallback_duration)
        # The dashboard renders one aggregate suite per record; label it 'UT'
        # whenever unit-test blocks (Dart / ArkTS) are present so the label
        # reflects the combined unit-test content instead of drifting to the
        # last writer's module name.
        if any(k in basic for k in ('dartTestInfo', 'arktsTestInfo')):
            basic['testInfo']['testProject'] = 'UT'
    elif isinstance(new_basic.get('testInfo'), dict):
        basic['testInfo'] = copy.deepcopy(new_basic['testInfo'])
    old_bi = basic.get('buildInfo')
    new_bi = new_basic.get('buildInfo')
    # buildInfo reflects the compile/packaging build, owned by the compile
    # form (a sizeInfo-only record with no test-type block). Test forms
    # (sdk-unit / arkts_ut / integration) must not override it -- an ohosTest
    # rebuild failure belongs in testStatus, not the packaging build status.
    # A test form only seeds buildInfo when none exists yet.
    new_is_test_form = any(k in new_basic for k in TEST_TYPE_BLOCKS)
    if isinstance(new_bi, dict) and (
            not new_is_test_form or not isinstance(old_bi, dict)):
        basic['buildInfo'] = copy.deepcopy(new_bi)
    if _iso_newer(new.get('reportTime'), merged.get('reportTime')):
        merged['reportTime'] = new['reportTime']
    old_ext = merged.get('extensionInfo')
    old_ext = old_ext if isinstance(old_ext, dict) else {}
    new_ext = new.get('extensionInfo')
    new_ext = new_ext if isinstance(new_ext, dict) else {}
    ext = dict(old_ext)
    for key in ('links', 'tags', 'remark'):
        if key in new_ext:
            ext[key] = copy.deepcopy(new_ext[key])
    ext['customFields'] = _merge_custom_fields(
        old_ext.get('customFields'), new_ext.get('customFields'))
    combined = _combined_unit_coverage_fields(basic)
    if combined:
        combined_keys = {cf['key'] for cf in combined}
        ext['customFields'] = [cf for cf in ext['customFields']
                               if cf.get('key') not in combined_keys] + combined
    # Refresh the legacy libboard display keys to the combined dart+arkts value
    # so the stock rounds view shows merged unit-test coverage (not Dart alone).
    legacy = _legacy_display_coverage_fields(basic)
    ext['customFields'] = [cf for cf in ext['customFields']
                           if cf.get('key') not in _LEGACY_COVERAGE_KEYS] + legacy
    merged['extensionInfo'] = ext
    return merged


def _merge_by_record_id(existing_records, session_records, date_key,
                        next_seq):
    """Merge in place: same-recordId records field-merge, others append."""
    merged_records = list(existing_records)
    id_index = _record_id_index(merged_records)
    my_final = []
    for rec in session_records:
        rid = rec.get('recordId') or ''
        idx = id_index.get(rid) if rid else None
        if idx is not None:
            final = merge_record_fields(merged_records[idx], rec)
            merged_records[idx] = final
        else:
            final = copy.deepcopy(rec)
            if not rid:
                # No usable recordId: fall back to the day-global sequence
                # (per-plugin records always carry a fixed-001 recordId).
                head = '%s-unknown-%s' % ((final.get('basicInfo') or {}).get(
                    'frameworkType', 'flutter'), date_key)
                final['recordId'] = '%s-%03d' % (head, next_seq)
                next_seq += 1
            id_index[final['recordId']] = len(merged_records)
            merged_records.append(final)
        my_final.append(final)
    return merged_records, my_final


def merge_daily_dataset(existing_doc, session_records, date_key, now):
    """Merge records into the day file; zero write on validation failure.

    Field-level merge keyed by recordId: an incoming record whose
    recordId already exists merges its test-type blocks / sizeInfo /
    customFields into the existing record (recomputing the main testInfo
    summary), keeping unrelated records untouched; new recordIds are
    appended. Re-merging the same session is idempotent.
    """
    notes = []
    if existing_doc is None:
        existing_doc = {'schemaVersion': SCHEMA_VERSION, 'records': []}
    if not isinstance(existing_doc, dict):
        notes.append('WARN: daily file of %s is not a JSON object, zero '
                     'write to keep it' % date_key)
        return None, None, notes
    existing_records = existing_doc.get('records')
    if not isinstance(existing_records, list):
        notes.append('WARN: daily file of %s has non-list records, zero '
                     'write to keep it' % date_key)
        return None, None, notes
    next_seq = _next_day_seq(existing_records, notes)
    # A remote record's broken shape can surface either in the merge itself
    # (type-block count sums, customFields key hashing) or in re-validation
    # (e.g. a sizeInfo whose breakdown is not an object). Both must fail
    # closed with zero write instead of raising: an exception here would
    # abort the whole archive run for every remaining date, not just this
    # one (see _archive_dashboard_dir's sum generator).
    try:
        merged_records, my_final = _merge_by_record_id(
            existing_records, session_records, date_key, next_seq)
    except (KeyError, TypeError, AttributeError) as exc:
        notes.append('malformed record: %r' % exc)
        notes.append('WARN: daily merge hit a malformed remote record, '
                     'zero write')
        return None, None, notes
    errors = []
    for rec in my_final:
        try:
            errors.extend(e for e in validate_record(rec, None)
                          if not e.startswith('warn'))
        except (KeyError, TypeError, AttributeError) as exc:
            errors.append('malformed record: %r' % exc)
    if errors:
        notes.extend(errors)
        notes.append('WARN: session records failed re-validation, zero '
                     'write')
        return None, None, notes
    # Only well-formed string recordIds take part in the duplicate check
    # (same filter as _record_id_index): a pre-existing remote record may
    # carry an unhashable recordId (list / dict), which must not raise here
    # and abort the archive run for every remaining date.
    all_ids = [rec['recordId'] for rec in merged_records
               if isinstance(rec, dict)
               and isinstance(rec.get('recordId'), str)]
    if len(set(all_ids)) != len(all_ids):
        notes.append('WARN: duplicate recordIds in the merged daily file '
                     '(pre-existing records kept as-is)')

    merged_doc = dict(existing_doc)
    # The merged file always conforms to the current schema: per-plugin
    # records may carry the optional sizeInfo / test-type blocks introduced
    # in 1.1.0, so keeping an older existing schemaVersion (e.g. 1.0.0)
    # would make the merged doc fail 1.1.0 validation downstream.
    merged_doc['schemaVersion'] = SCHEMA_VERSION
    merged_doc['generatedAt'] = now.isoformat()
    merged_doc['dataSource'] = ('flutter_packages unit-test daily merge '
                                '(one record per plugin per day, '
                                'recordId field-level idempotent)')
    merged_doc['records'] = merged_records
    return merged_doc, my_final, notes


def download_daily_doc(exe, daily_key, local_path):
    """(status, doc, detail): ok / missing (fresh day) / corrupt / error.

    'corrupt' means the download itself succeeded (rc=0) but the content is
    not parsable JSON: the object demonstrably exists, so callers must never
    treat it as a fresh day and overwrite it. 'error' stays reserved for
    transport-level failures whose cause is ambiguous (missing vs broken).
    """
    if local_path.exists():
        local_path.unlink()
    rc, out = archive_download(exe, daily_key, local_path)
    detail = 'rc=%s out=%r' % (rc, (out or '').strip()[-160:])
    if rc == 0 and local_path.is_file():
        try:
            return 'ok', json.loads(
                local_path.read_text(encoding='utf-8')), detail
        except (OSError, ValueError) as exc:
            return 'corrupt', None, '%s (unparsable: %s)' % (detail, exc)
    if archive_missing(rc, out):
        return 'missing', None, detail
    return 'error', None, detail


def verify_daily_doc(exe, daily_key, local_path, my_final, session_records):
    """Re-download the day file and check this run's contributed slots survived.

    Per-plugin records share a fixed recordId, so a concurrent writer can
    keep our recordId yet drop the blocks we just merged; recordId presence
    alone cannot detect that. For every final record we therefore compare
    the slots THIS collector contributed (the dartTestInfo / arktsTestInfo /
    integrationTestInfo / sizeInfo present in the session records) against
    the read-back record by deep equality. Slots we did not contribute may
    be legitimately updated by concurrent collectors and are ignored. Any
    missing record or mismatched contributed slot returns False; the caller
    retries, and the recordId field-level merge is idempotent so a retry is
    always safe.
    """
    status, doc, _detail = download_daily_doc(exe, daily_key, local_path)
    if status != 'ok' or not isinstance(doc, dict):
        return False
    # The read-back is remote input: a non-list records slot fails the
    # verify (the caller retries), and entries with a non-string recordId
    # are skipped instead of raising -- an unhashable key here would abort
    # the archive run for every remaining date.
    readback_records = doc.get('records')
    if not isinstance(readback_records, list):
        return False
    got = {}
    for rec in readback_records:
        if isinstance(rec, dict) and isinstance(rec.get('recordId'), str) \
                and rec['recordId']:
            got[rec['recordId']] = rec
    # Slots contributed per recordId by this run's session records.
    contributed = {}
    for rec in session_records:
        rid = rec.get('recordId')
        basic = rec.get('basicInfo')
        if not rid or not isinstance(basic, dict):
            continue
        slots = contributed.setdefault(rid, set())
        for key in TEST_TYPE_BLOCKS + ('sizeInfo',):
            if key in basic:
                slots.add(key)
    # When several session records share a recordId, my_final also holds the
    # intermediate merge results; only the LAST entry per recordId is the
    # final merged record. Verify only those — an intermediate entry lacks
    # the slots a later session record contributes, which would otherwise
    # produce a false negative and strand the round files in pending forever.
    final_by_id = {}
    for rec in my_final:
        rid = rec.get('recordId')
        if rid:
            final_by_id[rid] = rec
    for rid, rec in final_by_id.items():
        readback = got.get(rid)
        if not isinstance(readback, dict):
            return False
        my_basic = rec.get('basicInfo')
        rb_basic = readback.get('basicInfo')
        if not isinstance(my_basic, dict) or not isinstance(rb_basic, dict):
            return False
        for key in contributed.get(rid, ()):
            if key not in rb_basic or rb_basic[key] != my_basic.get(key):
                return False
    return True


def move_round_file(path, subdir):
    """Move a per-round file into a subdirectory (uploaded/rejected)."""
    dest_dir = path.parent / subdir
    dest_dir.mkdir(parents=True, exist_ok=True)
    os.replace(str(path), str(dest_dir / path.name))


def _inspect_round_file(path):
    """(date_key, records, bad) for one pending per-round file."""
    try:
        doc = json.loads(path.read_text(encoding='utf-8'))
    except (OSError, ValueError) as exc:
        return None, None, 'unreadable: %s' % exc
    records = doc.get('records') if isinstance(doc, dict) else None
    if not isinstance(records, list) or not records:
        return None, None, 'no records'
    try:
        errors = [e for rec in records
                  for e in validate_record(rec, None)
                  if not e.startswith('warn')]
    except Exception as exc:  # malformed record shape
        errors = ['malformed record: %r' % exc]
    if errors:
        return None, None, 'validation failed: %s' % '; '.join(errors)
    date_keys = set()
    for rec in records:
        m = RECID_SEQ_RE.search(rec.get('recordId') or '')
        date_keys.add(m.group(1) if m else None)
    if None in date_keys or len(date_keys) != 1:
        return None, None, 'record date not derivable'
    return date_keys.pop(), records, None


def scan_pending_rounds(dash_dir, notes, quarantine=True):
    """Group un-archived per-round files by record date.

    Pending files sit directly in dashboard/ (processed ones live in the
    uploaded/ and rejected/ subdirectories, so a flat glob sees only
    pending files). Invalid files are quarantined so they never block the
    valid ones. Returns (OrderedDict date_key -> [(path, records)], count).
    """
    groups = OrderedDict()
    quarantined = 0
    for path in sorted(dash_dir.glob('framework-data_*.json')):
        if not ARCHIVE_ROUND_RE.match(path.name):
            continue  # not a per-round file, leave it alone
        date_key, records, bad = _inspect_round_file(path)
        if bad is None:
            groups.setdefault(date_key, []).append((path, records))
        else:
            notes.append('WARN: %s (%s)' % (
                'quarantined' if quarantine else 'would quarantine',
                path.name) + ' - ' + bad)
            if quarantine:
                move_round_file(path, REJECTED_SUBDIR)
            quarantined += 1
    return groups, quarantined


def _archive_attempt(exe, date_key, items, attempt, temp_dir, notes):
    """One read-merge-upload-verify attempt: 'ok' / 'fail' / 'retry'.

    'retry' sleeps before returning so the next attempt backs off.
    """
    daily_key = ARCHIVE_DAILY_KEY % date_key
    status, existing_doc, detail = download_daily_doc(
        exe, daily_key, temp_dir / ('daily-%s.json' % date_key))
    if status == 'corrupt':
        # rc=0 proves the object exists: bootstrapping a fresh day here
        # would overwrite it and destroy other writers' (possibly
        # recoverable) records. Corruption is deterministic, so fail closed
        # immediately instead of retrying; the round files stay pending.
        notes.append('WARN: daily file of %s downloaded but unparsable '
                     '(%s); the object exists, never treated as a fresh '
                     'day - keep pending, zero write' % (date_key, detail))
        return 'fail'
    if status == 'error':
        # Ambiguous CLI failure (see archive_missing). The probe round-trip
        # on our own key distinguishes a fresh day (object missing) from
        # broken auth/network; an empty day file is only bootstrapped when
        # the probe proves the connection works and a re-download still
        # cannot fetch the daily object. Otherwise keep pending and retry.
        if probe_write_read(exe, temp_dir, notes):
            status, existing_doc, detail = download_daily_doc(
                exe, daily_key, temp_dir / ('daily-%s.json' % date_key))
            if status == 'error':
                if attempt < ARCHIVE_UPLOAD_RETRIES:
                    # Probe ok but the daily object still unreadable:
                    # give transient failures more chances before the
                    # irreversible fresh-day bootstrap.
                    notes.append('WARN: probe ok but daily download still '
                                 'failing (%s), attempt %d, retry before '
                                 'fresh-day bootstrap' % (detail, attempt))
                    time.sleep(1.0 + random.random())
                    return 'retry'
                notes.append('archive: probe ok but daily download still '
                             'failing (%s) on the final attempt; treating '
                             '%s as a fresh day' % (detail, date_key))
                status, existing_doc = 'missing', None
        else:
            notes.append('WARN: daily file download failed (%s), attempt %d, '
                         'keep pending [%s]' % (date_key, attempt, detail))
            time.sleep(1.0 + random.random())
            return 'retry'
    session_records = [rec for _path, recs in items for rec in recs]
    merged_doc, my_final, merge_notes = merge_daily_dataset(
        existing_doc, session_records, date_key, datetime.now(TZ))
    notes.extend(merge_notes)
    if merged_doc is None:
        return 'fail'  # zero write, files stay pending
    staging = temp_dir / ('staging-%s.json' % date_key)
    staging.write_text(
        json.dumps(merged_doc, ensure_ascii=False, indent=2) + '\n',
        encoding='utf-8')
    rc, out = archive_upload(exe, staging, daily_key)
    if rc != 0:
        notes.append('WARN: daily upload attempt %d failed (%s): rc=%s '
                     'out=%r' % (attempt, date_key, rc,
                                 (out or '').strip()[-160:]))
        time.sleep(1.0 + random.random())
        return 'retry'
    verify_path = temp_dir / ('verify-%s.json' % date_key)
    if not verify_daily_doc(exe, daily_key, verify_path, my_final,
                            session_records):
        notes.append('WARN: post-upload verify failed (attempt %d, %s), '
                     'concurrent overwrite suspected' % (attempt, date_key))
        time.sleep(1.0 + random.random() * 2.0)
        return 'retry'
    # A single read-back still leaves a window where a concurrent writer
    # overwrites the day file right after our verify; moving the round
    # files out of the pending queue then would silently lose this round.
    # Confirm once more after a short delay and only move when BOTH
    # read-backs still carry our contributed slots (the merge is
    # idempotent, so a retry after a failed re-confirm is always safe).
    time.sleep(1.0 + random.random())
    confirm_path = temp_dir / ('confirm-%s.json' % date_key)
    if not verify_daily_doc(exe, daily_key, confirm_path, my_final,
                            session_records):
        notes.append('WARN: post-upload re-confirm failed (attempt %d, %s), '
                     'concurrent overwrite suspected, keep pending'
                     % (attempt, date_key))
        time.sleep(1.0 + random.random() * 2.0)
        return 'retry'
    for path, _recs in items:
        move_round_file(path, UPLOADED_SUBDIR)
    notes.append('archive: recordIds of %s: %s' % (
        date_key, ', '.join(
            rec.get('recordId') or '?' for rec in my_final)))
    return 'ok'


def archive_one_date(exe, date_key, items, temp_dir, notes):
    """Read existing -> merge -> upload -> verify; move files on success.

    Concurrency: no lock object is used. The archive CLI cannot delete one,
    and a lock left behind until TTL expiry would block the
    CPF-Flutter/tests collector (stat-based freshness) for up to 10 minutes
    and silently drop its daily merges. Instead every attempt re-reads the
    day file and the upload is verified by two delayed read-backs before
    the pending files move to uploaded/: a race costs at most a retry, and
    the recordId field-level merge is idempotent, so concurrent writers
    converge to one record per plugin per day.
    """
    notes.append('archive: %d file(s) of %s -> %s'
                 % (len(items), date_key, ARCHIVE_DAILY_KEY % date_key))
    for attempt in range(1, ARCHIVE_UPLOAD_RETRIES + 1):
        outcome = _archive_attempt(
            exe, date_key, items, attempt, temp_dir, notes)
        if outcome != 'retry':
            return outcome == 'ok'
    notes.append('WARN: archive of %s gave up after %d attempts, keep '
                 'pending' % (date_key, ARCHIVE_UPLOAD_RETRIES))
    return False


def _archive_dashboard_dir(dash_dir, args, notes):
    """Archive mode core; assumes the dashboard dir exists."""
    groups, quarantined = scan_pending_rounds(
        dash_dir, notes, quarantine=not args.dry_run)
    if not groups:
        notes.append('skip: no pending per-round files under %s' % dash_dir)
        return 1 if quarantined else 0
    if args.dry_run:
        for date_key in sorted(groups):
            notes.append('dry-run: would archive %d file(s) of %s'
                         % (len(groups[date_key]), date_key))
        notes.append('dry-run: pending datasets validated, nothing '
                     'uploaded, nothing moved')
        return 0
    exe = archive_cli()
    if exe is None:
        notes.append('WARN: archive CLI not found on PATH, keep %d '
                     'file(s) pending'
                     % sum(len(v) for v in groups.values()))
        return 1
    # Only a run that bootstrapped the obsutil config may uninstall it:
    # a host with a pre-configured .obsutilconfig keeps its own file.
    bootstrapped_config = not obsutil_config_path().exists()
    archive_init_cli(exe, notes)
    temp_dir = Path(tempfile.mkdtemp(prefix='sdk-dash-archive-'))
    try:
        failed = quarantined + sum(
            0 if archive_one_date(exe, date_key, groups[date_key],
                                  temp_dir, notes) else 1
            for date_key in sorted(groups))
    finally:
        shutil.rmtree(temp_dir, ignore_errors=True)
        if bootstrapped_config:
            archive_uninstall_cli(exe, notes)
    return 1 if failed else 0


def run_archive(log_dir, args, notes):
    """--archive entry: merge every pending per-round file into its OBS
    daily file. Returns a process exit code (0 = all clean / nothing to
    do, 1 = something WARN-worthy; pending files are never lost).
    """
    dash_dir = log_dir / 'dashboard'
    if not dash_dir.is_dir():
        notes.append('skip: no dashboard dir under %s (nothing to archive)'
                     % log_dir)
        return 0
    try:
        return _archive_dashboard_dir(dash_dir, args, notes)
    except Exception as exc:  # archiving must never fail the pipeline
        notes.append('WARN: archive failed: %s' % exc)
        return 1


if __name__ == '__main__':
    sys.exit(main())

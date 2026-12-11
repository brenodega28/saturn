#!/usr/bin/env bash
# Fast, multi-process sharded test runner for Packages/SaturnCore.
# Gives each shard its own MainActor thread and avoids SwiftPM manifest/lock overhead.
#
# Usage:
#   scripts/test-core.sh [--unit] [--shards N] [--skip-build] [--filter REGEX] [--verbose]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
PKG="$ROOT/Packages/SaturnCore"

SHARDS=4
UNIT_ONLY=0
SKIP_BUILD=0
USER_FILTER=""
VERBOSE=0

while [ $# -gt 0 ]; do
  case "$1" in
    --unit) UNIT_ONLY=1; shift ;;
    --shards) SHARDS="$2"; shift 2 ;;
    --skip-build) SKIP_BUILD=1; shift ;;
    --filter) USER_FILTER="$2"; shift 2 ;;
    --verbose|-v) VERBOSE=1; shift ;;
    -h|--help)
      sed -n '2,6p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [ "$SKIP_BUILD" -eq 0 ]; then
  echo "==> Building SaturnCore tests"
  swift build --package-path "$PKG" --build-tests
fi

DEV_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}"
HELPER="$DEV_DIR/Toolchains/XcodeDefault.xctoolchain/usr/libexec/swift/pm/swiftpm-testing-helper"
FW_DIR="$DEV_DIR/Platforms/MacOSX.platform/Developer/Library/Frameworks"
TEST_BIN="$PKG/.build/debug/SaturnCorePackageTests.xctest/Contents/MacOS/SaturnCorePackageTests"

if [ ! -x "$HELPER" ] || [ ! -x "$TEST_BIN" ]; then
  echo "error: swiftpm-testing-helper or built SaturnCorePackageTests binary not found; run without --skip-build" >&2
  exit 1
fi

exec python3 - "$HELPER" "$TEST_BIN" "$FW_DIR" "$PKG/Tests/SaturnCoreTests" "$SHARDS" "$UNIT_ONLY" "$USER_FILTER" "$VERBOSE" <<'PY'
import concurrent.futures
import glob
import os
import re
import subprocess
import sys
import time
from collections import defaultdict

helper, test_bin, fw_dir, tests_dir, shards_str, unit_only_str, user_filter, verbose_str = sys.argv[1:9]
num_shards = max(1, int(shards_str))
unit_only = unit_only_str == "1"
verbose = verbose_str == "1"

child_env = dict(os.environ)
child_env["DYLD_FRAMEWORK_PATH"] = fw_dir + (":" + child_env["DYLD_FRAMEWORK_PATH"] if child_env.get("DYLD_FRAMEWORK_PATH") else "")

t_start = time.monotonic()

# 1. Discover all compiled Swift Testing tests via swiftpm-testing-helper (~50ms)
list_res = subprocess.run(
    [helper, "--test-bundle-path", test_bin, "--testing-library", "swift-testing", "--list-tests"],
    capture_output=True, text=True, env=child_env,
)
if list_res.returncode != 0:
    sys.stderr.write(list_res.stdout + list_res.stderr)
    sys.exit(list_res.returncode)
suite_tests = defaultdict(list)
for line in list_res.stdout.splitlines():
    line = line.strip()
    if "/" not in line:
        continue
    suite_id = line.split("/", 1)[0]
    if user_filter and not re.search(user_filter, line):
        continue
    suite_tests[suite_id].append(line)

suite_counts = {sid: len(items) for sid, items in suite_tests.items()}

if not suite_counts:
    print("No matching tests found.")
    sys.exit(0)

# 2. Scan test sources for suite weights and pure unit classification
IO_MARKERS = (
    "@MainActor", "DaemonHarness", "SaturnHost", "AgentHarness", "FakeClaude",
    "TestRepository", "AppDatabase.open", "CommandRunner", "Process(",
    "Hummingbird", "HTTPStub", "Lavish", "AppRunner", "WorktreeManager",
    "SaturnMCPServer", "FakeTools", "Task.sleep", "Thread.sleep", "usleep",
)
suite_weight_mult = {}
pure_unit_suites = set()

for path in sorted(glob.glob(os.path.join(tests_dir, "*.swift"))):
    fname = os.path.basename(path)
    text = open(path, encoding="utf-8").read()
    types = re.findall(r"(?:final\s+)?(?:struct|class|actor|enum)\s+(\w+)", text)
    is_real = fname.startswith("Real")
    is_pure = (not is_real) and not any(m in text for m in IO_MARKERS)
    if "DaemonHarness" in text or "SaturnHost.start" in text or "FleetPair" in text:
        mult = 6.0
    elif any(k in text for k in ("AgentHarness", "WorkflowDriver", "RunEngine(", "AgentRuntime(", "ChatSession(")):
        mult = 5.0
    elif ".serialized" in text or "@MainActor" in text:
        mult = 3.0
    elif is_pure:
        mult = 0.2
    else:
        mult = 1.0
    for t in types:
        sid = f"SaturnCoreTests.{t}"
        suite_weight_mult[sid] = mult
        if is_pure:
            pure_unit_suites.add(sid)

if unit_only:
    selected = {s: c for s, c in suite_counts.items() if s in pure_unit_suites}
    if not selected:
        print("No pure unit suites matched.")
        sys.exit(0)
    num_shards = 1
else:
    selected = dict(suite_counts)

# 3. Balance suites across shards using LPT (heaviest suites first)
weighted = []
for sid, count in selected.items():
    weight = count * suite_weight_mult.get(sid, 1.0)
    weighted.append((weight, sid, count))
weighted.sort(reverse=True)

shard_count = min(num_shards, len(weighted))
shards = [{"weight": 0.0, "suites": [], "tests": 0} for _ in range(shard_count)]
for weight, sid, count in weighted:
    target = min(shards, key=lambda b: b["weight"])
    target["weight"] += weight
    target["suites"].append(sid)
    target["tests"] += count

mode_label = "unit" if unit_only else f"{shard_count} shards"
total_listed = sum(selected.values())
print(f"==> Running {total_listed} tests across {len(selected)} suites ({mode_label})")

def run_shard(idx, shard):
    if user_filter and shard_count == 1:
        pattern = user_filter
    elif user_filter:
        selected_ids = []
        for sid in shard["suites"]:
            for tid in suite_tests[sid]:
                selected_ids.append(tid.split("(", 1)[0])
        pattern = r"^(" + "|".join(re.escape(tid) for tid in selected_ids) + r")"
    else:
        names = [s.split(".", 1)[1] for s in shard["suites"]]
        pattern = r"^SaturnCoreTests\.(" + "|".join(re.escape(n) for n in names) + r")/"
    cmd = [
        helper,
        "--test-bundle-path", test_bin,
        "--testing-library", "swift-testing",
        "--filter", pattern,
    ]
    t0 = time.monotonic()
    res = subprocess.run(cmd, capture_output=True, text=True, env=child_env)
    dt = time.monotonic() - t0
    out = res.stdout + res.stderr
    m = re.search(r"Test run with (\d+) tests? in (\d+) suites? (passed|failed) after ([\d.]+) seconds(?: with (\d+) issues?)?", out)
    issues = [l for l in out.splitlines() if "✘" in l]
    return {
        "idx": idx,
        "code": res.returncode,
        "wall": dt,
        "suites": len(shard["suites"]),
        "listed": shard["tests"],
        "summary": m.group(0) if m else f"exit {res.returncode}",
        "ran_tests": int(m.group(1)) if m else 0,
        "ran_suites": int(m.group(2)) if m else 0,
        "issues": issues,
        "output": out,
    }

results = []
with concurrent.futures.ThreadPoolExecutor(max_workers=shard_count) as pool:
    futs = [pool.submit(run_shard, i + 1, s) for i, s in enumerate(shards)]
    for f in concurrent.futures.as_completed(futs):
        results.append(f.result())

results.sort(key=lambda r: r["idx"])
wall_total = time.monotonic() - t_start
any_failed = False

for r in results:
    mark = "PASS" if r["code"] == 0 else "FAIL"
    print(f"  shard {r['idx']}: [{mark}] {r['wall']:5.2f}s  ({r['ran_tests']} tests, {r['ran_suites']} suites)")
    if r["code"] != 0:
        any_failed = True
        for line in r["issues"]:
            print(f"    {line}")
    if verbose:
        print(r["output"])

sum_tests = sum(r["ran_tests"] for r in results)
sum_suites = sum(r["ran_suites"] for r in results)
status = "FAILED" if any_failed else "PASSED"
print(f"==> {status}: {sum_tests} tests in {sum_suites} suites in {wall_total:.2f}s")
sys.exit(1 if any_failed else 0)
PY

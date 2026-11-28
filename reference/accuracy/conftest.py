"""Fixtures, the regression gate and the report.

Plain runs (`just accuracy-quick`, `just test-parity`) check absolute limits only. With --gate (`just accuracy`):
- a missing helper or raw fails instead of skipping, and every reply must come from the GPU backend;
- every case in reference/accuracy-baseline.json must run, and no recorded metric may get worse than its baseline;
- a report goes to docs/measurements/<date>-accuracy-<helper build>.md and .json.
--accept (`just accuracy-accept`) does all that and then rewrites the baseline, only if the whole suite ran and passed.
"""

import datetime
import json
import subprocess
import tomllib
from pathlib import Path

import numpy as np
import pytest

from helpers import DATA, HELPER, RAWS, REPO, make_input, python_render, sha256, start_helper

BASELINE = REPO / "reference/accuracy-baseline.json"
MEASUREMENTS = REPO / "docs/measurements"
SUITE = REPO / "reference/accuracy"
# Repeat renders are bit-identical on both engines (noise floor 0, 2026-11-27), so the tolerances only absorb
# rounding in the recorded numbers. A metric may get better freely; worse by more than this fails.
TOLERANCES = {"_de": 0.001, "_ratio": 0.01, "_ev": 1e-4, "_shift255": 0.05, "_level255": 0.05}
EXPECTED_BACKEND = "GPU"

RESULTS = {}  # test id -> recorded metrics
RUN = {"backends": set(), "deselected": 0}


def pytest_addoption(parser):
    parser.addoption("--refresh-reference", action="store_true",
                     help="render upstream again instead of reading test_raws/parity-cache/")
    parser.addoption("--gate", action="store_true", help="fail on missing inputs, regressions and missing cases")
    parser.addoption("--accept", action="store_true", help="--gate, then write this run as the new baseline")
    parser.addoption("--baseline", type=Path, default=BASELINE, help="baseline file to compare against or write")


def gating(config):
    return config.getoption("--gate") or config.getoption("--accept")


def missing(config, reason):
    """A missing helper or input: a skip in a plain run, a failure in a gated one."""
    (pytest.fail if gating(config) else pytest.skip)(reason)


@pytest.fixture(scope="session")
def refresh(request):
    return request.config.getoption("--refresh-reference")


@pytest.fixture(scope="session")
def helper(request, tmp_path_factory):
    if not HELPER.exists():
        missing(request.config, f"helper not built at {HELPER} (just setup-mac)")
    call, process = start_helper(tmp_path_factory.mktemp("helper"))
    yield call
    RUN["backends"] |= call.backends
    process.stdin.close()
    process.wait()


@pytest.fixture(scope="session", params=RAWS, ids=[raw.split(".")[0] for raw in RAWS])
def image(request):
    if not (REPO / "test_raws" / request.param).exists():
        missing(request.config, f"{request.param} not in test_raws/")
    return make_input(request.param)


def _plain(value):
    if isinstance(value, (np.ndarray, list, tuple)):
        return [round(float(item), 6) for item in value]
    return round(float(value), 6)


def regressions(metrics, baseline):
    """Metrics that got worse than the baseline by more than their tolerance."""
    found = []
    for key, before in baseline.items():
        tolerance = next((tol for suffix, tol in TOLERANCES.items() if key.endswith(suffix)), None)
        now = metrics.get(key)
        if tolerance is None:
            continue
        if now is None:
            found.append(f"{key} not recorded")
        elif key.endswith("_de") and now > before + tolerance:
            found.append(f"{key} {now} > baseline {before}")
        elif not key.endswith("_de") and np.any(np.abs(np.subtract(now, before)) > tolerance):
            found.append(f"{key} {now} vs baseline {before}")
    return found


@pytest.fixture
def record(request):
    """record(**metrics): keeps a case's numbers for the report, and in a gated run checks them against the baseline."""
    def save(**metrics):
        metrics = {key: _plain(value) for key, value in metrics.items()}
        RESULTS[request.node.nodeid] = metrics
        baseline = request.config.stash.get(_baseline_key, {}).get(request.node.nodeid)
        if gating(request.config) and baseline is not None:
            found = regressions(metrics, baseline)
            assert not found, "worse than the baseline: " + "; ".join(found)
    return save


_baseline_key = pytest.StashKey[dict]()


def pytest_configure(config):
    baseline = config.getoption("--baseline")
    if gating(config) and baseline.exists():
        config.stash[_baseline_key] = json.loads(baseline.read_text())["cases"]


def pytest_deselected(items):
    RUN["deselected"] += len(items)


def pytest_runtest_logreport(report):
    if report.when == "call" and report.passed:
        RESULTS.setdefault(report.nodeid, {})


def _whole_suite(session):
    paths = [str((REPO / arg).resolve()) if not arg.startswith("/") else arg for arg in session.config.args]
    return RUN["deselected"] == 0 and paths in ([str(SUITE)], [str(SUITE) + "/"])


def _helper_identity():
    build = sha256(HELPER.read_bytes())[:12] if HELPER.exists() else "missing"
    try:
        commit = subprocess.run(["git", "-C", str(HELPER.parents[2]), "rev-parse", "--short", "HEAD"],
                                capture_output=True, text=True, check=True).stdout.strip()
    except (subprocess.CalledProcessError, IndexError):
        commit = "unknown"
    return {"helper": str(HELPER), "helper_commit": commit, "helper_build": build, "data": str(DATA)}


def _upstream_pin():
    project = tomllib.loads((REPO / "reference/pyproject.toml").read_text())
    return project["tool"]["uv"]["sources"]["spektrafilm"]["rev"]


def _write_report(session, problems, run):
    stamp = f"{datetime.date.today().isoformat()}-accuracy-{run['helper_build']}"
    MEASUREMENTS.mkdir(parents=True, exist_ok=True)
    (MEASUREMENTS / f"{stamp}.json").write_text(json.dumps({**run, "cases": RESULTS}, indent=1))
    lines = [f"# Accuracy run {run['date']}", "",
             f"Helper `{run['helper_commit']}` (build {run['helper_build']}), upstream `{run['upstream']}`, "
             f"backend {', '.join(run['backends']) or 'none'}. {run['passed']} passed, {run['failed']} failed.", "",
             "Generated by `just accuracy`. Darkroom's published figures are not comparable to these (other chart, "
             "settings and metrics; see 2026-11-27-accuracy-step3.md).", ""]
    if problems:
        lines += ["## Gate problems", ""] + [f"- {problem}" for problem in problems] + [""]
    by_file = {}
    for nodeid, metrics in sorted(RESULTS.items()):
        by_file.setdefault(nodeid.split("::")[0].split("/")[-1], []).append((nodeid.split("::", 1)[1], metrics))
    for name, rows in by_file.items():
        lines += [f"## {name}", "", "| Case | Metrics |", "| --- | --- |"]
        lines += [f"| `{case}` | {', '.join(f'{k} {v}' for k, v in metrics.items()) or '-'} |" for case, metrics in rows]
        lines.append("")
    (MEASUREMENTS / f"{stamp}.md").write_text("\n".join(lines))


def pytest_sessionfinish(session, exitstatus):
    config = session.config
    if not gating(config):
        return
    problems = []
    if RUN["backends"] and not all(EXPECTED_BACKEND in backend for backend in RUN["backends"]):
        problems.append(f"backend {sorted(RUN['backends'])}, expected {EXPECTED_BACKEND}")
    whole = _whole_suite(session)
    baseline = config.stash.get(_baseline_key, None)
    if whole and baseline is not None:
        problems += [f"case did not run: {nodeid}" for nodeid in sorted(set(baseline) - set(RESULTS))]
    reporter = config.pluginmanager.get_plugin("terminalreporter")
    failed = len(reporter.stats.get("failed", [])) + len(reporter.stats.get("error", []))
    run = {"date": datetime.date.today().isoformat(), **_helper_identity(), "upstream": _upstream_pin(),
           "backends": sorted(RUN["backends"]), "passed": len(reporter.stats.get("passed", [])), "failed": failed}
    _write_report(session, problems, run)
    if config.getoption("--accept"):
        if failed or problems or exitstatus != 0 or not whole:
            problems.append("baseline not written: accept needs the whole suite (no -k or paths) to pass")
        else:
            baseline_path = config.getoption("--baseline")
            baseline_path.write_text(json.dumps({**run, "cases": RESULTS}, indent=1, sort_keys=True) + "\n")
            reporter.write_line(f"baseline written: {baseline_path} ({len(RESULTS)} cases)")
    for problem in problems:
        reporter.write_line(f"GATE: {problem}", red=True)
    if problems:
        session.exitstatus = pytest.ExitCode.TESTS_FAILED


def pytest_terminal_summary(terminalreporter):
    if python_render.hits or python_render.misses:
        terminalreporter.write_line(f"upstream renders: {python_render.hits} from cache, {python_render.misses} rendered")

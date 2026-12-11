#!/usr/bin/env python3
"""Run the complete core XCTest suite on a Mac with Swift Command Line Tools."""

import argparse
from collections import Counter, defaultdict
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
XCTEST_COMMIT = "4361bfb6eeb33dfbc5281df88d61edb40dfc945b"
XCTEST_SHA256 = "eee98e7432f58182e41e81bf3371ac7b711a1e52c7eed56c4af4feb8a1656e2c"


def fetch_xctest(stage):
    archive = stage / "xctest.tar.gz"
    url = f"https://codeload.github.com/swiftlang/swift-corelibs-xctest/tar.gz/{XCTEST_COMMIT}"
    subprocess.run(["curl", "--fail", "--silent", "--show-error", "--proto", "=https",
                    "--max-time", "90", "--output", archive, url], check=True)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != XCTEST_SHA256:
        raise ValueError("The XCTest archive failed SHA-256 verification")
    subprocess.run(["tar", "-xzf", archive, "-C", stage], check=True)
    return sorted((stage / f"swift-corelibs-xctest-{XCTEST_COMMIT}" / "Sources/XCTest").rglob("*.swift"))


def swiftc(stage, *args):
    subprocess.run(["swiftc", "-swift-version", "5", *args], cwd=stage, check=True)


def build_library(stage, name, flags, sources):
    library = stage / f"lib{name}.dylib"
    swiftc(stage, "-parse-as-library", "-emit-library", "-emit-module", "-module-name", name,
           "-emit-module-path", stage / f"{name}.swiftmodule", "-Xlinker", "-install_name",
           "-Xlinker", library, *flags, *sources, "-o", library)


def discover(stage, sources):
    # Use the compiler's type information so new test files and multiline
    # declarations are discovered without maintaining a second test list.
    swiftc(stage, "-I", stage, "-parse-as-library", "-module-name", "PasteSlipCoreTests",
           "-emit-module", "-emit-symbol-graph", "-emit-symbol-graph-dir", stage,
           "-symbol-graph-minimum-access-level", "private", *sources)
    graph = json.loads((stage / "PasteSlipCoreTests.symbols.json").read_text())
    suite_ids = {link["source"] for link in graph["relationships"]
                 if link["kind"] == "inheritsFrom" and link.get("targetFallback") == "XCTest.XCTestCase"}
    suites = {".".join(s["pathComponents"]) for s in graph["symbols"] if s["identifier"]["precise"] in suite_ids}
    cases = defaultdict(list)
    for symbol in graph["symbols"]:
        path = symbol["pathComponents"]
        if symbol["kind"]["identifier"] != "swift.method" or not path[-1].startswith("test"):
            continue
        suite = ".".join(path[:-1])
        if suite not in suites or not re.fullmatch(r"test\w*\(\)", path[-1]):
            raise ValueError(f"Unsupported XCTest declaration: {'.'.join(path)}")
        name = path[-1][:-2]
        is_async = any(piece["spelling"] == "async" for piece in symbol["declarationFragments"])
        cases[suite].append((name, is_async))
    if not cases or set(cases) != suites:
        raise ValueError("Every XCTestCase must have discovered tests")
    return cases


def run_tests(stage):
    tests = sorted((ROOT / "Tests/PasteSlipCoreTests").rglob("*.swift"))
    build_library(stage, "XCTest", ["-D", "USE_FOUNDATION_FRAMEWORK"], fetch_xctest(stage))
    build_library(stage, "PasteSlipCore", ["-enable-testing"], sorted((ROOT / "Sources/PasteSlipCore").rglob("*.swift")))
    cases = discover(stage, tests)
    main = ["import AppKit", "import XCTest", "_ = NSApplication.shared",
            "NSApp.setActivationPolicy(.prohibited)", "NSApp.finishLaunching()", "XCTMain(["]
    expected = set()
    for suite, methods in sorted(cases.items()):
        main.append("testCase([")
        for method, is_async in sorted(methods):
            name = f"{suite}.{method}"
            expected.add(name)
            reference = f"asyncTest({name})" if is_async else name
            main.append(f'("{method}", {reference}),')
        main.append("]),")
    (stage / "main.swift").write_text("\n".join(main + ["])"]))
    binary = stage / "PasteSlipCoreTestRunner"
    swiftc(stage, "-I", stage, "-L", stage, "-lXCTest", "-lPasteSlipCore", *tests,
           stage / "main.swift", "-o", binary)
    test_tmp = stage / "fixtures"
    test_tmp.mkdir()
    result = subprocess.run([binary], cwd=stage, env={**os.environ, "TMPDIR": str(test_tmp)},
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    print(result.stdout, end="")
    records = re.findall(r"^Test Case '([^']+)' (passed|failed|skipped)\b", result.stdout, re.MULTILINE)
    counts = Counter(name for name, status in records)
    passed = {name for name, status in records if status == "passed"} & expected
    print(f"PasteSlipCoreTests: {len(passed)} passed, {len(expected - passed)} failed, {len(expected)} discovered")
    if counts != Counter(expected):
        raise ValueError("The XCTest log does not contain exactly one outcome per discovered test")
    return result.returncode or int(passed != expected)


def main():
    parser = argparse.ArgumentParser(description=__doc__ + " Fetches a checksum-pinned official XCTest source archive into a temporary directory.")
    parser.parse_args()
    if platform.system() != "Darwin":
        parser.error("PasteSlipCoreTests requires macOS and Swift Command Line Tools")
    with tempfile.TemporaryDirectory(prefix="pasteslip-core-tests-") as directory:
        return run_tests(Path(directory))


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"Core test runner failed: {error}")

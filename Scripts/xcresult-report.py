#!/usr/bin/env python3
"""Read .xcresult bundles through xcresulttool.

  xcresult-report.py failures <bundle>...
      Prints every failed test with its assertion message, then a count per
      bundle. CI runs it after a failed test step, because the step's log is
      tailed and the assertion was cut off every time.

  xcresult-report.py require-ran <bundle> <test>
      Exits 1 unless <test> (a function name such as testFoo, with or without
      the parentheses) ran to a pass or a fail in the bundle. CI runs it on
      the iOS 17.5 job for the StoreKit integration test, the only place
      that test executes from the command line (FB22237318), so a skip or a
      renamed test cannot drop the purchase coverage unnoticed.
"""
import json
import os
import subprocess
import sys


def read(kind, bundle):
    out = subprocess.run(
        ["xcrun", "xcresulttool", "get", "test-results", kind, "--path", bundle],
        capture_output=True, text=True, check=True,
    ).stdout
    return json.loads(out)


def failures(bundles):
    for bundle in bundles:
        if not os.path.isdir(bundle):
            print(f"{bundle}: no such bundle (the step before it failed before any test ran)")
            continue
        summary = read("summary", bundle)
        for failure in summary.get("testFailures", []):
            name = failure.get("testName") or failure.get("testIdentifierString") or json.dumps(failure)
            target = failure.get("targetName", "")
            text = (failure.get("failureText") or "").strip()
            print(f"FAILED {target} {name}")
            for line in text.splitlines():
                print(f"    {line}")
        print(
            f"{bundle}: {summary.get('failedTests', 0)} failed, {summary.get('passedTests', 0)} passed, "
            f"{summary.get('skippedTests', 0)} skipped, result {summary.get('result')}"
        )
    return 0


def test_cases(node, path, found):
    here = path + [node.get("name", "")]
    if node.get("nodeType") == "Test Case":
        found.append(("/".join(here), node.get("result")))
    for child in node.get("children", []):
        test_cases(child, here, found)


def require_ran(bundle, test):
    wanted = test if test.endswith("()") else test + "()"
    found = []
    for node in read("tests", bundle).get("testNodes", []):
        test_cases(node, [], found)
    matching = [(path, result) for path, result in found if path.endswith("/" + wanted)]
    if not matching:
        print(f"{wanted} is not in {bundle}: it did not run at all")
        return 1
    status = 0
    for path, result in matching:
        print(f"{path}: {result}")
        if result not in ("Passed", "Failed", "Expected Failure"):
            status = 1
    if status:
        print(f"{wanted} did not run to a result; a skip here means the StoreKit configuration never reached the simulator")
    return status


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "failures":
        sys.exit(failures(sys.argv[2:]))
    if len(sys.argv) == 4 and sys.argv[1] == "require-ran":
        sys.exit(require_ran(sys.argv[2], sys.argv[3]))
    print(__doc__)
    sys.exit(2)

#!/usr/bin/env python3
"""Release lint: the shipping-checklist checks a script can run for you.

Fails (exit 1) when a log line interpolates user-entered data with
`privacy: .public`. The unified log leaves the device in sysdiagnoses and
Console, and PRIVACY.md promises that names, notes and amounts never do.
Identifiers, error messages and configuration are fine in the clear.

Usage: Scripts/release-lint.py   (from anywhere in the repository)
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCES = [ROOT / "Monthlio", ROOT / "MonthlioWidget"]
# Model fields and locals that hold what the user typed or owes.
USER_DATA = re.compile(r"\b(name|notes|amount|previousAmount|monthlyIncome|cap|total|rateToBase)\b")
# `\(expression, privacy: .public)`, allowing one level of parentheses in the expression.
INTERPOLATION = re.compile(r"\\\(((?:[^()]|\([^()]*\))*?),\s*privacy:\s*\.public\)")


def main():
    failures = []
    for folder in SOURCES:
        for path in sorted(folder.rglob("*.swift")):
            for number, line in enumerate(path.read_text().splitlines(), 1):
                if "privacy: .public" not in line:
                    continue
                for match in INTERPOLATION.finditer(line):
                    expression = match.group(1)
                    if USER_DATA.search(expression):
                        failures.append(f"{path.relative_to(ROOT)}:{number}: \\({expression}, privacy: .public)")
    if failures:
        print("User data is written to the unified log in the clear:")
        for failure in failures:
            print("  " + failure)
        print("Drop `privacy: .public` (the value is then redacted) or log a count instead.")
        return 1
    print("release-lint: no user data is logged with privacy: .public")
    return 0


if __name__ == "__main__":
    sys.exit(main())

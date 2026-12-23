#!/usr/bin/env python3
"""Stop private things from entering this public repository.

Usage: python3 tools/repo/check_private.py

Looks at every tracked file:

1. File names: raw session logs, local state, credentials and signing files are
   refused. Made-up or anonymised *.jsonl samples are allowed in a folder named
   Fixtures, and their content is still checked.
2. Text: home folder paths, e-mail addresses, private keys and access tokens are
   refused. Placeholders such as /Users/you and name@example.com are fine.

Prints the place and the kind of problem, never the text itself, because CI logs
are public too. Exits 1 when anything is found.
"""

from __future__ import annotations

import fnmatch
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

FORBIDDEN_NAMES = {
    "session log": ["*.jsonl", "*.jsonl.zst", "*.log"],
    "local state": ["state.json", "*.sqlite", "*.sqlite3"],
    "credential or signing file": [
        ".env", ".env.*", "*.pem", "*.key", "*.p8", "*.p12", "*.cer",
        "*.mobileprovision", "*.provisionprofile",
    ],
}
ALLOWED_NAMES = {".env.example"}
FIXTURE_FOLDER = "Fixtures"

PLACEHOLDER_USERS = {"you", "me", "name", "username", "example", "shared"}
PUBLIC_MAIL_DOMAINS = {"example.com", "example.org", "users.noreply.github.com"}
PUBLIC_MAIL = {"noreply@anthropic.com", "noreply@github.com", "git@github.com"}

HOME_PATH = re.compile(r"/Users/([A-Za-z0-9._-]+)")
MAIL = re.compile(r"[A-Za-z0-9._%+-]+@([A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,})")
SECRETS = {
    "private key": re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----"),
    "GitHub token": re.compile(r"\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{50,})"),
    "API key": re.compile(r"\b(?:sk-[A-Za-z0-9_-]{32,}|AIza[0-9A-Za-z_-]{35})"),
}


def tracked_files() -> list[str]:
    out = subprocess.run(["git", "ls-files", "-z"], cwd=ROOT, check=True, capture_output=True).stdout
    return [name for name in out.decode("utf-8").split("\0") if name]


def name_problem(path: str) -> str | None:
    parts = path.split("/")
    name = parts[-1]
    if name in ALLOWED_NAMES:
        return None
    for kind, patterns in FORBIDDEN_NAMES.items():
        if any(fnmatch.fnmatch(name, pattern) for pattern in patterns):
            if name.endswith(".jsonl") and FIXTURE_FOLDER in parts[:-1]:
                return None
            return kind
    return None


def line_problems(line: str) -> list[str]:
    found = []
    if any(user.lower() not in PLACEHOLDER_USERS for user in HOME_PATH.findall(line)):
        found.append("home folder path")
    for match in MAIL.finditer(line):
        if match.group(0).lower() not in PUBLIC_MAIL and match.group(1).lower() not in PUBLIC_MAIL_DOMAINS:
            found.append("e-mail address")
            break
    found += [kind for kind, pattern in SECRETS.items() if pattern.search(line)]
    return found


def main() -> int:
    files = tracked_files()
    problems = []
    for path in files:
        kind = name_problem(path)
        if kind:
            problems.append(f"{path}: {kind} must not be committed")
            continue
        try:
            text = (ROOT / path).read_text(encoding="utf-8")
        except (UnicodeDecodeError, FileNotFoundError, IsADirectoryError):
            continue  # images and other binaries, files deleted but not yet committed
        for number, line in enumerate(text.splitlines(), 1):
            problems += [f"{path}:{number}: {what}" for what in line_problems(line)]
    for problem in problems:
        print(problem)
    print(f"{len(files)} tracked files checked, {len(problems)} problem(s)")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())

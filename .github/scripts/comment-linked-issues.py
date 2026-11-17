#!/usr/bin/env python3
"""Comment on issues a merged pull request closes. Does not close them itself."""

import os
import re
import subprocess
import sys

KEYWORD = re.compile(
    r"(?i)(?<!not )\b(?:fix(?:es|ed)?|close(?:s|d)?|resolve(?:s|d)?):?\s+"
    r"(#\d+(?:\s*(?:,|and)\s*#\d+)*)"
)
NUMBER = re.compile(r"#(\d+)")


def linked_issue_numbers(body: str) -> list[int]:
    numbers: list[int] = []
    for match in KEYWORD.finditer(body or ""):
        for number in NUMBER.findall(match.group(1)):
            value = int(number)
            if value not in numbers:
                numbers.append(value)
    return numbers


def main() -> None:
    numbers = linked_issue_numbers(os.environ.get("PR_BODY") or "")
    pr_url = os.environ["PR_URL"]
    repo = os.environ["GH_REPO"]
    failures: list[str] = []
    for number in numbers:
        try:
            if issue_state(repo, number) != "closed":
                continue
            if already_commented(repo, number, pr_url):
                continue
            subprocess.run(
                ["gh", "issue", "comment", str(number), "--body", f"Closed by {pr_url}."],
                check=True,
            )
        except subprocess.CalledProcessError as error:
            failures.append(f"#{number} exited {error.returncode}")
        except RuntimeError as error:
            failures.append(f"#{number}: {error}")
    if failures:
        print("\n".join(failures), file=sys.stderr)
        sys.exit(1)


def issue_state(repo: str, number: int) -> str:
    result = subprocess.run(
        ["gh", "api", f"repos/{repo}/issues/{number}", "--jq", ".state"],
        check=False,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        raise RuntimeError(result.stderr.strip() or "issue lookup failed")
    return result.stdout.strip()


def already_commented(repo: str, number: int, pr_url: str) -> bool:
    result = subprocess.run(
        ["gh", "api", "--paginate", f"repos/{repo}/issues/{number}/comments", "--jq", ".[].body"],
        check=False,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        raise RuntimeError(result.stderr.strip() or "comment lookup failed")
    return pr_url in result.stdout


if __name__ == "__main__":
    main()

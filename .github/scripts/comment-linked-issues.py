#!/usr/bin/env python3
"""Comment on issues a merged pull request closes. Does not close them itself."""

import os
import re
import subprocess

def main() -> None:
    text = (os.environ.get("PR_TITLE") or "") + "\n" + (os.environ.get("PR_BODY") or "")
    pattern = re.compile(r"(?i)\b(?:fix(?:es|ed)?|close(?:s|d)?|resolve(?:s|d)?)\s+#(\d+)")
    numbers = sorted({int(number) for number in pattern.findall(text)})
    pr_url = os.environ["PR_URL"]
    for number in numbers:
        subprocess.run(
            ["gh", "issue", "comment", str(number), "--body", f"Closed by {pr_url}."],
            check=True,
        )

if __name__ == "__main__":
    main()

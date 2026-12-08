# Security policy

Please don't open a public issue for a vulnerability. Report it privately through GitHub's
[private vulnerability reporting](../../security/advisories/new) for this repository.

Include what you found, how to reproduce it, and the impact you expect. You'll get a reply
within a few days. This is a personal project, so there is no bug bounty.

Only the latest commit on `main` is supported.

## What counts

Pome runs locally as `pm`, opens no listening network port, and handles no Apple password. These are in scope:

- A call that gets past the `read-only` / `read-write` / `full` mode gate, or past a `scope.json` allowlist.
- Tool input that reaches a shell command or AppleScript source (inputs are meant to be data, never code).
- Private app data leaking into the retry journal, logs, or error text in a way the docs don't describe.

These are known and documented, so they are not vulnerabilities: the binary is ad-hoc signed and not notarized ([docs/SIGNING.md](docs/SIGNING.md)), and macOS privacy permissions are granted by the user ([docs/SETUP.md](docs/SETUP.md)). See [docs/PRIVACY.md](docs/PRIVACY.md) for what stays on the Mac.

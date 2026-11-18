# Contributing

Feature pull requests target `staging`. Promotion from `staging` to `main` is a separate pull request, opened after a green hosted live run on that `staging` commit.

## Branches

- `main` is the release branch. Do not open ordinary feature pull requests against it.
- `staging` is the integration branch. Open feature work against `staging`.
- The pull request that introduces this flow targets `main`, because `staging` did not exist yet. Later feature work does not.

A merge into `staging` does not close GitHub issues. Put `Fixes` or `Closes` lines in the promotion pull request that merges `staging` into `main`.

## Checks

Pull requests into `staging` and `main` run the cheap check in `.github/workflows/pr-check.yml`:

- On `ubuntu-latest`, the Python harness self-check. The Swift package imports EventKit, MapKit, Contacts, and AppKit, so it does not build on Linux.
- On the GitHub-hosted `macos-15` runner, a minimal `swift test` and `swift run pm --self-test`. That job does not seed TCC, open Apple apps, or install the local skill.

## Live acceptance

`.github/workflows/live-acceptance.yml` is the hosted suite. It runs on `workflow_dispatch` and on a nightly schedule. The schedule is defined on `main`, because GitHub only schedules the default branch, and the job checks out `staging`. It starts a hosted Mac only when `staging` contains `scripts/ci/live_acceptance.py` and the latest `pome/live-acceptance` commit status on `staging`'s head is not `success`. There is no `pull_request` trigger.

The job uses `runs-on: macos-15` only. Do not point it at the self-hosted Mac. Will approved GitHub-hosted macOS runners for this repository.

After the pull request that adds the suite merges to `main`, fast-forward `staging` to `main` once. Until that sync, `staging` does not contain the suite and the nightly job skips with `staging_has_no_live_suite`.

Fixtures are prefixed `pome-ci-<run_id>-`, the journal is a temporary `POME_STATE_DIR`, and the job deletes those fixtures before it exits. Mail, when an account can be scripted, talks only to GreenMail on `127.0.0.1`. If Mail account creation cannot be scripted, that group is annotated and skipped. The job does not use a real account or inbox. Notes shortcut conversion (#24) stays manual. iCloud sync is not tested.

`python3 scripts/ci/live_acceptance.py self-check` checks the harness without touching a Mac. The TCC helpers remain in `scripts/ci/live_spike.py`.

## Promotion

Open the `staging` to `main` pull request only after `pome/live-acceptance` is green on the `staging` head you are promoting. That is the live evidence for the commits that will become the release.

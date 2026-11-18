# Validation record — October 2, 2026

This file is the October record. Mail was not in that catalog. Live Mail checks are in [MAIL-ACCEPTANCE.md](MAIL-ACCEPTANCE.md), and they were not run for this record.

Pome 0.2.0 uses the `pm` Swift command to build, check, and call tools. Run from the checkout:

```sh
./scripts/build.sh
swift test
"$HOME/.local/bin/pm" doctor
```

`./scripts/build.sh` installs `"$HOME/.local/bin/pm"` and refreshes the local Codex skill, backing up any previous version outside skill discovery. `./scripts/install-skill.sh` refreshes that skill separately or accepts an absolute `--destination` for another local client. Installation accesses no Apple app contents and leaves existing MCP configuration unchanged. The binary is ad-hoc signed for this Mac. It is not notarized, and copying it to another Mac is outside this setup. [SIGNING.md](SIGNING.md) records the signing options and the macOS 26 reports; those options were not run for this record. Give Grok Bot `skills/pome/SKILL.md` when that chat can run commands on this Mac; see [GROK.md](GROK.md) for saving a private skill.

## Pome rename verification — version 0.2.0

The package, `PomeCore` module, `pm` executable, MCP server identity, system tools, environment variables, signing identity, and agent skill were renamed together. The installed command resolves as `pm` on this Mac. The previous executable was retired; the previous bundled skill was archived outside discovery. No compatibility aliases or legacy configuration fallbacks are provided.

| Check | Result |
| --- | --- |
| Swift package tests | 63 passed: 48 Core and 15 Notes, including configuration precedence, default Pome state paths, and MCP identity/discovery |
| Installed native self-test | 56 checks passed without app-content access or permission prompts |
| Release build and signature | Build passed; installed `pm` matched `bin/pm`; signature verified as `local.pome.cli` |
| Installed CLI and skill | The bundled skill's `scripts/pm` launcher ran outside the checkout; all 36 canonical schemas returned; old tool names rejected; numeric and NUL validation and mutation previews passed |
| Installed MCP | Reported `pome` version `0.2.0`; schema discovery, preview, unknown-tool error, and recovery after an oversized 4 MiB line passed |
| Skill installer | Fresh install, retirement of recognized old instructions, backups, repeated install, unrelated-skill preservation, rollback, concurrency, locks, and launcher argument handling passed in temporary fixtures |
| Authorization status | Status-only `pm doctor` reported full Calendar and Reminders access and `~/Library/Application Support/pome`; no new consent prompts were requested |

Generated tool references and the client configuration example now use Pome. These checks did not read or change personal app contents, establish Notes Automation access, or exercise live Dots/Grok workflows or another device's iCloud sync.

## Documentation audit

All local Markdown destinations resolved. The installed command's 36 tool schemas and regenerated reference files matched `examples/tools.json` and `docs/TOOLS.md`. The refreshed installed skill matched `skills/pome/`. Calendar invitation edit restrictions, unsupported folder moves, and the distinct Notes payload and MCP input limits were clarified. Earlier names remain only in explicitly historical records and installer cleanup code.

The cited OpenAI and x.ai guides were checked. Grok instructions now distinguish Codex `$pome`, Grok Build `/pome`, and saving a private Bot skill. The MCP JSON example uses an explicit username placeholder. These documentation checks did not exercise live clients or Apple app contents.

## Earlier macpc Swift repair verification — version 0.1.2

Before the Pome rename, the macpc release binary and local Codex apple-icloud skill were rebuilt and installed on this Mac after the review fixes. The previous installed skill was preserved under `~/.codex/skill-backups/macpc`.

| Check | Result |
| --- | --- |
| Swift package tests | 58 passed: 43 Core and 15 Notes, including NUL request ID rejection, journal preservation, and shared numeric decoding |
| Native self-test | 56 checks passed in the installed binary; no personal data access or permission requests |
| Release installation | Release build passed; installed binary and repository `bin/macpc` matched; ad hoc signature verified with the existing identifier |
| Installed skill | Structure validator passed; its launcher returned all 36 tool schemas while running outside the checkout |
| Skill installer | Fresh install, backup, repeated refresh, path validation, custom binary/argument forwarding, missing binary, failed-publication rollback, concurrent-install rejection without nesting, and stale-lock preservation passed in temporary fixtures |
| Installed CLI | Fractional priority and NUL request IDs rejected; fractional alarm offsets preserved in dry runs; no journal directory created |
| Installed MCP | Initialization, all 36 tool schemas, mutation preview, unknown-tool protocol error, NUL rejection, and recovery after a 4 MiB oversized line passed |
| Apple permission status | Status-only `doctor` reported full Calendar and Reminders access before and after installation; Notes Automation was not exercised |

These checks used synthetic arguments, temporary state paths, static AppleScript compilation, and authorization status. They did not read or change personal Calendar, Reminders, or Notes contents. They do not establish live Dots or Grok execution, Notes Automation, or iCloud propagation.

## Earlier Python and helper checks

The table below is the record for the earlier Python CLI and separate EventKit helper, checked on this Mac the same day. Permission status for an older helper does not automatically apply after the binary is replaced. For the current release, run `doctor` and, if needed, `request-access` through `"$HOME/.local/bin/pm"`.

Live app-content operations and end-to-end workflow acceptance remain separate from both the historical checks and a successful build.

| Check | Result |
| --- | --- |
| Swift release build | Passed without compiler warnings, for the helper built that day |
| Native self-test | 56 checks passed; no personal data access or permission requests by the tests |
| Python CLI, Notes, and MCP tests | Historical: 41 tests passed with ResourceWarning treated as an error, including 12 permission-flow regressions |
| Notes AppleScript | `osacompile` passed; pure Foundation JSON/HTML fixtures executed without Notes Apple Events |
| Native signing | Ad hoc signature verified on that helper; privacy usage strings were embedded in `__TEXT,__info_plist` |
| Catalog/backend contract | 36 tool names verified against that adapter |
| Actual stdio process | Initialization, tool discovery, mutation preview, parse errors, and CLI exit behavior passed for that server |
| Skill | Historical structure check passed. The old launcher resolved the checkout. The later macpc skill was the single paste-ready `SKILL.md` and called `"$HOME/.local/bin/macpc"` |
| Skill installation | Historical install under that account's `~/.codex/skills/apple-icloud`, with the previous copy preserved outside discovery. The later macpc installer refreshed `${CODEX_HOME:-$HOME/.codex}/skills/apple-icloud`; that verification was separate from this Python-era record |
| Existing Apple MCP registrations | Separate registrations preserved; no client configuration changed |

The independent skill review exercised a realistic multi-app request using synthetic IDs and dry runs. It led to fixes for permission-error retries, unknown write outcomes, Notes rich-content guards, recurrence schema details, and extreme numeric input.

## Initial permission attempt

An explicit Calendar and Reminders permission setup was attempted after that build. It did not finish within the 120-second timeout. A subsequent status-only check still reported `not_determined` for both domains. This is the historical result of that attempt; the setup operation changed no app contents.

## Permission follow-up — October 2, 2026

The user reported that permission setup through Dots first granted Calendar access, and rerunning the setup granted Reminders access. A subsequent read-only `doctor` check on this Mac reported `full_access` for both Calendar and Reminders. That check read authorization status, not personal app contents. It described the process that was checked then, not a later ad-hoc `macpc` binary.

The Python runtime at that point requested each domain with a separate helper process, skipped domains that already had full access, gave Settings advice for denied or restricted domains, and continued to the other domain after a failure. Status polling treated authorization saved by macOS as authoritative when a request callback stalled. Those regressions used synthetic status responses. They did not verify a new Calendar-plus-Reminders consent sequence on a fresh macOS permission state. The successful Dots setup is user-reported; the two-domain authorization status was observed locally for that helper.

An ordinary Python fixture that consumed stdin and stalled was used to check that saved authorization ended the wait and the child process was reaped. It sent no Apple Events and made no EventKit requests.

## Workflow acceptance still pending

Notes Automation access was not requested or verified. No personal Calendar, Reminders, or Notes contents were read or changed in these checks. Live CRUD, notification delivery, Notes title behavior, provider recurrence persistence, Dots or Grok app-content workflows, and iCloud propagation to another device remain unverified. The Dots permission-setup report does not establish those operations.

Read [DOTS.md](DOTS.md) for a concrete connected-Mac prompt, [GROK.md](GROK.md) for Grok Build versus Grok Bot, and [CAPABILITIES.md](CAPABILITIES.md) for the public API limits. A successful build does not establish every native app feature.

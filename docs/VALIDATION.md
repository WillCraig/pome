# Validation record — October 2, 2026

The current way to build, check, and call tools is the Swift command:

```sh
cd /Users/willy/Developer/macpc
./scripts/build.sh
swift test
/Users/willy/.local/bin/macpc doctor
```

`./scripts/build.sh` installs `/Users/willy/.local/bin/macpc`. That binary is ad-hoc signed for this Mac. It is not notarized, and copying it to another Mac is outside this setup. There is no skill installer. Paste `skills/apple-icloud/SKILL.md` into Grok Bot when that chat can run commands on this Mac.

The table below is the record for the earlier Python CLI and separate EventKit helper, checked on this Mac the same day. It is not a pass record for `swift test` or for the newly installed binary. Permission status for the old helper does not automatically apply after the binary is replaced. Run `doctor` and, if needed, `request-access` for `/Users/willy/.local/bin/macpc`.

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
| Skill | Historical structure check passed. The old launcher resolved the checkout. The current skill is the single paste-ready `SKILL.md` and calls `/Users/willy/.local/bin/macpc` |
| Skill installation | Historical install at `/Users/willy/.codex/skills/apple-icloud`, with the previous copy preserved outside discovery. There is no installer now |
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

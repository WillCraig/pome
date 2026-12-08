# Signing and notarization

This note is research for a later release decision. It does not notarize Pome, and it does not change `./scripts/build.sh` to sign with a Developer ID. No `notarytool` submission was made from this checkout. Where a claim comes from another project, that project is named and the claim is not treated as a measurement of this binary.

The version is computed from git at build time (`VERSION` plus `scripts/version.ts`) and stamped into `CFBundleShortVersionString` in `native/Info.plist`; the checked-in file holds fake fallbacks. There is no GitHub Release attached to a version.

## What this checkout does

`./scripts/build.sh` ad-hoc signs the release binary:

```sh
/usr/bin/codesign --force --sign - --identifier local.pome.cli <staged-binary>
/usr/bin/codesign --verify --strict <staged-binary>
```

`--sign -` is an ad-hoc signature. The identifier is `local.pome.cli`, the same string as `CFBundleIdentifier`. The script does not pass `--options runtime`, an entitlements file, a Developer ID, or a timestamp. It then copies that binary to `"$HOME/.local/bin/pm"`. [INSTALL.md](INSTALL.md) is the path for the Mac that runs the script. Copying that ad-hoc binary to a different Mac is outside the setup.

Privacy usage strings for Calendars, Reminders, Contacts, and Notes and Mail Apple Events are embedded from `native/Info.plist` at link time. There is one `NSAppleEventsUsageDescription`. It names Notes and Mail and says Mail access is for finding, reading, and filing messages, saving drafts, and sending a message or moving one to Trash only when you ask in full mode. There is no location usage string and no mail-password string.

## Options

| Option | What it is | Fits Pome today? |
| --- | --- | --- |
| Ad-hoc (`codesign --sign -`) | A signature with no certificate. Identity is local to the machine that signed it. | This is what `build.sh` does. It is the path for building on the Mac that will run `pm`. |
| Apple Development certificate | A development identity tied to a team and, typically, registered devices. | Not a way to hand a binary to an arbitrary Mac. Not configured here. |
| Developer ID Application | The certificate Apple documents for software distributed outside the Mac App Store. | The distribution option if a binary is going to Macs that did not build it. Not configured here. |
| Mac App Store | Apple's store signing and review. | Pome is a command-line tool with no GUI. This note does not propose a store listing. |

Apple's notarization document says that software built after June 1, 2019 and distributed with Developer ID must be notarized, starting with the Gatekeeper behavior in macOS 10.15. The same document says notarization is an automated check, not App Review, and it lists the ticket requirements: a Developer ID certificate (not ad-hoc, not Apple Development, not a Mac App Store distribution certificate), the Hardened Runtime, a secure timestamp, no `com.apple.security.get-task-allow` entitlement set to true, and a link against the macOS 10.9 SDK or later. Source: [Notarizing macOS software before distribution](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). That page describes Apple's rules for Developer ID distribution. It does not mention EventKit, and it does not say what an ad-hoc command-line tool does on macOS 26.

Stapling a notarization ticket onto a raw Mach-O is a separate step (`xcrun stapler staple`). Apple's document describes stapling so Gatekeeper can check the ticket offline. This repository has not tried stapler on `pm`.

## macOS 26 reports, from other projects

[Issue #27](https://github.com/WillCraig/pome/issues/27) points at [che-ical-mcp](https://github.com/PsychQuant/che-ical-mcp) for a macOS 26 signing caveat: binaries that are only ad-hoc signed reportedly cannot trigger Calendar and Reminders permission prompts, so a distributed build needs Developer ID signing and notarization. The notes below are that project's own write-ups, read for this document. They were not reproduced on a Pome binary.

**v1.7.1 release note.** The release text says this is the first signed and notarized build of that project, that macOS 26 requires it, and that ad-hoc signed binaries can no longer trigger Calendar / Reminders TCC permission dialogs. The same note shows the author's checks on macOS 26.4.1: `codesign` reported `Authority=Developer ID Application`, `flags=0x10000(runtime)`, and a team identifier; `spctl -a -vvv -t install` reported `accepted` and `source=Notarized Developer ID`; a `--setup` command then reported Calendar and Reminders granted. It also says the entitlements plist shipped there was an empty entitlements dictionary, that hardened runtime was what that author believed macOS 26 required for TCC, that stapler was skipped because a raw Mach-O did not accept `xcrun stapler staple`, and that Gatekeeper would online-check notarization on first launch. Source: [v1.7.1 — macOS 26 TCC compatibility](https://github.com/PsychQuant/che-ical-mcp/releases/tag/v1.7.1).

**A later correction from the same project.** Pull request 156 says long-lived installs that had been upgraded in place since the ad-hoc era hit a silent Calendar denial on macOS 26.5: the TCC row stayed pinned to older cdhashes, and the OS refused a healing re-prompt because the hardened-runtime binary shipped no entitlements. That change adds `com.apple.security.personal-information.calendars` and `com.apple.security.personal-information.reminders`, and it describes the empty-entitlements choice as something that held on 26.4.1 and then stopped being enough. Source: [che-ical-mcp pull request 156](https://github.com/PsychQuant/che-ical-mcp/pull/156). So that project's own account of "what macOS 26 requires" changed between the 26.4.1 note and the 26.5 note. Both are reports, not a Pome test.

**A second, separate prompt problem.** Issue 163 on the same project says `requestFullAccessToEvents()` from a bare command-line process, with no foreground `NSApplication`, returned without presenting a Calendar dialog on macOS 14 and macOS 26, while Reminders sometimes still prompted. The write-up ties the stricter entitlement enforcement to the point where the binary became signed with the hardened runtime, and it says the dialog started appearing after `--setup` ran inside a foreground `NSApplication`. The author also says the dialog frame itself was not screen-recorded; the recorded proof was a later granted state. Source: [che-ical-mcp issue 163](https://github.com/PsychQuant/che-ical-mcp/issues/163).

**Identity across rebuilds.** That project's bundle readme says TCC entries for its notarized Developer ID binary are keyed by a designated requirement, and that a grant survived several binary replacements as long as the signing identity stayed stable. It explicitly says an earlier cdhash explanation was disproved by a smoke test. Source: [che-ical-mcp mcpb/README.md](https://github.com/PsychQuant/che-ical-mcp/blob/main/mcpb/README.md). Pome's ad-hoc signature has no Developer ID designated requirement. Replacing `"$HOME/.local/bin/pm"` can change the identity macOS associates with Calendar and Reminders permission. `doctor` is the status check after a rebuild. This repository has not measured whether an ad-hoc cdhash change drops a grant; the setup docs already tell you not to assume an older grant still applies.

None of these sources are Apple documentation of an EventKit rule. Apple's public notarization page, cited above, does not state the TCC prompt behavior. Pome has not run an ad-hoc `pm request-access` on macOS 26, and it has not run a Developer ID build.

## What Pome's permission prompt does today

Calendar and Reminders prompts are requested from a child copy of the same binary so one stalled system dialog does not block the other domain (`Sources/pm/ProductionBackend.swift`). That child is not an `NSApplication` with a regular activation policy. Whether macOS 26 will present EventKit dialogs for this ad-hoc child was not tested here. Notes is a different grant: the first Notes command can ask for Automation permission for the process that launched `pm`. Maps does not request location.

## If a notarized build is wanted later

This is a checklist for the owner, not a script this repository runs. Do not commit a certificate, a password, an App Store Connect API key, or a notarization log that contains one.

1. Enroll in the Apple Developer Program and create a Developer ID Application certificate. Confirm the certificate type before any submission. Apple's page says not to submit an ad-hoc, Apple Development, or Mac App Store distribution signature.
2. Decide the entitlements from a current reading of the macOS version you are signing for. The other project's 26.4.1 note used an empty entitlements file; its later 26.5 note added the two personal-information entitlements. Those are not interchangeable claims. Pome does not ship an entitlements file today.
3. Sign with Developer ID, the hardened runtime, and a secure timestamp. A shape Apple documents, with the identity still to be filled in, is `codesign --force --options runtime --timestamp --sign "Developer ID Application: NAME (TEAMID)"`. That command was not run here.
4. Submit with `xcrun notarytool submit` and, if stapler accepts the file, staple the ticket. The other project reported that stapler rejected a raw Mach-O. Check the actual `pm` file if you get that far; do not assume their result.
5. Check `codesign -dv --verbose=2` and `spctl -a -vvv -t install` on the signed file. Then, on a Mac that has not already granted this identity, run `pm request-access` and record whether a prompt appears. A grant that already exists does not prove the prompt.
6. Rebuilds that keep the same Developer ID can be checked against the designated-requirement note above. Record `doctor` before and after a replacement. Do not describe a local grant as iCloud delivery.

Until that work is done, the supported install remains: clone this repository on the Mac that will use Pome, and run `./scripts/build.sh` there.

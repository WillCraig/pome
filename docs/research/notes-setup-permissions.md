# Notes setup, Shortcuts, and permission prompts

Investigation of the checklist / rich-text route in [notes-rich-text.md](notes-rich-text.md), for the install the owner wants to stay small. The session below did not change product code, create a note, or request a permission prompt. A later change accepted the opt-in described at the end of section 5.

## Decision

Default Notes setup stays one Automation prompt: the first Notes command may ask the host that launched `pm` for permission to control Notes. `doctor` reports `notes_automation: not_tested` and does not send a Notes Apple Event.

Native circles are optional. `pm setup notes-shortcut` writes the bundled unsigned shortcut `Pome Notes Checklists` and opens Shortcuts.app once so the owner can click Add. `doctor` then runs `shortcuts list` and reports `notes_shortcut`. It does not create the shortcut. Later conversion uses `shortcuts run` and does not open the Shortcuts window. Without the shortcut, writes keep `[ ]` / `[x]` placeholder lines. Full Disk Access and `NoteStore.sqlite` stay out of setup. See [SETUP.md](../SETUP.md).

Shipped behavior is described canonically in [NOTES-CAPABILITIES.md](../NOTES-CAPABILITIES.md): placeholder HTML write, optional shortcut, note-id lookup with `note_not_found`. This note records the setup investigation behind it.

Checked on this Mac on 11 October 2026: macOS 27.0.1 (build 26A434). Evidence is labeled:

- **Documented by Apple.** A public Apple page, or the scripting dictionary shipped in an Apple app.
- **Apple-shipped on this Mac.** A file or signature read from this system. A flag in that file is not a live success.
- **Observed here.** A read-only command this session actually ran.
- **Unverified.** A plausible next step that this session did not run, because running it could open apps or raise a prompt.

## 1. What the App Intents route actually requires

Pome's shipped Notes path does not use Shortcuts. `ProductionBackend` writes a compiled script and runs `/usr/bin/osascript`. The script's `tell application "Notes"` sends an Apple Event. That is the whole mechanism for today's tools.

Native checklists and "Interpret as Markdown" are not in `Notes.sdef`. They exist as App Intents inside Notes. On this Mac, `/System/Applications/Notes.app/Contents/Resources/Metadata.appintents/extract.actionsdata` (world-readable UTF-8, read here) has two different create actions:

| Action | Shortcuts title | Discoverable | `openAppWhenRun` | Markdown parameter |
| --- | --- | --- | --- | --- |
| `CreateNoteLinkAction` (`Notes.CreateNoteIntent`) | Create Note | yes | false | `interpretAsMarkdown` |
| `CreateNoteIntent` (`Notes._CreateNoteIntent`) | Create Note | no | false | none |

The markdown parameter's own description in that file is: "When enabled, the contents are parsed as Markdown and rendered with formatting (headings, lists, code blocks, etc.)." Append to Note has the same parameter. Append Checklist Item, Set Checklist Items Checked, and Add Table to Note are separate actions, also with `openAppWhenRun` false. Set Paragraph Style, Apply Formatting, Emphasis, and Replace Selected Text have `openAppWhenRun` true. Create Note's `requiredCapabilities` in this file is empty. Nothing in that record ties the markdown parameter to Apple Intelligence.

There is no public command that runs one of those actions by itself. `/usr/bin/shortcuts help` on this Mac lists only `run`, `list`, `view`, and `sign`. `run` takes a shortcut name or identifier from the user's library. It does not take an action name. Apple's command-line guide says the same, and says to create or edit a shortcut in the Shortcuts app: [Run shortcuts from the command line](https://support.apple.com/guide/shortcuts-mac/run-shortcuts-from-the-command-line-apd455c82f02/mac).

So the intent route is a user shortcut that already contains Create Note (with Interpret as Markdown) and, if needed, Append Checklist Item. Two Apple-supported ways then run that shortcut:

1. **`/usr/bin/shortcuts run "Name"`.** The binary links `VoiceShortcutClient` and `WorkflowKit`. [WWDC21: Meet Shortcuts for macOS](https://developer.apple.com/videos/play/wwdc2021/10232/) describes this CLI as the way a shell script runs a shortcut by name. Apple's guide says a command-line run is the same as a run in the Shortcuts app, and that an alert or an "ask for input" action pauses the process until a person answers.
2. **Apple Events to Shortcuts Events.** The dictionary at `/System/Library/CoreServices/Shortcuts Events.app/Contents/Resources/Shortcuts.sdef` defines `run` and says: "To run a shortcut in the background, without opening the Shortcuts app, tell 'Shortcuts Events' instead of 'Shortcuts'." The same dictionary is in Shortcuts.app. Shortcuts Events is `com.apple.shortcuts.events`, and its Info.plist sets `LSUIElement` true, so it is a background app. Telling **Shortcuts** (the GUI app, `com.apple.shortcuts`) is the variant that opens the window.

Import is a third, separate step, and it is manual. `shortcuts help` has no import subcommand. [Import shortcuts on Mac](https://support.apple.com/guide/shortcuts-mac/import-shortcuts-apd02bffbaac/mac) says a person double-clicks a `.shortcut` file, or drags it onto Shortcuts. That opens Shortcuts.app. [Signing](https://support.apple.com/guide/shortcuts-mac/run-shortcuts-from-the-command-line-apd455c82f02/mac) with `--mode anyone` sends a copy to Apple. This session did not sign or import anything.

`shortcuts://run-shortcut?name=…` is the URL scheme Apple tells you not to prefer for command-line use. Opening that URL brings up the Shortcuts app. Not used here.

Notes also ships three auto shortcuts in the same metadata file: New Note (`CreateNoteLinkAction`), Open Note, and Quick Note. Those are phrase shortcuts for Spotlight and Siri. They are not a parameter API, and they do not expose Interpret as Markdown to `pm`.

### Which process does the work

| Step | Process | Why it is involved |
| --- | --- | --- |
| Today's notes tools | `pm` → `/usr/bin/osascript` → Notes (`com.apple.Notes`) | Apple Event. A `tell` that needs a reply launches Notes if it is not running, hidden, unless the script `activate`s it. [tell Statements](https://developer.apple.com/library/archive/documentation/AppleScript/Conceptual/AppleScriptLangGuide/reference/ASLR_control_statements.html). |
| List or run a saved shortcut | `/usr/bin/shortcuts` → Voice Shortcuts client (`siriactionsd` was already running) | Documented CLI. `shortcuts list` in this session did not change the start time of Shortcuts.app. |
| Run from AppleScript | `osascript` → Shortcuts Events, or → Shortcuts.app | Dictionary text above. The GUI target opens Shortcuts. |
| Perform a Notes action inside a shortcut | Shortcuts / `siriactionsd`, and likely `linkd` | The actions are `*LinkAction` types. `/usr/libexec/linkd` (`com.apple.linkd`) links AppIntents.framework and publishes Mach services whose names include `autoShortcut` and `cliSupport`. That private CLI was not called. |
| `linkd` during an ordinary Notes script | already running | Its LaunchAgent has been up since 1 October 2026, before the rich-text session. The 8 October note records `linkd` waiting on Notes' Apple Event queue. That is system App Intents traffic into Notes, not a Pome shortcut runner. |

`openAppWhenRun: false` is Apple's switch for "do not bring the app forward when this intent runs" ([`openAppWhenRun`](https://developer.apple.com/documentation/appintents/appintent/openappwhenrun)). It is set on the create, append, checklist, and table actions in this build. It does not promise that Notes stays unlaunched, and it was not confirmed by running an intent.

### What was already open on this Mac

These start times were read with `ps`. This session did not start them. `shortcuts list` did not move Shortcuts.app off the 9 October start time.

| Process | Started | Role |
| --- | --- | --- |
| `linkd` | 1 October | Always-on App Intents agent. Not a Pome install step. |
| Shortcuts Events | 8 October 12:11 | Background runner. Same morning as the rich-text AppleScript session, which then launched Notes. |
| Notes | 8 October 12:12 | Matches that session's `open -a Notes`. |
| `siriactionsd`, ShortcutsViewService | 8 October 16:08 | Voice Shortcuts daemon, and the shortcut editor service. |
| Shortcuts.app | 9 October 15:58 | The visible Shortcuts app. Launch Services logged a check-in for `com.apple.shortcuts` at 15:58:53. The log lines retrieved do not name the parent process. **Unverified** which tool or click opened it. |

`shortcuts list` returned 9 shortcuts and `shortcuts list --folders` returned one folder name, "Starter Shortcuts". No shortcut name contained `pome` or `checklist`. Names are not copied here. Both commands exited 0 and did not raise a dialog in this session.

## 2. Prompts each route can raise

Apple's user guide: the first time an app automates another app, a dialog offers Allow or Don't Allow, and the decision is listed per app under **System Settings → Privacy & Security → Automation**. [Allow apps to automate and control other apps](https://support.apple.com/guide/mac-help/mchl108e1718/mac), [Allow apps to control other apps](https://support.apple.com/guide/mac-help/allow-apps-to-control-other-apps-on-mac-mchl07817563/mac). Accessibility is a different switch and a different dialog ([Allow accessibility apps](https://support.apple.com/guide/mac-help/allow-accessibility-apps-to-access-your-mac-mh43185/mac)). Full Disk Access is a different category again. This session could not read a per-user TCC database: `~/Library/Application Support/com.apple.TCC` does not exist here, and `tccutil` only documents `reset` (`man tccutil`). Doctor cannot see an Automation grant without sending an Apple Event or reading that database.

The dialog names the **controlling app**, the one Automation settings will list. This session did not raise a dialog, so the exact title macOS would show for a `pm` child was not observed. What is known about the candidates:

| If the command is started by | Identity observed here | Grant sticks? |
| --- | --- | --- |
| Terminal | `com.apple.Terminal`, Apple-signed | Yes, for Terminal → that target. A later Grok or agent run is a different controlling app. `docs/SETUP.md` already says this. |
| Grok Bot | `/Applications/Grok Bot.app`, bundle `com.anysphere.sand`, team `DCNK4UB866`, and the signature includes the `com.apple.security.automation.apple-events` entitlement key | A grant to this bundle is the stable one for Bot-driven runs. Not re-prompted here. |
| Cursor IDE | `/Applications/Cursor.app`, `com.todesktop.230313mzl4w4u92`, team `VDXQ22DGB9` | Same shape as Grok Bot: one grant for Cursor, if Cursor is the app that sends the event. This session did not open Cursor. |
| This worker | Parent of the shell is an **unsigned shell script**, `cursor-agent`, whose parent is launchd | A poor TCC subject. A prompt for this script would be a new row, and a replaced worker binary can be a new row again. **Unverified** in a live dialog. No Apple Event was sent, so no grant was created for it. |
| `pm` itself | Installed binary is ad-hoc (`Signature=adhoc`), identifier `local.pome.cli`, embedded Info.plist (the Notes usage string is in the binary), **no entitlements**. `codesign -d -r-` shows a designated requirement of the cdhash only | Calendar and Reminders are EventKit calls inside `pm`, so those grants are about this binary. Replacing an ad-hoc binary changes that cdhash. This session did not rebuild or reinstall, so it did not re-test whether the Reminders grant survives a rebuild. `docs/SETUP.md` already warns that a replaced binary can change the privacy identity. |

`osascript` is the process that sends the Notes event. `pm` does not set a responsibility override. For a command-line tool, macOS commonly attributes the Automation row to the host app above, not to `osascript` and not to `pm`. That attribution was **not** re-confirmed with a fresh dialog in this session.

The embedded `NSAppleEventsUsageDescription` ("Let Pome manage Apple Notes through the Notes app on this Mac.") is the purpose string for an Apple Events prompt when macOS treats `pm` as the requester. The sandbox entitlement `com.apple.security.automation.apple-events` is what a sandboxed app needs in order to send events ([Apple Events entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.automation.apple-events)). `pm` is not sandboxed and does not have that entitlement. Grok Bot's signature includes the key, which fits a sandboxed host that launches local commands.

### Route by route

**Current AppleScript HTML path**

- One Automation pair: the host that launched `pm` → Notes. The first `tell` that needs a reply can show it. Denial is error `-1743`. The 8 October session timed out with `-1712` instead, with `linkd` blocked on Notes' main thread, and recorded no TCC line. A hang is not the same event as a clean denial.
- Notes launches hidden if a command needs a reply and Notes is not running (AppleScript language guide, link above). The script does not `activate` Notes.
- No Shortcuts prompt, no Accessibility prompt, no Full Disk Access prompt, no Apple Intelligence dialog in this path.
- Calendar and Reminders are separate EventKit prompts, and only `request-access` presents them. `doctor` calls authorization status. The installed `pm doctor` ran in this session and returned without a dialog. Its own status text says status checks never request permission.

**Shortcuts Events or `shortcuts run`, after a shortcut exists**

- Host → Shortcuts Events, if the caller uses `osascript` to talk to Shortcuts Events. That is a second Automation pair, on top of any host → Notes grant. The `shortcuts` CLI path may skip that pair because it uses the Voice Shortcuts client rather than an Apple Event. `shortcuts list` did not prompt here. `shortcuts run` was **not** executed.
- Shortcuts (or Shortcuts Events) → Notes, the first time a shortcut performs a Notes action. That grant is stored on Apple's Shortcuts app, which is stable across `pm` rebuilds. It does not reuse a grant that only lets Terminal control Notes.
- A Shortcuts privacy dialog, separate from Automation: [Adjust privacy settings in Shortcuts](https://support.apple.com/guide/shortcuts-mac/adjust-privacy-settings-apd961a4fc65/mac) says a privacy dialog can offer Allow Once, Always Allow, or Don't Allow when a shortcut requests access to data. Whether a Notes action raises that dialog was **not** tested.
- [Advanced Shortcuts settings](https://support.apple.com/guide/shortcuts-mac/advanced-shortcuts-settings-apdfeb05586f/mac) adds prompts for JavaScript and for shortcuts shared from outside the Gallery. A Notes-only shortcut does not need Allow Running Scripts. Private Sharing is for shortcuts received from contacts. A file created locally was not imported, so any extra "Add Shortcut" sheet is **unverified**.
- `shortcuts view` opens the editor. That was not run.

**Selection intents or UI scripting (Shift-Command-L, System Events, Accessibility)**

- `openAppWhenRun` true: Notes comes forward. Observed in metadata only.
- Accessibility permission, plus Automation for System Events if keystrokes are used. This is the path that feels like "a bunch of apps." It is a poor agent API and is not required for HTML or for the checklist intents.

**Full Disk Access and Apple Intelligence**

- Not required for AppleScript or for `shortcuts run`. A direct read of Notes' database would be a different project, and this package refuses it. FDA was not requested.
- No metadata on Create Note asks for an Apple Intelligence capability. An Apple Intelligence or Writing Tools dialog on this route is **unverified** and has no support in the action record. Do not add it to the setup story.

**Signed helper**

- A real app bundle with a stable Developer ID (or any certificate whose designated requirement is not the cdhash) can be the Automation subject, so the row says that app and survives a rebuild of the inner tool. Ad-hoc signing does not do that: the requirement observed on the installed `pm` is the cdhash.
- The helper still cannot call `CreateNoteLinkAction` unless it runs a shortcut. It removes host-by-host Notes prompts only for the AppleScript path. A non-notarized app can add Gatekeeper's first-launch confirmation. That was not tested.

## 3. What setup does today, and where it surprises someone

On this branch (`pomeVersion` 0.2.0):

- `./scripts/build.sh` ad-hoc signs with identifier `local.pome.cli`, installs `~/.local/bin/pm`, and does not request permissions. Documented in `docs/SETUP.md`, and the script matches it.
- `pm doctor` is `pome_health`. It reports EventKit authorization status. It does not send a Notes Apple Event. The limitation string is explicit: "Notes Automation access is tested only by an explicit Notes operation."
- `pm request-access` accepts `calendar`, `reminders`, or `all`. `all` is calendar and reminders. `--domain notes` is rejected. Notes is absent on purpose from the EventKit helper.

The installed binary on this Mac is newer than this branch. `~/.local/bin/pm doctor` printed version **0.3.0**, with Mail and Contacts fields this branch's `Runtime.swift` does not have. It still has the same Notes limitation, it still returned `"ok": true`, and its permission object was calendar `not_determined`, reminders `full_access`, contacts `disabled`. No Notes row. That run did not prompt. Conclusions about source behavior below are from this branch; the live doctor confirms the installed tool has the same hole.

Surprises for a new person:

1. **`doctor` looks finished.** `ok: true` while calendar is `not_determined` and Notes was never tested. The documented next step, `request-access --domain all`, still does not mention Notes.
2. **The Notes prompt arrives later, on the first real notes call, in whatever app launched `pm`.** Terminal's approval does not cover Grok Bot. Grok Bot's approval does not cover an unsigned `cursor-agent` worker. Each new host is a new dialog, and the dialog may not say "pm".
3. **That first call can also launch Notes** (hidden, per the language guide) and, if Notes' event queue is wedged the way it was on 8 October, the call times out instead of showing a tidy Allow button. The user sees a hang, or Notes, not a setup step they were told about.
4. **An agent that reaches for checklists leaves this setup entirely.** Nothing is installed to run the intent. The agent then opens Shortcuts (import, `shortcuts view`, or `tell application "Shortcuts"`), and macOS asks for new Automation rows: host → Shortcuts, and Shortcuts → Notes. That is the "bunch of apps and new permissions." Shortcuts Events and the `shortcuts` CLI avoid the Shortcuts window only after the shortcut already exists. They do not avoid the Shortcuts → Notes grant, and import itself opens Shortcuts.
5. **Rebuilding `pm` can disturb Calendar and Reminders** because the ad-hoc designated requirement is the cdhash. A Notes grant that was stored on Terminal or Grok Bot would survive that rebuild. A Notes grant stored on `pm` or on an unsigned worker would not. Which of those happened was not re-tested.

## 4. Alternatives

Counts are the prompts a first-time user can meet for Notes content, assuming Calendar and Reminders are already handled and no grant exists yet. "Unverified" means this session did not click through it.

| Route | Prompts | Apps that open | Reliability for checklists | Install |
| --- | --- | --- | --- | --- |
| **AppleScript HTML, today's tools** | 1 Automation dialog: host → Notes | Notes, hidden, only if it was not already running | Basic headings, styles, links, bullet and numbered lists. Native circles, checked state, and tables stay refused. This is already how `body_html` works. | None beyond `pm` |
| **Create Note with Interpret as Markdown** | Shortcuts import, then Shortcuts → Notes, plus a possible Shortcuts Allow / Always Allow dialog. Host → Shortcuts Events only if AppleScript is the runner. | Shortcuts.app once, to import. Later `shortcuts run` or Shortcuts Events can skip the Shortcuts window (dictionary text; list observed not to open the GUI). Notes process launch with `openAppWhenRun` false is unverified. | The parameter exists and describes headings, lists, and code blocks. Whether `- [ ]` becomes a native checklist is still an untested hypothesis from the earlier note. | One manual import. No CLI import. `shortcuts sign --mode anyone` uploads the file to Apple. |
| **Append Checklist Item + Set Checklist Items Checked** | Same Shortcuts stack | Same | The actions exist. `VisibleChecklistItemsQuery` has no parameters, so "items in this note" is not in the metadata. Not run live. | Same shortcut, or a second one |
| **One prebuilt `.shortcut` the user imports once** | The import is the deliberate Shortcuts open, instead of an agent opening it mid-task. Later runs still pay the Shortcuts → Notes grant once. | Shortcuts once, at import time | As good as the actions inside it. Still unproven live. | One Finder double-click, then the shortcut is in the library (`shortcuts list` can see it; confirmed for listing only). |
| **Stable signed helper that sends the Apple Event** | One dialog, "that helper → Notes", shared by Terminal, Grok Bot, and workers, if every caller goes through the helper | Notes only | Fixes prompt identity for HTML. Does not unlock intents. Ad-hoc is not enough; the requirement must outlive the cdhash. | Another app, plus Gatekeeper. Heavier than today's one binary. |
| **Read the actions file, do not call Shortcuts** | 0 | None | Proves this Notes build contains the actions. Proves nothing about a successful write. | A file read of the system bundle. Done in this session. |
| **Call the intent headlessly, no shortcut** | No supported interface. `linkd`'s `cliSupport` service is private and was not called. | Unknown | Do not build on it. | None |
| **Text checklist, native circles opt-in** | The same single host → Notes dialog as today. Zero Shortcuts prompts until the person opts in. | Notes only, until opt-in | Bullets and plain lines are reliable. They are not native checklist items. Checked state still will not round-trip through HTML. | No extra install. Opt-in later is the prebuilt-shortcut row. |
| **Selection intents or keystrokes** | Automation plus Accessibility, and Notes in front | Notes, Shortcuts if a shortcut wraps them, possibly System Events | Fragile, and it is the noisy path | Skip |

## 5. Recommended setup

The recommendation in this session was to keep Shortcuts out of the default install. The implemented setup follows the last bullet under "What to change later": one shortcut file, imported by the person, run later with `shortcuts run`, never with `tell application "Shortcuts"`. Default use is still one Automation prompt. The steps below are the investigation's original advice; the accepted product behavior is the Decision at the top of this note and [SETUP.md](../SETUP.md).

Keep install as it is: build, install `pm`, run `doctor`. Do not install a shortcut, do not launch Shortcuts, and do not add Notes to `request-access --domain all`.

Ideal steps for the owner:

1. `./scripts/build.sh`
2. `pm doctor` — no dialog
3. Use Notes from the one host they actually use (Grok Bot, or Terminal). The first notes command may show one dialog: that host wants to control Notes. Allow it.
4. Stop. Native checklists stay off. A list written as ordinary bullets is the text form. Circles are a later, explicit choice.

That is one prompt, and only when they use Notes. Zero prompts if they never touch Notes. Shortcuts is not part of it.

### What `doctor` should say

Today it should grow one field, without probing Notes:

```text
notes_automation: not_tested
notes_setup: The first Notes command may ask the app that launched pm
  (Terminal, Grok Bot, or another host) for permission to control Notes.
  Approval for one app does not cover the others. Shortcuts is not required.
  Native checklists are not part of this setup.
```

`ok` can stay a process-health flag, but the human summary should not look like "permissions complete" while calendar is `not_determined` or Notes is `not_tested`.

`doctor` should not run `osascript`, `shortcuts run`, or `shortcuts view`. `shortcuts list` was safe here, and a future doctor may use it only to report whether an opted-in shortcut name is present. It must not create one.

### What `request-access` should say

Keep `--domain all` as calendar and reminders.

Do not add `--domain notes` until it is a deliberate, separate command. If it is added, it should:

- run only when the person passes `--domain notes`
- send one read that needs a reply, so the single Automation dialog has a moment they expect
- print the host identity it can see, and point at **System Settings → Privacy & Security → Automation**
- time out with "look for an Allow dialog" rather than with a stack of apps
- never open Shortcuts, never import a shortcut, and never touch an existing note

Until that exists, `request-access --domain notes` should keep failing with the current usage line, and `doctor` should be the thing that explains why.

### What to change later, and what not to change

Docs to update when this is accepted: `docs/SETUP.md` (the Notes paragraph already says the grant follows the launching process; add that Shortcuts is not part of setup and that checklists are off), `docs/PRIVACY.md` (same sentence), and the skill text so an agent does not go hunting for a shortcut when a checklist is refused.

Code, not in this change:

- Surface `notes_automation: not_tested` from `doctor`.
- Leave the HTML tools as they are.
- On checklist markup, keep the refusal. The error can say that a bulleted list is available as text, and that native circles are not set up. Do not launch Shortcuts to paper over the refusal.
- If native circles become a real opt-in: one shortcut file, imported by the person, run later with `shortcuts run` or Shortcuts Events, never with `tell application "Shortcuts"` and never with `shortcuts://`. `doctor` looks for that name. Default remains text.

Skip a signed helper unless prompts are actually repeating for the one host they use. Grok Bot is already a team-signed app with an Apple Events entitlement, so a Bot user who allows Grok Bot once has the stable grant. An unsigned worker is the case that will keep asking; the fix is to run `pm` under Grok Bot or Terminal, not to teach the worker to open Shortcuts.

## What this session ran

Safe and read-only: `sw_vers`, `shortcuts help` / `help run` / `help sign`, `shortcuts list` and `shortcuts list --folders`, `codesign` on the installed `pm`, Grok Bot, Cursor, Shortcuts, Notes, and Terminal, `otool -L` on `shortcuts` and `linkd`, the Shortcuts Events sdef and Info.plist, Notes `extract.actionsdata`, the linkd LaunchAgent plist, `ps` start times, `"$HOME/.local/bin/pm" doctor`, and a short `log show` around the 9 October Shortcuts check-in.

Not run: `shortcuts run`, `shortcuts view`, `shortcuts sign`, any `osascript` tell, `sdef` against a live app, `tccutil`, `request-access`, `./scripts/build.sh`, and any note create or delete.

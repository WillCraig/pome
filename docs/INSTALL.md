# Install from a clean checkout

Pome builds on the Mac that will run it. The installed command is `"$HOME/.local/bin/pm"`. After installation it does not need this repository, Python, or a second helper. Building does not read app contents in Calendar, Reminders, Notes, Contacts, Maps, or Mail, and it does not raise a permission prompt.

This path is for the Mac where you run the commands below. Copying the finished binary to a different Mac is outside this setup. Signing choices for that kind of distribution are in [SIGNING.md](SIGNING.md). Making the GitHub repository public is a separate owner step; these files do not do it.

## What you need

- macOS 14 or newer. `native/Info.plist` sets `LSMinimumSystemVersion` to `14.0`.
- Swift 6 command-line tools. The package uses Swift tools 6.0 and Swift 5 language mode.
- A checkout that contains `Package.swift`, `native/Info.plist`, `scripts/build.sh`, and `skills/pome`. No extra package dependencies are declared.

If `swift` is missing, install Apple's Command Line Tools and rerun the build:

```sh
xcode-select --install
```

Finish Apple's installer before the next command. `xcode-select --install` is Apple's installer; this repository does not download Xcode for you.

## Build

From the checkout:

```sh
git status
./scripts/build.sh
"$HOME/.local/bin/pm" doctor
```

`git status` should be clean before the build if you have not edited anything. The script then:

1. Refuses to run unless `uname` is Darwin, and refuses a checkout that is missing `Package.swift`, `native/Info.plist`, or `skills/pome`.
2. Runs `swift build -c release`.
3. Runs `pm --self-test`. That check does not read app contents and does not request permission.
4. Ad-hoc signs the binary as `local.pome.cli` (`codesign --sign -`) and copies it to `"$HOME/.local/bin/pm"` and to `bin/pm` inside the checkout. `bin/` is gitignored.
5. Installs or refreshes the Codex skill at `${CODEX_HOME:-$HOME/.codex}/skills/pome`, with a backup outside skill discovery.

`~/.local/bin` is not on `PATH` on every Mac. Call `"$HOME/.local/bin/pm"`, or add that directory to `PATH` yourself. The script does not edit your shell profile.

Skip the Codex skill when this Mac will use another client:

```sh
./scripts/build.sh --binary-only
```

Then install the skill only where you want it:

```sh
./scripts/install-skill.sh --destination "$HOME/.hermes/skills/apple/pome"
```

The destination must be an absolute path ending in `/pome`. See [SETUP.md](SETUP.md) for Codex and Grok, and the client guides for Hermes Agent and OpenClaw when those pages are in your checkout.

## After the binary is installed

`doctor` reports setup and permission status. It does not prompt and does not read app contents. A successful build does not grant Calendar, Reminders, Contacts, Notes Automation, or Mail Automation access. Maps needs no location permission.

When you are ready for a prompt, on this Mac:

```sh
"$HOME/.local/bin/pm" request-access --domain calendar
"$HOME/.local/bin/pm" doctor
```

`--domain` is `calendar`, `reminders`, `contacts`, or `all`. `all` is Calendar and Reminders only; request Contacts separately with `--domain contacts`. Notes and Mail use Automation permission on the first real Notes or Mail command, not `request-access`. Maps does not use `request-access`. Installation does not click those prompts. Full steps are in [SETUP.md](SETUP.md).

Replacing `"$HOME/.local/bin/pm"` can change the identity macOS uses for Calendar, Reminders, and Contacts permission. Run `doctor` again after a rebuild. Grants for an older binary are not assumed.

## What a clean checkout does not include

- A Developer ID signature, a hardened runtime, or a notarization ticket. [SIGNING.md](SIGNING.md) is the note for those options.
- A GitHub Release binary. Build from source on the Mac that will run `pm`.
- Permission to read your calendars, reminders, or contacts, or to script Notes or Mail. `request-access` and the first Notes or Mail command are separate, explicit steps; see [SETUP.md](SETUP.md).

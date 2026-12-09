#!/bin/zsh
set -euo pipefail
binary_only=false
if (( $# > 0 )); then
  if (( $# == 1 )) && [[ $1 == --binary-only ]]; then
    binary_only=true
  else
    print -u2 'Usage: ./scripts/build.sh [--binary-only]'
    exit 2
  fi
fi
task_root="${0:A:h:h}"
cd "$task_root"
if [[ "$(uname -s)" != Darwin ]]; then
  print -u2 'Pome requires macOS.'
  exit 1
fi
if [[ ! -f Package.swift || ! -f native/Info.plist || ! -d skills/pome ]]; then
  print -u2 'Run ./scripts/build.sh from a Pome checkout. Package.swift, native/Info.plist, and skills/pome must be present.'
  exit 1
fi
if ! command -v swift >/dev/null 2>&1; then
  print -u2 'Swift 6 command-line tools are required. Install them with: xcode-select --install'
  exit 1
fi
# Stamp the git-derived version into the generated Swift file and the
# embedded Info.plist. A fresh clone still compiles without this step:
# both tracked files hold obviously fake fallbacks that no release
# reports. Shallow clones and source zips have no usable history, so
# stamping is skipped (with a warning) instead of shipping a version
# computed from a wrong count. CI always uses full history.
if [[ -d .git ]] && command -v bun >/dev/null 2>&1; then
  if [[ "$(git rev-parse --is-shallow-repository 2>/dev/null)" == "true" ]]; then
    print -u2 'Warning: shallow clone; skipping the version stamp. This build reports the 0.0.0-unstamped placeholder.'
  else
    bun scripts/version.ts --write-swift --write-plist >/dev/null
  fi
elif [[ -d .git ]]; then
  print -u2 'Warning: bun is not on PATH; skipping the version stamp. This build reports the 0.0.0-unstamped placeholder.'
fi
swift build -c release
task_bin_path="$(swift build -c release --show-bin-path)"
binary="$task_bin_path/pm"
"$binary" --self-test >/dev/null
install_dir="${HOME}/.local/bin"
mkdir -p "$install_dir" bin
task_staged_binary="$(mktemp "$install_dir/.pome-install.XXXXXX")"
trap '/bin/rm -f "$task_staged_binary"' EXIT
cp "$binary" "$task_staged_binary"
chmod 755 "$task_staged_binary"
/usr/bin/codesign --force --sign - --identifier local.pome.cli "$task_staged_binary"
/usr/bin/codesign --verify --strict "$task_staged_binary"
mv -f "$task_staged_binary" "$install_dir/pm"
cp "$install_dir/pm" "$task_root/bin/pm"
if [[ $binary_only == false ]]; then
  "$task_root/scripts/install-skill.sh"
fi
print "Installed $install_dir/pm"
if [[ $binary_only == true ]]; then
  print 'Skipped the Codex skill. Run ./scripts/install-skill.sh when you want it.'
fi
print "Next: $install_dir/pm doctor"
print 'If the shell cannot find pm, call that path, or add ~/.local/bin to PATH.'

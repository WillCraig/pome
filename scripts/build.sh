#!/bin/zsh
set -euo pipefail
task_root="${0:A:h:h}"
cd "$task_root"
if [[ "$(uname -s)" != Darwin ]]; then
  print -u2 'Pome requires macOS.'
  exit 1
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
"$task_root/scripts/install-skill.sh"
print "Installed $install_dir/pm"
print "Next: $install_dir/pm doctor"

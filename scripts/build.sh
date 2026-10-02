#!/bin/zsh
set -euo pipefail
task_root="${0:A:h:h}"
cd "$task_root"
if [[ "$(uname -s)" != Darwin ]]; then
  print -u2 'macpc requires macOS.'
  exit 1
fi
swift build -c release
task_bin_path="$(swift build -c release --show-bin-path)"
binary="$task_bin_path/macpc"
"$binary" --self-test >/dev/null
install_dir="${HOME}/.local/bin"
mkdir -p "$install_dir" bin
cp "$binary" "$install_dir/macpc"
cp "$binary" "$task_root/bin/macpc"
/usr/bin/codesign --force --sign - --identifier local.apple-workflow.bridge "$install_dir/macpc"
/usr/bin/codesign --force --sign - --identifier local.apple-workflow.bridge "$task_root/bin/macpc"
print "Installed $install_dir/macpc"
print "Next: $install_dir/macpc doctor"

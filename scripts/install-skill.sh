#!/bin/bash
set -euo pipefail

task_root="$(cd "$(dirname "$0")/.." && pwd -P)"
task_source="$task_root/skills/pome"
task_destination="${CODEX_HOME:-${HOME}/.codex}/skills/pome"

if [[ $# -gt 0 ]]; then
  if [[ $# -ne 2 || "$1" != --destination ]]; then
    printf '%s\n' 'Usage: install-skill.sh [--destination /absolute/path/skills/pome]' >&2
    exit 2
  fi
  task_destination="$2"
fi
task_destination="${task_destination%/}"
if [[ "$task_destination" != /* || "${task_destination##*/}" != pome ]]; then
  printf '%s\n' 'The destination must be an absolute path ending in /pome.' >&2
  exit 2
fi
if [[ ! -f "$task_source/SKILL.md" || ! -x "$task_source/scripts/pm" ]]; then
  printf '%s\n' 'The source Pome skill is incomplete.' >&2
  exit 1
fi

task_parent="$(dirname "$task_destination")"
mkdir -p "$task_parent"
task_parent="$(cd "$task_parent" && pwd -P)"
task_destination="$task_parent/pome"
task_legacy="$task_parent/apple-icloud"
task_lock="$task_parent/.pome-install.lock"
if ! mkdir -m 700 "$task_lock" 2>/dev/null; then
  if [[ -e "$task_lock" || -L "$task_lock" ]]; then
    printf 'A Pome skill installation is already running, or its lock remains at %s. Inspect its owner file before resolving a stale lock.\n' "$task_lock" >&2
  else
    printf 'Cannot create the skill installation lock at %s.\n' "$task_lock" >&2
  fi
  exit 1
fi

task_lock_owner="$task_lock/owner-$$"
task_stage=""
task_backup=""
task_legacy_backup=""
task_completed=false
cleanup() {
  # Restore the old skill if publishing the new directory failed.
  if [[ "$task_completed" == false && -n "$task_backup" && ( -e "$task_backup" || -L "$task_backup" ) && ! -e "$task_destination" && ! -L "$task_destination" ]]; then
    mv "$task_backup" "$task_destination" || printf 'Restore the previous skill from %s\n' "$task_backup" >&2
  fi
  if [[ "$task_completed" == false && -n "$task_legacy_backup" && ( -e "$task_legacy_backup" || -L "$task_legacy_backup" ) ]]; then
    if [[ ! -e "$task_legacy" && ! -L "$task_legacy" ]]; then
      mv "$task_legacy_backup" "$task_legacy" || printf 'Restore the previous Apple skill from %s\n' "$task_legacy_backup" >&2
    else
      printf 'Previous Apple skill preserved at %s; its former location is occupied.\n' "$task_legacy_backup" >&2
    fi
  fi
  if [[ -n "$task_stage" ]] && ! rmdir "$task_stage" 2>/dev/null; then
    printf 'Incomplete skill staging remains at %s\n' "$task_stage" >&2
  fi
  # This trap is installed only after this process acquired the lock. Remove
  # only its owner file; an unexpected file keeps the directory intact.
  if [[ -e "$task_lock_owner" ]]; then
    rm -f "$task_lock_owner" || printf 'Cannot remove the installation owner file at %s\n' "$task_lock_owner" >&2
  fi
  if ! rmdir "$task_lock" 2>/dev/null; then
    printf 'Installation lock remains at %s\n' "$task_lock" >&2
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
printf '%s\n' "$$" > "$task_lock_owner"

bundled_legacy_skill() {
  # Archive only the old bundled Apple skill, keeping unrelated personal skills.
  [[ -d "$task_legacy" && ! -L "$task_legacy" && -f "$task_legacy/SKILL.md" && ! -L "$task_legacy/SKILL.md" && -f "$task_legacy/scripts/macpc" && ! -L "$task_legacy/scripts/macpc" ]] || return 1
  awk '
    NR == 1 { if ($0 != "---") exit 1; next }
    /^---[[:space:]]*$/ { closed = 1; exit }
    /^name:/ {
      value = $0
      sub(/^name:[[:space:]]*/, "", value)
      sub(/[[:space:]]*$/, "", value)
      if (value == "apple-icloud" || value == "\"apple-icloud\"" || value == "\047apple-icloud\047") found = 1
    }
    END { exit !(found && closed) }
  ' "$task_legacy/SKILL.md" || return 1
  LC_ALL=C grep -q -E 'MACPC_BIN|MACPC_PROJECT_ROOT|project-root[.]txt' "$task_legacy/scripts/macpc" || return 1
  LC_ALL=C grep -q -E 'exec[[:space:]]|scripts/macpc[.]py' "$task_legacy/scripts/macpc"
}

archive_legacy_skill() {
  if bundled_legacy_skill; then
    local task_legacy_container
    mkdir -p "$task_backup_root"
    task_legacy_container="$(mktemp -d "$task_backup_root/apple-icloud-$(date +%Y%m%d-%H%M%S).XXXXXX")"
    task_legacy_backup="$task_legacy_container/apple-icloud"
    mv "$task_legacy" "$task_legacy_backup"
  fi
}

if [[ "$task_destination" == "$task_source" ]]; then
  printf '%s\n' 'The destination is the source skill; nothing to install.'
  exit 0
fi
task_backup_root="$(dirname "$task_parent")/skill-backups/pome"
if [[ -d "$task_destination" && ! -L "$task_destination" && -x "$task_destination/scripts/pm" ]] && diff -qr "$task_source" "$task_destination" >/dev/null; then
  archive_legacy_skill
  task_completed=true
  printf 'Skill is current: %s\n' "$task_destination"
  if [[ -n "$task_legacy_backup" ]]; then
    printf 'Previous Apple skill preserved outside discovery: %s\n' "$task_legacy_backup"
  fi
  exit 0
fi

task_stage="$(mktemp -d "$task_parent/.pome-install.XXXXXX")"
cp -R "$task_source" "$task_stage/pome"
chmod 755 "$task_stage/pome/scripts/pm"
bash -n "$task_stage/pome/scripts/pm"

# Keep both previous instructions recoverable until the staged Pome is published.
archive_legacy_skill

if [[ -e "$task_destination" || -L "$task_destination" ]]; then
  mkdir -p "$task_backup_root"
  task_backup_container="$(mktemp -d "$task_backup_root/pome-$(date +%Y%m%d-%H%M%S).XXXXXX")"
  task_backup="$task_backup_container/pome"
  mv "$task_destination" "$task_backup"
fi
if [[ -e "$task_destination" || -L "$task_destination" ]]; then
  printf 'The skill destination unexpectedly exists at %s; refusing to nest or overwrite the staged skill.\n' "$task_destination" >&2
  if [[ -n "$task_backup" ]]; then
    printf 'Previous skill preserved: %s\n' "$task_backup" >&2
  fi
  exit 1
fi
mv "$task_stage/pome" "$task_destination"
task_completed=true
printf 'Installed skill: %s\n' "$task_destination"
if [[ -n "$task_backup" ]]; then
  printf 'Previous skill preserved: %s\n' "$task_backup"
fi
if [[ -n "$task_legacy_backup" ]]; then
  printf 'Previous Apple skill preserved outside discovery: %s\n' "$task_legacy_backup"
fi

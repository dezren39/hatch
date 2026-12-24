#!/usr/bin/env bash
# renovate-lockfile-guard (hatch) — cargo edition of the
# hatch-personal guard (hatch-personal#194 ask 2, #97).
#
# A Renovate cargo bump is not merge-ready unless Cargo.lock moves
# with the Cargo.toml. This check reads a changed-file list on
# stdin (one path per line) and fails when a Cargo.toml changed
# without a Cargo.lock change in its own directory or any ancestor
# directory (workspace lockfiles live above member crates, e.g.
# tools/fleet-brokers/Cargo.lock covers crates/*/Cargo.toml).
# When run inside a checkout and no Cargo.lock exists on disk in
# any ancestor, the manifest is lockfile-less and covered.
set -euo pipefail

manifest_paths=""
lock_dirs=""

while IFS= read -r path; do
  [ -n "$path" ] || continue
  case "$path" in
    Cargo.toml | */Cargo.toml)
      manifest_paths="${manifest_paths}${path}
"
      ;;
    Cargo.lock | */Cargo.lock)
      dir=${path%/*}
      [ "$dir" = "$path" ] && dir=.
      lock_dirs="${lock_dirs} ${dir} "
      ;;
  esac
done

# covered_by_lock_change <manifest-dir>: true if a changed
# Cargo.lock sits in the manifest dir or an ancestor of it.
covered_by_lock_change() {
  local dir=$1
  while :; do
    case "$lock_dirs" in
      *" ${dir} "*) return 0 ;;
    esac
    [ "$dir" = "." ] && return 1
    case "$dir" in
      */*) dir=${dir%/*} ;;
      *) dir=. ;;
    esac
  done
}

# lockfile_on_disk <manifest-dir>: true if a Cargo.lock exists in
# the manifest dir or an ancestor (checkout runs only).
lockfile_on_disk() {
  local dir=$1
  while :; do
    [ -e "${dir}/Cargo.lock" ] && return 0
    [ "$dir" = "." ] && return 1
    case "$dir" in
      */*) dir=${dir%/*} ;;
      *) dir=. ;;
    esac
  done
}

manifest_count=0
uncovered_list=""
lockfileless_count=0
for path in $manifest_paths; do
  manifest_count=$((manifest_count + 1))
  dir=${path%/*}
  [ "$dir" = "$path" ] && dir=.
  if covered_by_lock_change "$dir"; then
    :
  elif [ -f "$path" ] && ! lockfile_on_disk "$dir"; then
    lockfileless_count=$((lockfileless_count + 1))
  else
    uncovered_list="${uncovered_list}  ${path}
"
  fi
done

if [ -n "$uncovered_list" ]; then
  echo "renovate-lockfile-guard: FAIL — Cargo.toml changed without a Cargo.lock change in its directory or an ancestor:" >&2
  printf '%s' "$uncovered_list" >&2
  echo "A bump is not merge-ready unless the lockfile moves with the manifest." >&2
  exit 1
fi

echo "renovate-lockfile-guard: OK (${manifest_count} manifest(s) changed, ${lockfileless_count} lockfile-less, the rest covered by an adjacent/ancestor Cargo.lock change)"

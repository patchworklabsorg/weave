#!/usr/bin/env bash
# Check a vendored copy of needle against the hashes recorded when it was
# vendored. Copy this script into the app beside the vendored files and run it
# in the app's CI.
#
#   scripts/check-vendored.sh vendor/needle
#
# It needs no network, so it is cheap to run on every pull request. It catches
# a hand edit to the vendored copy, which is the failure that would otherwise
# be silent: the app keeps working and quietly drifts from every other app.
# apps.json is in the check too, because it is the CORS allowlist: an edit
# there changes who may read a person's search results in this app.
# It does not catch the copy being old. That is deliberate: an app pins its
# own version and upgrades when it chooses.

set -euo pipefail

# Everything vendor.sh writes. The script looks each name up itself rather than
# reading the list out of the marker: otherwise the marker is the list of what
# gets checked, and a line deleted, commented out or duplicated drops a file
# out of the check while the script still reports a match.
files="needle.js needle.css apps.json"

dir=${1:-}
if [ -z "$dir" ]; then
  echo "usage: check-vendored.sh <directory holding NEEDLE-VERSION>" >&2
  exit 2
fi

marker="$dir/NEEDLE-VERSION"
if [ ! -f "$marker" ]; then
  echo "no $marker: this copy was not written by needle's vendor.sh" >&2
  exit 1
fi

# A copy vendored with NEEDLE_VENDOR_UNRELEASED=1 is marked, and an app must
# never ship one: nothing says needle released that registry. needle's own CI
# sets NEEDLE_ALLOW_UNRELEASED=1 to check the round trip.
if grep -q '^version .*+unreleased' "$marker" && [ "${NEEDLE_ALLOW_UNRELEASED:-0}" != "1" ]; then
  echo "refusing: $marker records a version needle has not released" >&2
  echo "  re-vendor from a commit on origin/main" >&2
  exit 1
fi

# `|| [ -n "$line" ]`: read returns false on a last line with no trailing
# newline, and apps.json is the last line, so without this a stripped newline
# would skip it.
hash_lines_for() {
  local name=$1
  while IFS= read -r line || [ -n "$line" ]; do
    case $line in
      *"  $name") printf '%s\n' "${line%%  *}" ;;
    esac
  done < "$marker"
}

status=0
for name in $files; do
  recorded=0
  want=
  while IFS= read -r candidate; do
    # A hash line and nothing else: 64 hex digits. A commented copy of the line
    # ("# <hash>  apps.json") names the file and is not one.
    case $candidate in
      *[!0-9a-f]*) continue ;;
    esac
    [ ${#candidate} -eq 64 ] || continue
    recorded=$((recorded + 1))
    want=$candidate
  done < <(hash_lines_for "$name")

  if [ "$recorded" -ne 1 ]; then
    echo "marker records a hash for $name $recorded time(s), not once: re-run needle's scripts/vendor.sh" >&2
    status=1
    continue
  fi

  path="$dir/$name"
  if [ ! -f "$path" ]; then
    echo "missing: $path" >&2
    status=1
    continue
  fi
  got=$(shasum -a 256 "$path" | cut -d' ' -f1)
  if [ "$got" != "$want" ]; then
    echo "changed: $path was edited after it was vendored" >&2
    echo "  recorded $want" >&2
    echo "  found    $got" >&2
    status=1
  fi
done

if [ "$status" -eq 0 ]; then
  echo "vendored needle matches $marker ($(grep '^version ' "$marker" | cut -d' ' -f2))"
fi
exit "$status"

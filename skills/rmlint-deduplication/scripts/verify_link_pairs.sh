#!/usr/bin/env bash
# Verify that hardlink/reflink actions actually took effect for the
# rmlint-deduplication skill. Git diff validation is not enough: inode and
# extent changes are invisible to git, and a handler can silently emit no
# commands when the filesystem does not support the action.
#
# Usage:
#   bash scripts/verify_link_pairs.sh <hardlink|reflink> <pairs_tsv>
#
#   pairs_tsv: TSV lines "duplicate_path<TAB>original_path"
#
# Exit codes: 0 = every pair confirmed, 1 = at least one failed/unverified,
#             2 = usage/setup error.

set -uo pipefail

if [ "$#" -ne 2 ]; then
  echo "usage: $0 <hardlink|reflink> <pairs_tsv>" >&2
  exit 2
fi

MODE="$1"
PAIRS="$2"

case "$MODE" in
  hardlink|reflink) ;;
  *) echo "ERROR: mode must be hardlink or reflink" >&2; exit 2 ;;
esac

[ -f "$PAIRS" ] || {
  echo "ERROR: pairs file not found: $PAIRS" >&2
  exit 2
}

ok=0
bad=0
unverified=0
total=0

while IFS=$'\t' read -r dup orig; do
  [ -n "${dup:-}" ] && [ -n "${orig:-}" ] || continue
  total=$((total + 1))

  if [ ! -e "$orig" ] || [ ! -e "$dup" ]; then
    echo "MISSING $dup (or original $orig)"
    bad=$((bad + 1))
    continue
  fi

  if [ "$MODE" = "hardlink" ]; then
    di="$(stat -c '%d:%i' -- "$orig" 2>/dev/null)" || {
      echo "ERROR-STAT $orig"
      bad=$((bad + 1))
      continue
    }
    dj="$(stat -c '%d:%i' -- "$dup" 2>/dev/null)" || {
      echo "ERROR-STAT $dup"
      bad=$((bad + 1))
      continue
    }
    if [ "$di" = "$dj" ]; then
      echo "OK hardlink $dup -> $orig"
      ok=$((ok + 1))
    else
      echo "NOT-LINKED $dup (inode differs from $orig)"
      bad=$((bad + 1))
    fi
  else
    rmlint --is-reflink -- "$orig" "$dup" >/dev/null 2>&1
    rc=$?
    case "$rc" in
      0)
        echo "OK reflink $dup -> $orig"
        ok=$((ok + 1))
        ;;
      5)
        echo "UNVERIFIED reflink (fiemap unavailable) $dup -> $orig"
        unverified=$((unverified + 1))
        ;;
      8)
        echo "NOT-REFLINKED (hardlinked, not reflink) $dup"
        bad=$((bad + 1))
        ;;
      *)
        echo "NOT-REFLINKED $dup -> $orig (is-reflink rc=$rc)"
        bad=$((bad + 1))
        ;;
    esac
  fi
done < "$PAIRS"

echo "SUMMARY mode=$MODE total=$total ok=$ok bad=$bad unverified=$unverified"

if [ "$bad" -eq 0 ] && [ "$unverified" -eq 0 ] && [ "$ok" -gt 0 ]; then
  exit 0
fi
exit 1

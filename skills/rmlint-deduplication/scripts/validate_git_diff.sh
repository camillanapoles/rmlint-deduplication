#!/usr/bin/env bash
# Diff Gate validator for the rmlint-deduplication skill.
#
# Compares the git working tree against a pre-run baseline, then verifies that
# every change introduced during the run is an approved expected removal.
#
# Usage:
#   bash scripts/validate_git_diff.sh <repo> <base_commit> <baseline_diff> <expected_tsv> <mode>
#
#   repo          path inside the git work tree
#   base_commit   commit recorded before the run (BASE)
#   baseline_diff output of: git -c core.quotePath=false diff --name-status --no-renames "$BASE"
#                 captured before the run (may be an empty file)
#   expected_tsv  TSV lines: duplicate_file<TAB>/abs/path
#                            duplicate_dir<TAB>/abs/path
#   mode          report | delete | link
#                 report: no change allowed
#                 delete: new tracked changes must be D of expected paths;
#                         every expected path must no longer exist
#                 link:   no tracked content change allowed;
#                         every expected path must still exist
#
# Exit codes: 0 = PASS, 1 = FAIL, 2 = usage/setup error.

set -uo pipefail

usage() {
  echo "usage: $0 <repo> <base_commit> <baseline_diff> <expected_tsv> <report|delete|link>" >&2
  exit 2
}

[ "$#" -eq 5 ] || usage

REPO_ARG="$1"
BASE="$2"
BASELINE="$3"
EXPECTED="$4"
MODE="$5"

case "$MODE" in
  report|delete|link) ;;
  *) echo "ERROR: invalid mode: $MODE" >&2; usage ;;
esac

REPO="$(git -C "$REPO_ARG" rev-parse --show-toplevel 2>/dev/null)" || {
  echo "ERROR: not inside a git work tree: $REPO_ARG" >&2
  exit 2
}
REPO="$(realpath -- "$REPO" 2>/dev/null || printf '%s' "$REPO")"

git -C "$REPO" rev-parse --verify --quiet "$BASE^{commit}" >/dev/null || {
  echo "ERROR: base commit not found: $BASE" >&2
  exit 2
}
[ -f "$BASELINE" ] || {
  echo "ERROR: baseline diff file not found: $BASELINE" >&2
  exit 2
}
[ -f "$EXPECTED" ] || {
  echo "ERROR: expected TSV file not found: $EXPECTED" >&2
  exit 2
}

TMPROOT="${TMPDIR:-${PREFIX:+$PREFIX/tmp}}"
TMPROOT="${TMPROOT:-/tmp}"
mkdir -p "$TMPROOT"
TMP="$(mktemp -d "$TMPROOT/rmlint-diffgate.XXXXXX")" || {
  echo "ERROR: cannot create temp dir under $TMPROOT" >&2
  exit 2
}
trap 'rm -rf -- "$TMP"' EXIT

norm() {
  realpath -m -- "$1" 2>/dev/null || printf '%s' "$1"
}

: > "$TMP/exp_files"
: > "$TMP/exp_dirs"

while IFS=$'\t' read -r etype epath; do
  [ -n "${etype:-}" ] && [ -n "${epath:-}" ] || continue
  epath_n="$(norm "$epath")"
  case "$etype" in
    duplicate_file) printf '%s\n' "$epath_n" >> "$TMP/exp_files" ;;
    duplicate_dir)  printf '%s\n' "$epath_n" >> "$TMP/exp_dirs" ;;
    *) printf 'WARN: ignoring unknown expected type: %s\n' "$etype" >&2 ;;
  esac
done < "$EXPECTED"

matches_expected() {
  local candidate="$1" d
  if grep -Fxq -- "$candidate" "$TMP/exp_files" 2>/dev/null; then
    return 0
  fi
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    [ "$candidate" = "$d" ] && return 0
    case "$candidate" in
      "$d"/*) return 0 ;;
    esac
  done < "$TMP/exp_dirs"
  return 1
}

if ! git -C "$REPO" -c core.quotePath=false diff --name-status --no-renames "$BASE" > "$TMP/after.tsv"; then
  echo "ERROR: git diff failed" >&2
  exit 2
fi

# Lines present after the run but not before it are changes made during the run.
awk 'FILENAME == ARGV[1] { base[$0] = 1; next } !($0 in base)' \
  "$BASELINE" "$TMP/after.tsv" > "$TMP/new.tsv"

fail=0
new_count=0

while IFS=$'\t' read -r status rel; do
  [ -n "${rel:-}" ] || continue
  new_count=$((new_count + 1))
  abs="$(norm "$REPO/$rel")"
  case "$MODE" in
    report)
      echo "UNEXPECTED tracked change [$status] $rel"
      fail=1
      ;;
    delete)
      if [ "$status" = "D" ] && matches_expected "$abs"; then
        echo "expected delete [$status] $rel"
      else
        echo "UNEXPECTED tracked change [$status] $rel"
        fail=1
      fi
      ;;
    link)
      echo "UNEXPECTED tracked change [$status] $rel"
      fail=1
      ;;
  esac
done < "$TMP/new.tsv"

if [ "$MODE" = "delete" ]; then
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ -e "$p" ] || [ -L "$p" ]; then
      echo "UNEXPECTED still exists after delete: $p"
      fail=1
    else
      echo "gone: $p"
    fi
  done < "$TMP/exp_files"
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ -e "$p" ] || [ -L "$p" ]; then
      echo "UNEXPECTED still exists after delete: $p"
      fail=1
    else
      echo "gone: $p"
    fi
  done < "$TMP/exp_dirs"
elif [ "$MODE" = "link" ]; then
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ -e "$p" ] || [ -L "$p" ]; then
      echo "present: $p"
    else
      echo "UNEXPECTED missing after link: $p"
      fail=1
    fi
  done < "$TMP/exp_files"
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ -e "$p" ] || [ -L "$p" ]; then
      echo "present: $p"
    else
      echo "UNEXPECTED missing after link: $p"
      fail=1
    fi
  done < "$TMP/exp_dirs"
fi

if [ "$fail" -eq 0 ]; then
  echo "RESULT: PASS (mode=$MODE, new tracked changes=$new_count)"
  exit 0
fi

echo "RESULT: FAIL (mode=$MODE, new tracked changes=$new_count)"
exit 1

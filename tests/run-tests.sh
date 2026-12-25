#!/usr/bin/env bash
# Regression tests for the rmlint-deduplication skill (live rmlint 2.11.0).
# Usage: bash tests/run-tests.sh
# Creates throwaway fixtures under a temp dir and removes them on exit.

set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SKILL="$ROOT/skills/rmlint-deduplication"
VALID="$SKILL/scripts/validate_git_diff.sh"
VERIFY="$SKILL/scripts/verify_link_pairs.sh"

for dep in rmlint jq git bash; do
  command -v "$dep" >/dev/null 2>&1 || { echo "SKIP: missing dependency $dep" >&2; exit 2; }
done

TMPROOT="${TMPDIR:-${PREFIX:+$PREFIX/tmp}}"
TMPROOT="${TMPROOT:-/tmp}"
mkdir -p "$TMPROOT"
WORK="$(mktemp -d "$TMPROOT/rmlint-skill-tests.XXXXXX")"
trap 'rm -rf -- "$WORK"' EXIT

PASS=0
FAIL=0
declare -a FAILED_TESTS=()

ok() { PASS=$((PASS + 1)); printf 'ok   - %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); FAILED_TESTS+=("$1"); printf 'FAIL - %s\n' "$1"; }
check() { local desc="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$desc"; else bad "$desc"; fi; }

new_audit() { mktemp -d "$WORK/audit.XXXXXX"; }

init_repo() {
  mkdir -p "$1"
  git -C "$1" init -q
  git -C "$1" config user.email test@example.com
  git -C "$1" config user.name Test
}

jq_has_dupe_del() { jq -e --arg p "$2" '.[1:-1][] | select(.path == $p and .is_original == false)' "$1" >/dev/null; }
jq_has_keep() { jq -e --arg p "$2" '.[1:-1][] | select(.path == $p and .is_original == true)' "$1" >/dev/null; }

echo "== Pillar 1: content identity, SHA-256, retention (-S mla) =="
P1="$WORK/p1"; mkdir -p "$P1"
printf 'same-bytes\n' > "$P1/doc.md"
printf 'same-bytes\n' > "$P1/doc.md.txt"
printf 'same-bytes\n' > "$P1/doc (1).md"
printf 'different\n' > "$P1/unique.md"
touch -d '2020-01-01 00:00:00' "$P1/doc.md"
touch -d '2020-01-02 00:00:00' "$P1/doc.md.txt"
touch -d '2020-01-03 00:00:00' "$P1/doc (1).md"
A1="$(new_audit)"
rmlint -T df -a sha256 -S mla -o "json:$A1/rmlint.json" -o "sh:$A1/rmlint.sh" "$P1" >/dev/null 2>&1
check "footer duplicates=2, duplicate_sets=1" jq -e '.[-1] | (.duplicates == 2 and .duplicate_sets == 1 and .total_lint_size == 22)' "$A1/rmlint.json"
check "footer has no total_lint_count field" jq -e '.[-1] | has("total_lint_count") | not' "$A1/rmlint.json"
check "SHA-256 checksum is 64 hex chars shared by all records" jq -e '[.[1:-1][] | select(.type == "duplicate_file") | .checksum] as $c | ($c | length == 3) and ($c | unique | length == 1) and ($c[0] | test("^[0-9a-f]{64}$"))' "$A1/rmlint.json"
check "oldest doc.md is KEEP" jq_has_keep "$A1/rmlint.json" "$P1/doc.md"
check "doc.md.txt is DEL" jq_has_dupe_del "$A1/rmlint.json" "$P1/doc.md.txt"
check "doc (1).md is DEL" jq_has_dupe_del "$A1/rmlint.json" "$P1/doc (1).md"
rmlint -T df -a sha256 -S mla -o "json:$A1/query.json" "$P1" >/dev/null 2>&1
check "mandatory jq query (.[1:-1][]) returns objects" jq -e '[.[1:-1][] | select(.path != null) | {manter: .is_original, sha256: .checksum, tamanho: .size, arquivo: .path}] | length == 3 and all(.arquivo != null) and all(.sha256 != null) and all(.manter | type == "boolean")' "$A1/query.json"
if jq '.[1:-1] | select(.path != null)' "$A1/query.json" >/dev/null 2>&1; then bad "pillar query without [] must fail"; else ok "pillar query without [] fails as documented"; fi
P1T="$WORK/p1-tie"; mkdir -p "$P1T"
printf 'tie\n' > "$P1T/tie-y.txt"; printf 'tie\n' > "$P1T/tie-x.txt"
touch -d '2021-01-01 00:00:00' "$P1T/tie-x.txt" "$P1T/tie-y.txt"
A1T="$(new_audit)"
rmlint -T df -a sha256 -S mla -o "json:$A1T/rmlint.json" "$P1T" >/dev/null 2>&1
check "-S mla deterministic tie-break keeps tie-x.txt" jq_has_keep "$A1T/rmlint.json" "$P1T/tie-x.txt"

echo
echo "== Pillar 2: topology modes =="
P2="$WORK/p2"; mkdir -p "$P2/flat/sub"
printf 'flat-dup\n' > "$P2/flat/root_a.txt"; printf 'flat-dup\n' > "$P2/flat/root_b.txt"
printf 'nested-dup\n' > "$P2/flat/sub/nested_a.txt"; printf 'nested-dup\n' > "$P2/flat/sub/nested_b.txt"
printf 'flat-dup\n' > "$P2/flat/sub/cross.txt"
touch -d '2020-01-01' "$P2/flat/root_a.txt" "$P2/flat/sub/nested_a.txt"
touch -d '2020-01-02' "$P2/flat/root_b.txt" "$P2/flat/sub/nested_b.txt" "$P2/flat/sub/cross.txt"
AA="$(new_audit)"
rmlint -T df -a sha256 -d 1 -S mla -o "json:$AA/rmlint.json" -o "sh:$AA/rmlint.sh" "$P2/flat" >/dev/null 2>&1
check "Mode A flat: root pair DEL root_b.txt" jq_has_dupe_del "$AA/rmlint.json" "$P2/flat/root_b.txt"
check "Mode A flat: nested pair ignored" jq -e --arg p "$P2/flat/sub/nested_b.txt" '[.[1:-1][] | select(.path == $p)] | length == 0' "$AA/rmlint.json"
AB="$(new_audit)"
rmlint -T df -a sha256 -S mla -o "json:$AB/rmlint.json" -o "sh:$AB/rmlint.sh" "$P2/flat" >/dev/null 2>&1
check "Mode B global: root pair found" jq_has_dupe_del "$AB/rmlint.json" "$P2/flat/root_b.txt"
check "Mode B global: nested pair found" jq_has_dupe_del "$AB/rmlint.json" "$P2/flat/sub/nested_b.txt"
check "Mode B global: cross-folder twin found (sub/cross.txt)" jq_has_dupe_del "$AB/rmlint.json" "$P2/flat/sub/cross.txt"

ISO="$P2/iso"; mkdir -p "$ISO/d1" "$ISO/d2" "$ISO/.hidden"
printf 'same-in-d1\n' > "$ISO/d1/x.txt"; printf 'same-in-d1\n' > "$ISO/d1/y.txt"
printf 'same-in-d2\n' > "$ISO/d2/x.txt"; printf 'same-in-d2\n' > "$ISO/d2/y.txt"
printf 'cross-folder\n' > "$ISO/d1/cross.txt"; printf 'cross-folder\n' > "$ISO/d2/cross.txt"
printf 'hidden-dup\n' > "$ISO/.hidden/h1.txt"; printf 'hidden-dup\n' > "$ISO/.hidden/h2.txt"
touch -d '2020-01-01' "$ISO/d1/x.txt" "$ISO/d2/x.txt"
touch -d '2020-01-02' "$ISO/d1/y.txt" "$ISO/d2/y.txt" "$ISO/d1/cross.txt" "$ISO/d2/cross.txt"
AC="$(new_audit)"
bash -c '
  AUDIT="$1"; DIR="$2"; n=0
  { printf "%s\0" "$DIR"; find "$DIR" -mindepth 1 -name ".*" -prune -o -type d -print0; } |
  while IFS= read -r -d "" d; do
    n=$((n + 1))
    rmlint -T df -a sha256 -d 1 -S mla -o "json:$AUDIT/sub-$n.json" -o "sh:$AUDIT/sub-$n.sh" "$d"
  done
' _ "$AC" "$ISO" >/dev/null 2>&1
jq -s 'map(.[1:-1]) | add' "$AC"/sub-*.json > "$AC/combined.json"
check "Mode C: d1/y.txt marked DEL" jq -e --arg p "$ISO/d1/y.txt" '.[] | select(.path == $p and .is_original == false)' "$AC/combined.json"
check "Mode C: d2/y.txt marked DEL" jq -e --arg p "$ISO/d2/y.txt" '.[] | select(.path == $p and .is_original == false)' "$AC/combined.json"
if grep -q 'cross.txt' "$AC/combined.json"; then bad "Mode C: cross-folder twin must be untouched"; else ok "Mode C: cross-folder twin untouched"; fi
if grep -q '.hidden' "$AC/combined.json"; then bad "Mode C: hidden folder must be pruned"; else ok "Mode C: hidden folder pruned"; fi

MASTER="$P2/master"; TARGET="$P2/target"; mkdir -p "$MASTER" "$TARGET"
printf 'shared-master\n' > "$MASTER/m1.txt"
printf 'only-master\n' > "$MASTER/m2a.txt"; printf 'only-master\n' > "$MASTER/m2b.txt"
printf 'shared-master\n' > "$TARGET/t1.txt"; printf 'shared-master\n' > "$TARGET/t2.txt"
printf 'target-internal\n' > "$TARGET/u1.txt"; printf 'target-internal\n' > "$TARGET/u2.txt"
touch -d '2020-01-01' "$MASTER/m1.txt"; touch -d '2020-01-02' "$TARGET/t1.txt" "$TARGET/t2.txt"
AD="$(new_audit)"
rmlint -T df -a sha256 -S mla -k -m -o "json:$AD/rmlint.json" -o "sh:$AD/rmlint.sh" "$TARGET" // "$MASTER" >/dev/null 2>&1
check "Mode D: master m1 KEEP" jq_has_keep "$AD/rmlint.json" "$MASTER/m1.txt"
check "Mode D: target t1 DEL" jq_has_dupe_del "$AD/rmlint.json" "$TARGET/t1.txt"
check "Mode D: target t2 DEL" jq_has_dupe_del "$AD/rmlint.json" "$TARGET/t2.txt"
check "Mode D: internal target pair excluded" jq -e --arg p "$TARGET/u2.txt" '[.[1:-1][] | select(.path == $p)] | length == 0' "$AD/rmlint.json"
check "Mode D: master never in DEL list" jq -e --arg m "$MASTER" '[.[1:-1][] | select(.path | startswith($m)) | select(.is_original == false)] | length == 0' "$AD/rmlint.json"

DIRS="$P2/dirs"; mkdir -p "$DIRS/a" "$DIRS/b"
printf 'X\n' > "$DIRS/a/doc.txt"; printf 'Y\n' > "$DIRS/a/note.txt"
printf 'X\n' > "$DIRS/b/doc.txt"; printf 'Y\n' > "$DIRS/b/note.txt"
ADD="$(new_audit)"
rmlint -T df,dd -D -a sha256 -S mla -o "json:$ADD/rmlint.json" -o "sh:$ADD/rmlint.sh" "$DIRS" >/dev/null 2>&1
check "Mode -D: duplicate_dir detected (b DEL)" jq -e --arg p "$DIRS/b" '.[1:-1][] | select(.type == "duplicate_dir" and .path == $p and .is_original == false)' "$ADD/rmlint.json"

echo
echo "== Pillar 3: audit gate, scoping and modes =="
P3="$WORK/p3"; mkdir -p "$P3/empty_dir"
printf 'dup\n' > "$P3/a.txt"; printf 'dup\n' > "$P3/b.txt"
: > "$P3/empty.txt"; ln -s /nonexistent/target "$P3/badlink"
A3D="$(new_audit)"; A3F="$(new_audit)"
rmlint -a sha256 -S mla -o "json:$A3D/rmlint.json" -o "sh:$A3D/rmlint.sh" "$P3" >/dev/null 2>&1
rmlint -T df -a sha256 -S mla -o "json:$A3F/rmlint.json" -o "sh:$A3F/rmlint.sh" "$P3" >/dev/null 2>&1
check "default run reports emptyfile" jq -e '.[1:-1][] | select(.type == "emptyfile")' "$A3D/rmlint.json"
check "default run reports emptydir" jq -e '.[1:-1][] | select(.type == "emptydir")' "$A3D/rmlint.json"
check "default run reports badlink" jq -e '.[1:-1][] | select(.type == "badlink")' "$A3D/rmlint.json"
check "default sh would delete empty file" bash -c "grep -qE \"^handle_emptyfile '\" '$A3D/rmlint.sh'"
check "-T df excludes emptyfile/emptydir/badlink" jq -e '[.[1:-1][] | select(.type != "duplicate_file")] | length == 0' "$A3F/rmlint.json"
check "-T df sh has no handle_emptyfile action" bash -c "! grep -qE \"^handle_emptyfile '\" '$A3F/rmlint.sh'"

# fdupes preview writes nothing
PREV_DIR="$WORK/preview-cwd"; mkdir -p "$PREV_DIR"
PREV_OUT="$(cd "$PREV_DIR" && rmlint -T df -a sha256 -d 1 -S mla -o fdupes:stdout "$P2/flat" 2>/dev/null)"
if printf '%s' "$PREV_OUT" | grep -q 'root_a.txt' && printf '%s' "$PREV_OUT" | grep -q 'root_b.txt'; then ok "fdupes:stdout preview lists grouped pairs"; else bad "fdupes:stdout preview lists grouped pairs"; fi
if [ -z "$(ls -A "$PREV_DIR")" ]; then ok "fdupes:stdout preview leaves no artifacts"; else bad "fdupes:stdout preview leaves no artifacts"; fi

# interactive -d -i -p
IT="$WORK/p3-interactive"; mkdir -p "$IT"
for n in a b c; do printf 'interactive-dup\n' > "$IT/$n.txt"; done
touch -d '2020-01-01' "$IT/a.txt"; touch -d '2020-01-02' "$IT/b.txt"; touch -d '2020-01-03' "$IT/c.txt"
AIT="$(new_audit)"
rmlint -T df -a sha256 -S mla -c 'sh:handler=remove' -o "json:$AIT/rmlint.json" -o "sh:$AIT/rmlint.sh" "$IT" >/dev/null 2>&1
printf 'y\nn\n' | bash "$AIT/rmlint.sh" -d -i -p >/dev/null 2>&1
[ ! -e "$IT/b.txt" ] && ok "interactive -d -i -p removes first confirmed duplicate" || bad "interactive -d -i -p removes first confirmed duplicate"
[ -e "$IT/c.txt" ] && ok "interactive -d -i -p keeps declined duplicate" || bad "interactive -d -i -p keeps declined duplicate"

# -p recheck cancels modified duplicate
PR="$WORK/p3-recheck"; mkdir -p "$PR"
printf 'same-at-scan\n' > "$PR/x.txt"; printf 'same-at-scan\n' > "$PR/y.txt"
touch -d '2020-01-01' "$PR/x.txt"; touch -d '2020-01-02' "$PR/y.txt"
APR="$(new_audit)"
rmlint -T df -a sha256 -S mla -c 'sh:handler=remove' -o "json:$APR/rmlint.json" -o "sh:$APR/rmlint.sh" "$PR" >/dev/null 2>&1
printf 'changed-after-scan\n' > "$PR/y.txt"
bash "$APR/rmlint.sh" -d -p >/dev/null 2>&1
[ -e "$PR/y.txt" ] && ok "-p recheck keeps duplicate modified after scan" || bad "-p recheck keeps duplicate modified after scan"
[ ! -e "$APR/rmlint.sh" ] && ok "rmlint.sh self-deletes even when -p cancels a file" || bad "rmlint.sh self-deletes even when -p cancels a file"
[ -e "$APR/rmlint.json" ] && ok "rmlint.json remains after rmlint.sh -d (never auto-deleted)" || bad "rmlint.json remains after rmlint.sh -d (never auto-deleted)"

echo
echo "== Pillar 4/5: delete E2E, git Safety Branch + Diff Gate, JSON management =="
P4="$WORK/p4"; mkdir -p "$P4/docs" "$P4/notes" "$P4/empty_dir" "$P4/.hidden"
init_repo "$P4"
printf 'alpha-content\n' > "$P4/docs/report.md"
printf 'alpha-content\n' > "$P4/docs/report_copy.md"
printf 'beta-content\n' > "$P4/notes/todo.txt"
printf 'beta-content\n' > "$P4/notes/todo (1).txt"
printf 'hidden-content\n' > "$P4/.hidden/h1.txt"
printf 'hidden-content\n' > "$P4/.hidden/h2.txt"
: > "$P4/empty.txt"
git -C "$P4" add -A && git -C "$P4" commit -qm "base fixture"
printf 'alpha-content\n' > "$P4/docs/untracked_extra.md"
touch -d '2020-01-01' "$P4/docs/report.md" "$P4/notes/todo.txt"
touch -d '2020-01-02' "$P4/docs/report_copy.md" "$P4/docs/untracked_extra.md" "$P4/notes/todo (1).txt"
A4="$(new_audit)"
REPO="$(git -C "$P4" rev-parse --show-toplevel)"
BASE="$(git -C "$REPO" rev-parse HEAD)"
START_BRANCH="$(git -C "$REPO" branch --show-current)"
git -C "$REPO" -c core.quotePath=false diff --name-status --no-renames "$BASE" > "$A4/baseline.diff"
SAFE_BRANCH="rmlint-dedupe/test-$$"
git -C "$REPO" switch -q -c "$SAFE_BRANCH"
check "Safety Branch created; baseline.diff empty on clean tree" test ! -s "$A4/baseline.diff"
rmlint -T df -a sha256 -S mla -c 'sh:handler=remove' -o "json:$A4/rmlint.json" -o "sh:$A4/rmlint.sh" "$P4" >/dev/null 2>&1
check "nothing written inside target during scan" bash -c "[ ! -e '$P4/rmlint.json' ] && [ ! -e '$P4/rmlint.sh' ]"
: > "$A4/expected.tsv"; : > "$A4/pairs.tsv"
for j in "$A4"/*.json; do
  jq -r '.[1:-1][] | select((.type == "duplicate_file" or .type == "duplicate_dir") and (.is_original | not)) | [.type, .path] | @tsv' "$j" >> "$A4/expected.tsv"
  jq -r '
    [ .[1:-1][] | select(.type == "duplicate_file") ] as $f
    | $f[] | select(.is_original | not) as $d
    | ([ $f[] | select(.is_original and .checksum == $d.checksum) | .path ][0]) as $o
    | select($o != null) | [$d.path, $o] | @tsv
  ' "$j" >> "$A4/pairs.tsv"
done
[ "$(wc -l < "$A4/expected.tsv")" -eq 3 ] && ok "expected.tsv lists 3 DEL paths" || bad "expected.tsv lists 3 DEL paths"
UNTRACKED_N=0
while IFS=$'\t' read -r kind p; do
  rel="${p#"$REPO"/}"
  if ! git -C "$REPO" ls-files --error-unmatch -- "$rel" >/dev/null 2>&1; then UNTRACKED_N=$((UNTRACKED_N + 1)); fi
done < "$A4/expected.tsv"
[ "$UNTRACKED_N" -eq 1 ] && ok "tracked/untracked classification finds 1 UNTRACKED DEL" || bad "tracked/untracked classification finds 1 UNTRACKED DEL"
bash "$A4/rmlint.sh" -d -p >/dev/null 2>&1
EXEC_RC=$?
[ "$EXEC_RC" -eq 0 ] && ok "delete script exits 0" || bad "delete script exits 0"
[ ! -e "$A4/rmlint.sh" ] && ok "rmlint.sh self-deleted" || bad "rmlint.sh self-deleted"
[ -e "$A4/rmlint.json" ] && ok "rmlint.json retained for Diff Gate" || bad "rmlint.json retained for Diff Gate"
[ ! -e "$P4/docs/report_copy.md" ] && ok "tracked duplicate removed" || bad "tracked duplicate removed"
[ ! -e "$P4/docs/untracked_extra.md" ] && ok "untracked duplicate removed" || bad "untracked duplicate removed"
[ ! -e "$P4/notes/todo (1).txt" ] && ok "duplicate with spaces/parentheses removed" || bad "duplicate with spaces/parentheses removed"
[ -e "$P4/docs/report.md" ] && [ -e "$P4/notes/todo.txt" ] && ok "originals kept" || bad "originals kept"
[ -e "$P4/empty.txt" ] && [ -d "$P4/empty_dir" ] && ok "empty file and empty dir untouched (-T df)" || bad "empty file and empty dir untouched (-T df)"
[ -e "$P4/.hidden/h1.txt" ] && [ -e "$P4/.hidden/h2.txt" ] && ok "hidden files untouched" || bad "hidden files untouched"
VALIDATE_OUT="$(bash "$VALID" "$REPO" "$BASE" "$A4/baseline.diff" "$A4/expected.tsv" delete 2>&1)"; VRC=$?
[ "$VRC" -eq 0 ] && ok "Diff Gate validator PASS on expected deletion" || { bad "Diff Gate validator PASS on expected deletion"; echo "$VALIDATE_OUT"; }
check "current branch is the Safety Branch" bash -c "[ \"\$(git -C '$REPO' branch --show-current)\" = '$SAFE_BRANCH' ]"
check "security branch left uncommitted (HEAD == BASE)" bash -c "[ \"\$(git -C '$REPO' rev-parse HEAD)\" = '$BASE' ]"
rm -rf -- "$A4"
[ ! -e "$A4" ] && ok "AUDIT removed after PASS (rm -rf equivalent to rm -f rmlint.json rmlint.sh)" || bad "AUDIT removed after PASS"

echo
echo "== Handlers, link verification, duplicate dirs =="
H="$WORK/handlers"; mkdir -p "$H"
printf 'handler-dup\n' > "$H/a.txt"; printf 'handler-dup\n' > "$H/b.txt"
touch -d '2020-01-01' "$H/a.txt"; touch -d '2020-01-02' "$H/b.txt"
AH="$(new_audit)"
rmlint -T df -a sha256 -S mla -c 'sh:handler=remove' -o "json:$AH/rmlint.json" -o "sh:$AH/rmlint.sh" "$H" >/dev/null 2>&1
check "handler=remove emits remove_cmd line" bash -c "grep -qE '^remove_cmd +' '$AH/rmlint.sh'"
AH2="$(new_audit)"
rmlint -T df -a sha256 -S mla -c 'sh:handler=hardlink' -o "json:$AH2/rmlint.json" -o "sh:$AH2/rmlint.sh" "$H" >/dev/null 2>&1
check "handler=hardlink emits cp_hardlink line" bash -c "grep -qE '^cp_hardlink +' '$AH2/rmlint.sh'"
AH3="$(new_audit)"
rmlint -T df -a sha256 -S mla -c 'sh:rm' -o "json:$AH3/rmlint.json" -o "sh:$AH3/rmlint.sh" "$H" >/dev/null 2>&1
[ ! -e "$AH3/rmlint.sh" ] && ok "invalid sh:rm key writes no sh script" || bad "invalid sh:rm key writes no sh script"
AH4="$(new_audit)"
rmlint -T df -a sha256 -S mla -c 'sh:handler=reflink' -o "json:$AH4/rmlint.json" -o "sh:$AH4/rmlint.sh" "$H" >/dev/null 2>&1
EMITTED="$(cat "$AH4"/rmlint.sh | grep -cE '^(cp_hardlink|cp_reflink) ' || true)"
if [ "$EMITTED" -eq 0 ]; then
  ok "reflink handler emits 0 commands on this filesystem (as verified)"
  jq -r '.[1:-1][] | select(.type == "duplicate_file" and (.is_original | not)) | .path' "$AH4/rmlint.json" > "$AH4/pairs.tsv"
  if bash "$VERIFY" reflink "$AH4/pairs.tsv" >/dev/null 2>&1; then bad "verify_link_pairs rejects no-op reflink"; else ok "verify_link_pairs rejects no-op reflink"; fi
else
  ok "reflink emitted $EMITTED commands (reflink-capable filesystem)"
fi

# duplicate dir delete + validator prefix
DD="$WORK/p-dirsdup"; mkdir -p "$DD/a" "$DD/b"; init_repo "$DD"
printf 'X\n' > "$DD/a/doc.txt"; printf 'Y\n' > "$DD/a/note.txt"
printf 'X\n' > "$DD/b/doc.txt"; printf 'Y\n' > "$DD/b/note.txt"
git -C "$DD" add -A && git -C "$DD" commit -qm base
touch -d '2020-01-01' "$DD/a/doc.txt" "$DD/a/note.txt"; touch -d '2020-01-02' "$DD/b/doc.txt" "$DD/b/note.txt"
ADD2="$(new_audit)"; DBASE="$(git -C "$DD" rev-parse HEAD)"
git -C "$DD" diff --name-status --no-renames "$DBASE" > "$ADD2/baseline.diff"
git -C "$DD" switch -q -c "rmlint-dedupe/test-dirs-$$"
rmlint -T df,dd -D -a sha256 -S mla -c 'sh:handler=remove' -o "json:$ADD2/rmlint.json" -o "sh:$ADD2/rmlint.sh" "$DD" >/dev/null 2>&1
jq -r '.[1:-1][] | select((.type == "duplicate_file" or .type == "duplicate_dir") and (.is_original | not)) | [.type, .path] | @tsv' "$ADD2/rmlint.json" > "$ADD2/expected.tsv"
bash "$ADD2/rmlint.sh" -d -p >/dev/null 2>&1
[ ! -e "$DD/b" ] && ok "-D delete removes duplicate directory b" || bad "-D delete removes duplicate directory b"
bash "$VALID" "$DD" "$DBASE" "$ADD2/baseline.diff" "$ADD2/expected.tsv" delete >/dev/null 2>&1
[ $? -eq 0 ] && ok "Diff Gate validator accepts deletions inside expected duplicate_dir" || bad "Diff Gate validator accepts deletions inside expected duplicate_dir"

# -D + hardlink runtime turns dir into symlink (danger verified)
DL="$WORK/p-dirlink"; mkdir -p "$DL/a" "$DL/b"
printf 'X\n' > "$DL/a/doc.txt"; printf 'X\n' > "$DL/b/doc.txt"
touch -d '2020-01-01' "$DL/a/doc.txt"; touch -d '2020-01-02' "$DL/b/doc.txt"
ADL="$(new_audit)"
rmlint -T df,dd -D -a sha256 -S mla -c 'sh:handler=hardlink' -o "json:$ADL/rmlint.json" -o "sh:$ADL/rmlint.sh" "$DL" >/dev/null 2>&1
bash "$ADL/rmlint.sh" -d -p >/dev/null 2>&1
if [ -L "$DL/b" ]; then ok "-D + link handler falls back to symlink (why -D is delete-only)"; else bad "-D + link handler falls back to symlink (why -D is delete-only)"; fi

# hardlink behavior on this platform (Android blocks ln)
HL="$WORK/p-hardlinklink"; mkdir -p "$HL"; printf 'hl\n' > "$HL/x.txt"
if ln "$HL/x.txt" "$HL/probe.link" >/dev/null 2>&1; then
  ok "hardlinks supported on this filesystem (failure-path test skipped)"
else
  ok "hardlinks blocked on this filesystem (expected on Termux/Android)"
  rm -f "$HL/probe.link"
  HL2="$WORK/p-hardlink"; mkdir -p "$HL2"
  printf 'hl-dup\n' > "$HL2/a.txt"; printf 'hl-dup\n' > "$HL2/b.txt"
  touch -d '2020-01-01' "$HL2/a.txt"; touch -d '2020-01-02' "$HL2/b.txt"
  AHL="$(new_audit)"
  rmlint -T df -a sha256 -S mla -c 'sh:handler=hardlink' -o "json:$AHL/rmlint.json" -o "sh:$AHL/rmlint.sh" "$HL2" >/dev/null 2>&1
  bash "$AHL/rmlint.sh" -d -p >/dev/null 2>&1; HARC=$?
  [ "$HARC" -ne 0 ] && ok "hardlink script fails nonzero when ln is blocked" || bad "hardlink script fails nonzero when ln is blocked"
  [ -e "$HL2/b.txt" ] && ok "failed hardlink restores duplicate b.txt" || bad "failed hardlink restores duplicate b.txt"
  jq -r '.[1:-1][] | select(.type == "duplicate_file" and (.is_original | not)) | .path' "$AHL/rmlint.json" > "$AHL/pairs.tsv"
  jq -r '.[1:-1][] | select(.type == "duplicate_file" and .is_original) | .path' "$AHL/rmlint.json" > "$AHL/origs.tsv"
  paste "$AHL/pairs.tsv" "$AHL/origs.tsv" > "$AHL/pairs_join.tsv"
  if bash "$VERIFY" hardlink "$AHL/pairs_join.tsv" >/dev/null 2>&1; then bad "verify_link_pairs rejects non-linked hardlink"; else ok "verify_link_pairs rejects non-linked hardlink"; fi
fi

echo
echo "== Validator negative cases and post-cleanup mv -vn =="
VT="$WORK/validator-tests"; mkdir -p "$VT"; init_repo "$VT"
printf 'same\n' > "$VT/a.txt"; printf 'same\n' > "$VT/b.txt"; printf 'unique\n' > "$VT/c.txt"
git -C "$VT" add -A && git -C "$VT" commit -qm base
VBASE="$(git -C "$VT" rev-parse HEAD)"
git -C "$VT" diff --name-status --no-renames "$VBASE" > "$VT/baseline.diff"
: > "$VT/exp_empty.tsv"
check "validator report unchanged PASS" bash -c "bash '$VALID' '$VT' '$VBASE' '$VT/baseline.diff' '$VT/exp_empty.tsv' report"
printf 'tampered\n' > "$VT/c.txt"
if bash "$VALID" "$VT" "$VBASE" "$VT/baseline.diff" "$VT/exp_empty.tsv" report >/dev/null 2>&1; then bad "validator report detects unexpected modification"; else ok "validator report detects unexpected modification"; fi
git -C "$VT" restore --source="$VBASE" -- c.txt
printf 'duplicate_file\t%s\n' "$VT/b.txt" > "$VT/exp_b.tsv"
rm "$VT/b.txt"
check "validator delete expected b.txt PASS" bash -c "bash '$VALID' '$VT' '$VBASE' '$VT/baseline.diff' '$VT/exp_b.tsv' delete"
rm "$VT/c.txt"
if bash "$VALID" "$VT" "$VBASE" "$VT/baseline.diff" "$VT/exp_b.tsv" delete >/dev/null 2>&1; then bad "validator detects unexpected deletion c.txt"; else ok "validator detects unexpected deletion c.txt"; fi
git -C "$VT" restore --source="$VBASE" -- b.txt c.txt
if bash "$VALID" "$VT" "$VBASE" "$VT/baseline.diff" "$VT/exp_b.tsv" delete >/dev/null 2>&1; then bad "validator detects expected path still exists"; else ok "validator detects expected path still exists"; fi
printf 'dirty-before\n' > "$VT/c.txt"
git -C "$VT" diff --name-status --no-renames "$VBASE" > "$VT/baseline_dirty.diff"
rm "$VT/b.txt"
check "validator subtracts pre-existing dirty baseline (report/rollback safety)" bash -c "bash '$VALID' '$VT' '$VBASE' '$VT/baseline_dirty.diff' '$VT/exp_b.tsv' delete"
if bash "$VALID" "$VT" "$VBASE" "$VT/baseline.diff" "$VT/exp_b.tsv" bogus >/dev/null 2>&1; then bad "validator invalid mode exits nonzero"; else ok "validator invalid mode exits nonzero"; fi

MV="$WORK/mvtest"; mkdir -p "$MV"
printf 'keep-original\n' > "$MV/keep.md"; printf 'different\n' > "$MV/keep.md.txt"; printf 'unique\n' > "$MV/other.md.txt"
( cd "$MV" && for f in *.md.txt; do [ -e "$f" ] || continue; mv -vn -- "$f" "${f%.txt}"; done ) >/dev/null 2>&1
[ "$(cat "$MV/keep.md")" = "keep-original" ] && [ -e "$MV/keep.md.txt" ] && ok "mv -vn never overwrites existing .md (no-clobber)" || bad "mv -vn never overwrites existing .md (no-clobber)"
[ -e "$MV/other.md" ] && ok "mv -vn renames when .md target is absent" || bad "mv -vn renames when .md target is absent"

# zsh path-variable pitfall is documented; verify loop variable names in skill do not use `path`
check "SKILL.md avoids zsh-reserved variable name in read loops" bash -c "! grep -qE 'read -r [a-z]+ path\\b' '$SKILL/SKILL.md'"

echo
echo "======================================"
echo "PASS=$PASS FAIL=$FAIL"
if [ "$FAIL" -gt 0 ]; then
  printf 'Failed tests:\n'
  for t in "${FAILED_TESTS[@]}"; do printf '  - %s\n' "$t"; done
  exit 1
fi
exit 0

---
name: rmlint-deduplication
description: Use when asked to find or remove duplicate files or directories, reclaim disk space, deduplicate a folder, hardlink or reflink identical copies, or when rmlint is mentioned. Also use before deleting or replacing files that may share identical bytes (copies, `.bak`/`.txt` twins, duplicate folder trees).
license: MIT
---

# rmlint Deduplication

`rmlint` is read-only during analysis: it hashes files and writes `rmlint.json` and `rmlint.sh`. Only the generated shell script mutates files. This skill wraps that script in three gates — **Safety Branch → Audit Gate → Diff Gate** — so a fragile or literal reading cannot skip the safety check. Work is prompt-driven, not a blind command dump: classify, present impact, then act.

## Operating rules

1. **Hash-first truth.** Always pass `-a sha256`. Deduplication compares file bytes, never names, extensions, or download counters (`(1)`, `(2)`).
2. **Duplicates only.** Always pass `-T df` (add `,dd` only with `-D`). 0-byte files are excluded from duplicate matching by default (`-s 1`); without `-T df`, the default lint types also match empty files, empty directories, bad symlinks and bad IDs (verified) — never touch those in a deduplication run.
3. **No unapproved mutation.** Scanning is always safe. `rmlint.sh` runs only when the user's request explicitly names a mutating action (`delete`/`remove`, `hardlink`, `reflink`) or they confirm after the Audit Gate. "Find", "scan", "deduplicate" and "clean up duplicates" without an action word are **report-only**. The agent never runs `./rmlint.sh` on its own; interactive `-i` is handed to the user.
4. **Artifacts outside the scanned tree.** Each run writes `rmlint.json` and `rmlint.sh` into a fresh `$AUDIT` directory created with `mktemp -d`, never into the target directory, and never reuses artifact paths across runs. Remove `$AUDIT` only after the Diff Gate passes; cleanup deletes both artifacts (`rm -rf "$AUDIT"` ≡ `rm -f rmlint.json rmlint.sh` + scratch files).
5. **Git gates are mandatory.** Inside a git work tree, create a Safety Branch before the scan (the pre-run backup) and run the Diff Gate after execution — even for report-only runs (diff must show no changes). Mutation requires a clean tracked working tree, and deleting any UNTRACKED path requires confirmation after the audit. Outside git, report-only proceeds with a warning; mutation stops for explicit user consent because git cannot restore untracked files.
6. **Never scan `/`, `/system`, or a whole home directory** without a path the user explicitly gave. Leave hidden files ignored by default. Never add `-r` on a git work tree: it traverses `.git/`; if hidden files are required, exclude `.git`, `.hg`, `.svn` (see reference).

## Process

### Step 0 — Safety Branch (before any rmlint run)

```bash
DIR="$(realpath "$TARGET_DIR")"
TMPROOT="${TMPDIR:-${PREFIX:+$PREFIX/tmp}}"; TMPROOT="${TMPROOT:-/tmp}"
mkdir -p "$TMPROOT"
AUDIT="$(mktemp -d "$TMPROOT/rmlint-audit.XXXXXX")"
case "$AUDIT" in "$DIR"/*) echo "STOP: AUDIT is inside target; set TMPDIR elsewhere"; exit 1 ;; esac

REPO="$(git -C "$DIR" rev-parse --show-toplevel 2>/dev/null || true)"
if [ -n "$REPO" ]; then
  BASE="$(git -C "$REPO" rev-parse HEAD)"
  START_BRANCH="$(git -C "$REPO" branch --show-current)"   # empty = detached HEAD
  git -C "$REPO" status --porcelain=v1 > "$AUDIT/baseline.status"
  git -C "$REPO" -c core.quotePath=false diff --name-status --no-renames "$BASE" > "$AUDIT/baseline.diff"
  SAFE_BRANCH="rmlint-dedupe/$(date +%Y%m%d-%H%M%S)-$$"
  git -C "$REPO" switch -c "$SAFE_BRANCH"
fi
```

- Pre-existing dirty changes stay untouched and are recorded in `baseline.diff`; the Diff Gate subtracts them. Never stash, reset, clean, or commit them.
- `$AUDIT/baseline.diff` non-empty means the tracked working tree is dirty. Report-only may run dirty; a mutating action must STOP and ask the user to commit or stash first.
- Git restores **tracked files only**: mark expected paths not matched by `git ls-files --error-unmatch` as `UNTRACKED` in the Audit Gate; deleting them has no git recovery.
- If `$REPO` is empty: report-only continues with warning "no git worktree — no recovery for mutations"; any mutating request STOPs and asks the user (offer `git init` only if they explicitly choose it).

Done when: `$AUDIT` exists outside `$DIR`, and either `$SAFE_BRANCH` + `$BASE` are recorded or the run is report-only with the no-git warning shown.

### Step 1 — Classify topology and action

Pick one **topology** (`OUT_JSON="json:$AUDIT/rmlint.json"`, `OUT_SH="sh:$AUDIT/rmlint.sh"`):

| Mode | Use when | Scan command |
| :--- | :--- | :--- |
| **A. Flat** | only files directly in `$DIR`; ignore subdirectories | `rmlint -T df -a sha256 -d 1 -S mla -o "$OUT_JSON" -o "$OUT_SH" "$DIR"` |
| **B. Global** | deduplicate `$DIR` recursively across folders | `rmlint -T df -a sha256 -S mla -o "$OUT_JSON" -o "$OUT_SH" "$DIR"` |
| **C. Per-folder isolated** | recurse, but compare files only within the same folder | bash loop below |
| **D. Protected master** | keep `$MASTER_DIR` untouched; only act on files in `$TARGET_DIR` that exist in master | `rmlint -T df -a sha256 -S mla -k -m -o "$OUT_JSON" -o "$OUT_SH" "$TARGET_DIR" // "$MASTER_DIR"` |

Mode C (writes one `sub-N.json` / `sub-N.sh` pair per folder into `$AUDIT`; hidden folders such as `.git` are pruned):

```bash
bash -c '
  AUDIT="$1"; DIR="$2"; n=0
  { printf "%s\0" "$DIR"; find "$DIR" -mindepth 1 -name ".*" -prune -o -type d -print0; } |
  while IFS= read -r -d "" d; do
    n=$((n + 1))
    rmlint -T df -a sha256 -d 1 -S mla \
      -o "json:$AUDIT/sub-$n.json" -o "sh:$AUDIT/sub-$n.sh" "$d"
  done
' _ "$AUDIT" "$DIR"
```

Pick one **action** and append its flag to the scan command:

| Action | Meaning | Flag to append |
| :--- | :--- | :--- |
| **report** (default) | scan and audit only; no files change | none |
| **delete** | remove duplicate files permanently | `-c 'sh:handler=remove'` |
| **hardlink** | replace duplicate with a hardlink to the original; same filesystem only | `-c 'sh:handler=hardlink'` |
| **reflink** | share blocks with the original; reflink-capable filesystem only (e.g. Btrfs, XFS) | `-c 'sh:handler=reflink'` |
| **duplicate dirs** | whole-tree duplicate folders | add `-D -T "df,dd"`; **delete only** (`-c 'sh:handler=remove'`) |

- `-D` implies `--partial-hidden` and sees symlinks; link handlers fall back to symlink for duplicate directories at runtime (verified — a hardlink/reflink run turns the duplicate folder into a symlink). Never combine `-D` with link actions, never use it on a git work tree root or system paths, and never modify the tree while it runs.
- Ranking default `-S mla`: `m` keeps the oldest file (mtime ascending), `l` breaks ties by shortest basename (so `doc.md` beats `doc.md.txt` / `doc (1).md`), and `a` adds a deterministic alphabetical final tie-break (verified: `-S ml` alone chose arbitrarily on identical timestamps). Other retention letters only when asked: `M` newest, `d` closest to root, `p` first path; `//` protects a master directory. Details and filters are in `references/rmlint-reference.md`.
- **Preview / interactive:** `rmlint -T df -a sha256 -d 1 -S mla -o fdupes:stdout "$DIR"` prints grouped pairs with no artifacts (use the topology's flags; `-d 1` only for flat). A preview never replaces the JSON Audit Gate; interactive delete is in Step 4.
- If the chosen action is mutating and `$AUDIT/baseline.diff` is non-empty, STOP before scanning: ask the user to commit or stash their tracked changes first. Never stash or commit for them.
- Ask the user only for a missing critical choice (topology, action, master path). Present the recommended option first. Never invent authorization.

Done when: topology and action are chosen; the action is `report` or the user's message explicitly names a mutating action; a mutating run has an empty `baseline.diff`.

### Step 2 — Scan (read-only)

1. Resolve every path to absolute (`realpath`); make sure `$DIR` is not `/`, `/system`, or an unapproved home directory.
2. Run the exact command for the chosen topology with the action flag appended. For mode C, run the bash loop.
3. Stop on nonzero exit status; do not proceed to audit.

Done when: all JSON and SH outputs exist in `$AUDIT` (single `rmlint.json` or `sub-*.json`) and nothing was written inside `$DIR`.

### Step 3 — Audit Gate (mandatory before any execution)

Parse the footer and run the mandatory read query (`[]` is required; `.[1:-1]` alone is an array and jq errors). For mode C, run against each `sub-*.json`.

```bash
jq '.[-1] | {aborted, total_files, ignored_files, ignored_folders, duplicates, duplicate_sets, total_lint_size}' "$AUDIT/rmlint.json"

jq '.[1:-1][] | select(.path != null) | {manter: .is_original, sha256: .checksum, tamanho: .size, arquivo: .path}' "$AUDIT/rmlint.json"
```

- If any footer has `"aborted": true`, STOP: the scan is incomplete; clean `$AUDIT` and report the problem.
- Footer stats are `duplicate_sets`, `duplicates` (the count the draft called `total_lint_count`; **that field does not exist**), and `total_lint_size` (reclaimable bytes). Ignore any record whose `type` is not `duplicate_file` or `duplicate_dir`.
- Originals are native in the JSON: `"is_original": true` = original selected by ranking (`-S mla`, normally the oldest) → KEEP; `false` = duplicate → act.
- Never pass `-c json:print_originals=true`: invalid key, error, no JSON written, exit 1. Valid JSON keys: `no_header`, `no_footer`, `no_body`, `oneline`, `unique`, `traversed`.

Build the expected set for the Diff Gate and the duplicate→original pairs for link verification:

```bash
: > "$AUDIT/expected.tsv"; : > "$AUDIT/pairs.tsv"
for j in "$AUDIT"/*.json; do
  jq -r '.[1:-1][] | select((.type == "duplicate_file" or .type == "duplicate_dir") and (.is_original | not)) | [.type, .path] | @tsv' "$j" >> "$AUDIT/expected.tsv"
  jq -r '
    [ .[1:-1][] | select(.type == "duplicate_file") ] as $f
    | $f[] | select(.is_original | not) as $d
    | ([ $f[] | select(.is_original and .checksum == $d.checksum) | .path ][0]) as $o
    | select($o != null) | [$d.path, $o] | @tsv
  ' "$j" >> "$AUDIT/pairs.tsv"
done
```

For each expected path, when `$REPO` is set, check `git ls-files --error-unmatch` (use variable names `kind`/`p`, never `path` — in zsh `path` is tied to `PATH`):

```bash
if [ -n "$REPO" ]; then
  while IFS=$'\t' read -r kind p; do
    rel="${p#"$REPO"/}"
    if git -C "$REPO" ls-files --error-unmatch -- "$rel" >/dev/null 2>&1; then
      echo "tracked   $kind $p"
    else
      echo "UNTRACKED $kind $p"
    fi
  done < "$AUDIT/expected.tsv"
fi
```

Show the user:

```markdown
## rmlint audit — <DIR> (<topology>, action=<action>)
- Duplicate sets: N · paths to act on: N · reclaimable: X bytes
- KEEP/DEL list (exact paths)
- Git: repo=<REPO> branch=<SAFE_BRANCH> base=<BASE> · tracked DEL: T · UNTRACKED DEL: U
- Nothing has been changed yet.
```

**Gate decision:** If the action is `report`, or the user has not explicitly authorized the mutating action, STOP here and show the audit. Ask one closing question: "Reply `delete`, `hardlink`, or `reflink` to apply; nothing has been changed." Continue to Step 4 only when the action is mutating and explicitly authorized. **UNTRACKED DEL > 0:** always STOP and ask for confirmation after the audit, even when the action was already named — list the untracked paths; git cannot restore them.

Done when: `aborted` is false everywhere, `expected.tsv` and `pairs.tsv` exist, the audit above was shown, and any UNTRACKED deletions were confirmed.

### Step 4 — Execute (only after Audit Gate + explicit authorization)

**Link actions (`hardlink`/`reflink`):** rmlint emits a link command only when the handler is supported for that pair; cross-device hardlinks and unsupported reflink filesystems emit nothing. Before running, count emitted actions:

```bash
EXPECTED_N=$(wc -l < "$AUDIT/expected.tsv")
EMITTED_N=$(cat "$AUDIT"/*.sh | grep -cE '^(cp_hardlink|cp_reflink) ' || true)
echo "expected=$EXPECTED_N emitted=$EMITTED_N"
```

If `EMITTED_N` is 0, STOP: the filesystem/device supports none of those links; nothing can be applied. Report and clean `$AUDIT`. If `0 < EMITTED_N < EXPECTED_N`, tell the user which paths will not be linked and why (cross-device or unsupported filesystem).

```bash
bash "$AUDIT/rmlint.sh" -d -p
```

- Mode C: `for sh in "$AUDIT"/sub-*.sh; do bash "$sh" -d -p || break; done` — stop on first failure.
- `rmlint.sh -d` skips its own confirmation (the Audit Gate replaced it); `-p` re-checks that each duplicate is still byte-identical before acting. Do not confuse these with `rmlint -d 1` (max depth) or `rmlint -p` (byte-by-byte algorithm).
- If the script exits nonzero (e.g. hardlinks are forbidden by the platform, as on Android app storage), stop, keep `$AUDIT`, and report. rmlint restores the renamed duplicate on failure; do not improvise a workaround.
- **Interactive delete (only when asked):** never answer prompts or pipe input. Keep `$AUDIT` and hand the user `bash "$AUDIT/rmlint.sh" -d -i -p` (`-i` asks `rm -ri` per file; `-d` only skips the informational pause). Resume at Step 5; the script self-deletes, JSON stays.
- Never edit `rmlint.sh` and never run it without `-d -p`; it deletes itself when done and `rmlint.json` stays in `$AUDIT`.
- Link actions only — verify the outcome (git cannot see inode/extent changes):
  ```bash
  bash scripts/verify_link_pairs.sh hardlink "$AUDIT/pairs.tsv"   # or: reflink
  ```
  Record the `SUMMARY` line. Any `bad` or `unverified` path was **not confirmed linked**; report it as not applied, never as success.

Done when: every script ran and exited 0; for link actions, the emitted-action count was checked and `verify_link_pairs.sh` output (`ok/bad/unverified`) is recorded.

### Step 5 — Diff Gate (mandatory after execution)

```bash
if [ -n "$REPO" ]; then
  ACTION_MODE="delete"   # report | delete | link (hardlink and reflink use link)
  bash scripts/validate_git_diff.sh "$REPO" "$BASE" "$AUDIT/baseline.diff" "$AUDIT/expected.tsv" "$ACTION_MODE"
  git -C "$REPO" diff --stat --no-renames "$BASE"
fi
```

Run the bundled validator from the skill directory. Exit codes: `0` = PASS, `1` = FAIL, `2` = usage/setup error (not a pass).

- **PASS**: every new tracked change is an expected `delete` path (exact file or inside a `duplicate_dir`), or there are no new tracked changes for `link`/`report`; expected paths are gone for delete and present for link. Git PASS proves only that no unapproved tracked content changed — Step 4's link check proves whether links actually happened. Changes stay uncommitted on `$SAFE_BRANCH` for the user to review, commit, or merge. Never push, merge, commit, or delete the branch automatically.
- **FAIL**: show unexpected paths, keep `$AUDIT`, and give rollback commands:
  ```bash
  git -C "$REPO" restore --source="$BASE" -- <changed paths>
  git -C "$REPO" switch "$START_BRANCH"   # if START_BRANCH is not empty
  git -C "$REPO" branch -D "$SAFE_BRANCH"
  ```
  Git cannot restore untracked files — flag them separately and tell the user.
- **No git repo**: print `Diff Gate: N/A (no git worktree)`; verify expected delete paths are gone / link paths still exist, and state that no git validation exists.

Done when: the validator verdict is shown with branch and diff stat, or the FAIL rollback was reported.

### Step 6 — Clean workspace and report

- PASS or report-only: `rm -rf -- "$AUDIT"` (ensure `$AUDIT` is non-empty). This removes both artifacts (`rmlint.json`, `rmlint.sh`) and scratch files; never rerun into existing artifact paths — each run uses a fresh `$AUDIT`. Pre-existing `rmlint.*` in `$DIR` were not created by this run: leave them and tell the user.
- FAIL, aborted scan, or action error: keep `$AUDIT` for forensics and print its path.
- Always report in this structure:

```markdown
## rmlint result
- Target: <DIR> · topology: <A/B/C/D> · action: <report/delete/hardlink/reflink>
- Found: <duplicate_sets> sets · <duplicates> duplicates · <total_lint_size> reclaimable bytes
- Executed: <none | rmlint.sh -d -p on N script(s)> · link check: <n/a | ok N/N | not applied N/M>
- Git: <PASS/FAIL/N/A> · branch <SAFE_BRANCH> · base <BASE>
- Untracked DEL: <N> (not restorable by git)
- Artifacts: cleaned | kept at <AUDIT>
- Next: <nothing changed | review diff on branch, then commit/merge | rollback above>
```

Done when: report shown; `$AUDIT` cleaned after PASS/report or kept after FAIL; branch left unpushed and unmerged.

## Optional post-dedup extension cleanup (only when asked)

Run this only after rmlint removed the duplicates and the Diff Gate passed; never automatic. `-n`/`--no-clobber` guarantees an existing `.md` is never overwritten, and every variable is quoted:

```bash
for f in *.md.txt; do
  [ -e "$f" ] || continue
  mv -vn -- "$f" "${f%.txt}"
done
```

Verified: renames only when the `.md` target is absent; an existing target is never overwritten. Root-level loop only; if tracked, show the resulting diff to the user.

## Red flags — STOP and fix before continuing

| Rationalization | Reality |
| :--- | :--- |
| "The user said 'deduplicate', so I can delete." | "Deduplicate/find/scan" is report-only. Only an explicit `delete`, `hardlink`, or `reflink` authorizes mutation. |
| "rmlint is read-only, so the branch and diff can wait." | The generated script mutates files and untracked files have no git recovery. Safety Branch before, Diff Gate after. |
| "The user's uncommitted edits will be fine on the branch." | Git only restores the last commit. Mutating on a dirty tracked tree risks losing edits; stop and ask to commit or stash first. |
| "`-H` includes hidden files" / "`-e` includes empty files" / "`-q` quiets rmlint." | `-H` shows the man page; hidden is `-r` (traverses `.git/`). `-e` matches extensions; empty files need `-T df --size 0`. `-q` is clamp-low; quiet is `-V`. |
| "`-c sh:rm` deletes" / "`-c sh:hardlink` only hardlinks." | `sh:rm` is invalid. Use `sh:handler=remove`; `sh:hardlink` is a preset with symlink fallback. |
| "Run the script first, show `rmlint.json` afterward." | Audit Gate comes before execution; the audit JSON is already on disk from the read-only scan. |
| "`./rmlint.sh -d` cleans up `rmlint.json` too." | The script deletes only itself. Remove `$AUDIT` yourself after the Diff Gate. |
| "Keep `rmlint.json` in the folder for the next scan." | The next scan would hash old artifacts. All outputs live in `$AUDIT` outside `$DIR`. |
| "Git will restore it anyway." | Only tracked files. UNTRACKED deletions are permanent; surface them before executing and confirm. |
| "The link action succeeded — the script exited 0 / git passed." | Handlers silently emit nothing on unsupported filesystems. Require emitted count > 0 and `verify_link_pairs.sh` `ok` for every pair. |
| "Skip `-p`, the scan just ran." | A file can change between scan and execution. Always run `rmlint.sh -d -p`. |
| "I'll answer the `-i` prompts myself with piped input." | `-i` is human-in-the-loop: hand the exact command to the user, keep `$AUDIT`, and resume at the Diff Gate. |
| "0-byte files are always ignored by rmlint." | With `-T df` they are never reported; without it, default `defaults` DOES report empty files/dirs and the generated script deletes them (verified). |

## Reference (read when needed)

- `references/rmlint-reference.md` — flags, ranking, handlers, JSON schema, `rmlint.sh` options, filters, environment notes, corrected pitfalls.
- `scripts/validate_git_diff.sh` — Diff Gate validator.
- `scripts/verify_link_pairs.sh` — hardlink/reflink outcome verifier.
- Official docs: <https://rmlint.readthedocs.io/en/latest/rmlint.1.html> (same content as `/en/master/`; verified against rmlint 2.11.0 docs and develop source, plus live tests on rmlint 2.11.0).

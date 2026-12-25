# rmlint Reference (verified)

Sources: official docs <https://rmlint.readthedocs.io/en/latest/rmlint.1.html> and `/en/master/` (both rmlint 2.11.0, identical content), rmlint source (`lib/formats/json.c`, `lib/formats/sh.c`, `lib/formats/sh.sh`), and live tests with `rmlint 2.11.0+gfd20430e` on Termux/Android. Read the SKILL.md gates first; this file expands flags, ranking, handlers, JSON, and edge cases.

## 1. Core flags

| Flag | Meaning | Verified notes |
| :--- | :--- | :--- |
| `-a sha256` | Hash algorithm | Default is `blake2b`; `-a sha256` is valid. `-p` switches to byte-by-byte (`paranoid`). |
| `-T df` | Lint types | Default `defaults` also finds `emptyfile`, `emptydir`, `badlink`, `badids` (confirmed live). Always pass `-T df`; add `,dd` only with `-D`. Groups: `all`, `defaults`, `minimal`, `minimaldirs`, `none`. |
| `-d N` | Max depth | `-d 1` = files directly in the root only (flat, verified); `0`/unset = unlimited. |
| `-S mla` | Retention ranking | Oldest, then shortest basename, then alphabetical. See section 2. |
| `-r` | Include hidden files/dirs | Default `-R` ignores hidden. Verified: `-r` found `.h1`/`.h2`. Danger: traverses `.git/`. |
| `-H` | Show man page | NOT hidden. `-h` = short help. |
| `-V` | Quiet | Repeatable. `-v` = loud. `-q` is NOT quiet: it is `--clamp-low` (partial-file hashing). |
| `-e` | Match extension | NOT empty files. `-b` match basename, `-i` match basename without extension, `-B` unmatched basename, `-E`/`-I` disable. |
| `-s RANGE` | Size filter | Default `1` (≥ 1 byte). `1M`, `0-2M`, `2GB`; decimal `K/M/G`, binary `KB/MB/GB`. Empty files: `-T df --size 0`. |
| `-D` | Merge duplicate directories | Content-based equality regardless of layout; `-j` requires same layout. Implies `--partial-hidden` and `-@` (sees symlinks). Never modify the tree while it runs; avoid on git roots/system paths; `-c sh:clone` unsupported; link handlers fall back to symlink for dirs (verified). |
| `-j` | Honour directory layout | Only meaningful with `-D`. |
| `-k` / `-K` | Keep tagged / keep untagged | Tagged = after `//`. |
| `-m` / `-M` | Require tagged / untagged match | `-kM` and `-Km` are prohibited combinations. |
| `-x` / `-X` | No-crossdev (default `-X`) | Use `-x` to stay on one filesystem. |
| `-f` / `-F` / `-@` | Follow symlinks / ignore / see as links | Default `-@`. |
| `-l` / `--keep-hardlinked` / `-L` | Hardlink handling | Default treats hardlinked files as duplicates. |
| `-z` | Permission filter | e.g. `-z rw`. |
| `-t N`, `-u SIZE` | Threads, memory limit | Rarely needed. |
| `-g` / `-G` | Progress bar on/off | Default outputs include `pretty` and `summary`; `-g` replaces them with progressbar. |
| `-o SPEC` / `-O SPEC` | Set outputs / add output | `-o` overrides defaults (`sh:rmlint.sh pretty summary json:rmlint.json`). Use `-o json:PATH -o sh:PATH`. |
| `--replay FILE.json` | Re-output a previous scan | Ignores files whose mtime changed; traversal/hash options have no effect. |
| `--equal A B` | Compare content | Exit 0 if equal; works on dirs. |
| `--is-reflink A B` | Test reflink | Exit 0 = reflinked; 1 = not; 3 not regular; 4 size; 5 maybe/fiemap unreadable; 8 hardlinked; 11 error. Android returned 5 even for unlinked files. |
| `--dedupe SRC DST` | Kernel extent sharing | Used by the `clone` handler. |

## 2. Ranking letters (`-S`)

Concatenate letters; earlier letters win. Default is `pOma`. `//`-tagged paths and first-named paths outrank `-S` tie-breakers.

| Letter | Keeps | Letter | Keeps |
| :--- | :--- | :--- | :--- |
| `m` | lowest mtime (oldest) | `M` | highest mtime (newest) |
| `a` | first basename alphabetically (case-insensitive) | `A` | last basename |
| `f` | first directory path alphabetically | `F` | last directory path |
| `p` | first named path | `P` | last named path |
| `d` | lowest path depth | `D` | highest path depth |
| `l` | shortest basename | `L` | longest basename |
| `r<regex>` | paths matching regex | `R<regex>` | paths not matching regex |
| `x<regex>` | basenames matching regex | `X<regex>` | basenames not matching regex |
| `h` / `H` | lowest / highest hardlink count | `o` / `O` | lowest / highest external hardlinks |

- Regex form: `-S 'x<.*\.md$>'` (basename) or `-S 'r<.*/src/.*>'` (path). Do not pass `-r '\.md$'` — `-r` is the hidden-files flag.
- The skill uses `-S mla`: `m` oldest, `l` shortest name, `a` alphabetical tie-break. Verified: on two linked files with identical mtime, `-S ml` arbitrarily kept `y.txt`, while `-S mla` deterministically kept `x.txt`.
- `l` helps `doc.md` beat `doc.md.txt` or `doc (1).md` when timestamps tie.

## 3. Action handlers (`-c sh:...`)

Valid config keys for the `sh` formatter (source): `handler`, `cmd`, `clone`, `link`, `hardlink`, `symlink`, `reflink`.

Valid handler tokens inside `handler=`: `clone`, `reflink`, `hardlink`, `symlink`, `cmd`, `remove`. They are tried in order until one succeeds. **`usercmd` is rejected by the binary** (`ERROR: usercmd is an invalid handler`), despite the manpage wording — use `cmd` plus `sh:cmd=...`.

Presets parsed by rmlint (source; manpage differs slightly on `link`):

| Flag | Handler chain |
| :--- | :--- |
| `-c sh:link` | `reflink,hardlink,symlink` (source; manpage says clone first) |
| `-c sh:clone` | `clone,reflink,hardlink,symlink` |
| `-c sh:reflink` | `reflink,hardlink,symlink` |
| `-c sh:hardlink` | `hardlink,symlink` |
| `-c sh:symlink` | `symlink` |
| no handler key | `cmd,remove` (remove when no `cmd` is set) |

The skill avoids presets because every preset except `symlink` silently falls back to replacing files with symlinks. Use explicit handlers:

| Skill action | Flag | Emitted command | Notes |
| :--- | :--- | :--- | :--- |
| delete | `-c 'sh:handler=remove'` | `remove_cmd` (`rm -rf`) | Default when no handler is configured. |
| hardlink | `-c 'sh:handler=hardlink'` | `cp_hardlink` | Emitted only when both files share a device. Runtime failure restores the moved duplicate. **Symlink fallback for duplicate directories.** |
| reflink | `-c 'sh:handler=reflink'` | `cp_reflink` | Emitted only when the filesystem supports reflink. Verified: on Termux/Android zero commands were emitted. **Symlink fallback for duplicate directories.** |
| custom | `-c 'sh:handler=cmd' -c 'sh:cmd=<shell>'` | `user_command` | `$1` = duplicate, `$2` = original. Example: `sh:cmd=mv -n -- "$1" /path/to/quarantine/`. |

- `-c sh:rm` is invalid (`ERROR: Invalid key 'rm' for formatter 'sh'`) and no `sh` output file is written. `sh:remove` is also not a config key.
- `-c 'sh:handler=clone,reflink,hardlink'` is a valid explicit chain without symlink fallback; rmlint emits only handlers applicable to each pair.
- `-D` duplicate directories: `cp_hardlink`/`cp_reflink` call `cp_symlink` at runtime for directories. Verified live: `-D -c 'sh:handler=hardlink'` turned `b/` into a symlink `b -> a`. Therefore `-D` is delete-only in this skill.

## 4. JSON output

Array: `[0]` = header, `[-1]` = footer, `.[1:-1]` = data records. Config keys (source): `no_header`, `no_footer`, `no_body`, `oneline`, `unique`, `traversed`. `-c json:print_originals=true` is rejected (`Invalid key`, no JSON written, exit 1).

Header fields: `description`, `cwd`, `args`, `version`, `rev`, `progress`, `checksum_type`, `merge_directories`.

Data fields: `id`, `type`, `progress`, `checksum` (when hashed), `path`, `size`, `depth`, `inode`, `disk_id`, `is_original`, `mtime`; plus `twins`, `parent_path`, `n_children` (dirs), `hardlink_of` when applicable.

Observed `type` values: `duplicate_file`, `duplicate_dir`, `emptyfile`, `emptydir`, `badlink`. Filter to `duplicate_file`/`duplicate_dir` even though `-T df` should prevent others.

Footer fields (exact): `aborted`, `progress`, `total_files`, `ignored_files`, `ignored_folders`, `duplicates`, `duplicate_sets`, `total_lint_size`. There is **no** `total_lint_count`.

```bash
jq '.[-1] | {aborted, duplicates, duplicate_sets, total_lint_size}' "$AUDIT/rmlint.json"
jq -r '.[1:-1][] | select(.type == "duplicate_file" or .type == "duplicate_dir") |
  [(if .is_original then "KEEP" else "DEL" end), .type, ((.checksum // "none")[0:12]), .path] | @tsv' \
  "$AUDIT/rmlint.json"
```

`checksum` is full SHA-256 hex for `-a sha256`; original and duplicates share the same checksum. `duplicates` counts paths to remove; `total_lint_size` is reclaimable bytes.

## 5. Generated `rmlint.sh` runtime options

From `lib/formats/sh.sh`; verified live:

| Option | Effect |
| :--- | :--- |
| `-d` | Do not ask for confirmation. |
| `-p` | Re-check each duplicate is still identical before acting (`cmp` for files, `rmlint -p --equal` for dirs). |
| `-x` | Keep `rmlint.sh` (do not self-delete). |
| `-n` | Dry run: print actions, modify nothing (implies `-d -x`). |
| `-c` | Clean up empty directories left behind by deletions. |
| `-q` | Do not show progress. |
| `-k` | Keep directory timestamps when deleting. |
| `-i` | Ask before each deletion. |
| `-f` | Keep going when a command fails. |
| `-r` | Allow dedupe on read-only btrfs snapshots (requires sudo). |
| `-h` | Usage. |

- Without `-d`, the script prints a warning and waits for input; empty input aborts. With `-d` it runs non-interactively.
- **Interactive (`-i`):** verified live. `bash rmlint.sh -i -p` prints the global "Type any string to continue" pause first, then calls `rm -ri` per duplicate (literal `rm` y/n prompts). `bash rmlint.sh -d -i -p` skips only the global pause and still asks per file: answering `y` removed the first duplicate, `n` kept the second. The agent must hand this command to the user and keep `$AUDIT`; interactive prompts are not piped.
- On completion the script deletes **only itself** (`rm -f -- rmlint.sh`). `rmlint.json` is never auto-deleted (verified after `-d -p`).
- `-p` cancelled one modified duplicate in testing (`Error: files no longer identical - cancelling...`), left the file and its new content intact, and the script still completed and self-deleted. Therefore exit 0 does not prove every action ran — the Diff Gate's expected-path state checks and `verify_link_pairs.sh` exist for that reason.
- Interesting `-d`/`-p` collisions: `rmlint -d 1` is max depth; `rmlint -p` is byte-by-byte. In `rmlint.sh` they mean no-confirm and equality re-check. Keep the two contexts separate.

## 6. Topology and filters

- **Flat** `-d 1`: verified to pair only files in the root of `$DIR`; subdirectory pairs and cross-folder twins were ignored.
- **Global**: verified to pair root and nested files by content across folders; ignored hidden files by default.
- **Per-folder isolated** (Mode C): verified with three folders: `d1` and `d2` deduplicated internally; a cross-folder twin (`d1/cross.txt` vs `d2/cross.txt`) was untouched; `.hidden/` was pruned by `find` and untouched. The loop writes `sub-N.json`/`sub-N.sh` into `$AUDIT`, never into the target. Requires GNU `find` (`-mindepth`, `-print0`) and bash (`read -d ""`).
- **Protected master** (Mode D): `-k -m "$TARGET" // "$MASTER"`. Verified: only `$TARGET` copies that matched `$MASTER` were marked DEL; the master file stayed original; internal-only target duplicates and master-only duplicates were excluded. `-k` keeps all tagged files; `-m` requires a tagged match.
- **Hidden files** (`-r`): verified hidden pairs are found and `.git` would be traversed. Safe explicit-files pattern (verified; `.git` internals were excluded, `.h1/.h2` and visible duplicates found):

  ```bash
  find "$DIR" \( -name .git -o -name .svn -o -name .hg \) -prune -o -type f -print0 |
    rmlint -T df -a sha256 -S mla -r -0 \
      -o "json:$AUDIT/rmlint.json" -o "sh:$AUDIT/rmlint.sh"
  ```

- **Quick preview without artifacts:** verified with `rmlint -T df -a sha256 -d 1 -S mla -o fdupes:stdout "$DIR"` — prints duplicate groups to stdout separated by blank lines (adjust flags for the topology). `-o` overrides defaults, so no `rmlint.json`/`rmlint.sh` is written; it is a preview, not an audit substitute.
- **Minimum size**: `-s 1M` skips smaller files. Empty files are not duplicates by default; `-T df --size 0` includes them (docs).
- **Exclusions/patterns** (`*.png`, etc.): rmlint has no include/exclude regex; pipe `find ... -print0 | rmlint -0 ...` (verified pattern above).
- **Optional post-pass extension rename** (never automatic; only when explicitly requested after the Diff Gate). The original draft snippet had missing `$` and quotes; corrected root-level loop:

  ```bash
  for f in *.md.txt; do
    [ -e "$f" ] || continue
    mv -vn -- "$f" "${f%.txt}"
  done
  ```

  Verified: renames `.md.txt` → `.md` only when the target is absent; when `keep.md` already existed, `mv -vn` left both `keep.md` and `keep.md.txt` untouched. Always quote `"$f"` and `"${f%.txt}"`.

## 7. Draft corrections (all verified)

| Draft claim | Verified reality |
| :--- | :--- |
| `-H` adds hidden files | `-H` shows the man page. Use `-r` (and never on a git work tree without pruning VCS dirs). |
| `-q` quiets warnings | `rmlint -V` is quiet; `rmlint -q` is `--clamp-low`. In `rmlint.sh`, `-q` hides progress. |
| `-e` includes empty files | `-e` is `--match-extension`. Empty files: `-T df --size 0`; default runs also report empty files/dirs/badlinks as other lint. |
| Default rmlint ignores 0-byte files | Hidden files are ignored by default, but 0-byte files are only skipped from duplicate matching (`-s 1`). Default `-T defaults` reports them as `emptyfile`/`emptydir` other lint and the generated script deletes them (verified: default `rmlint.sh` had `handle_emptyfile`/`handle_emptydir`). Skill mandates `-T df`, so they are never reported or touched. |
| Mandatory jq query `.[1:-1] \| select(.path != null) \| ...` | Fails: `Cannot index array with string ("path")` — `.[1:-1]` is an array. Correct: `.[1:-1][] \| select(.path != null) \| ...` (verified). |
| `-i` asks confirmation per file directly | `rmlint.sh -i` first shows the global "type any string" pause, then `rm -ri` per file. Use `-d -i -p` to skip the global pause while keeping per-file prompts; the agent hands this to the user (verified). |
| `-c sh:rm` / `-c sh:reflink` deletes/reflinks only | `sh:rm` is an invalid key and writes no script. `sh:reflink` is a preset with hardlink+symlink fallback; use `sh:handler=remove` / `sh:handler=reflink` / `sh:handler=hardlink`. |
| `-c sh:hardlink` is hardlink-only | Preset is `hardlink,symlink`; explicit `sh:handler=hardlink` still falls back to symlink for duplicate dirs at runtime. |
| `-S ml` is deterministic | On tied mtime+basename length, `-S ml` chose arbitrarily (`y.txt`); `-S mla` deterministically chose `x.txt`. |
| Regex rank `-r '\.md$'` | `-r` is hidden. Use `-S 'x<.*\.md$>'` (basename) or `-S 'r<regex>'` (path). |
| Footer has `total_lint_count` | Footer has `duplicates`, `duplicate_sets`, `total_lint_size`; no `total_lint_count`. |
| JSON config keys are `no_header`, `no_footer`, `oneline`, `unique` | Valid keys also include `no_body` and `traversed`; `print_originals` is invalid (error, no JSON, exit 1). |
| Default lint types only deduplicate | Default `defaults` finds empty files, empty dirs, bad symlinks and bad IDs too (confirmed live). Always add `-T df`. |
| `-S ml` commands did not scope lint type | Skill adds `-T df` to all commands. |
| `-D` is just another dedupe mode | Implies `--partial-hidden`, sees symlinks, link handlers turn duplicate dirs into symlinks; delete-only here. |
| Mode C writes `rmlint.json`/`rmlint.sh` in each directory | Pollutes the tree and re-hashes artifacts on rerun. Skill writes `sub-N.*` into `$AUDIT` and prunes hidden dirs. |
| Mode D command lacked master protection | Added `-k -m`; verified master files stay untouched and only matching target copies are DEL. |
| `./rmlint.sh -d` cleans `rmlint.json` | It deletes only itself; `rmlint.json` remains. Skill keeps everything in `$AUDIT` and cleans it after the Diff Gate. |
| `-o json:rmlint.json` / `-o sh:rmlint.sh` at scan root | Relative paths land in the cwd (often the scanned tree); always write to absolute `$AUDIT/...`. |
| Reflink listed APFS | Docs describe reflink-capable filesystems (e.g. Btrfs, XFS); do not promise APFS support. |
| Post-cleanup snippet `mv -vn -- "f" "{f%.txt}"` | Missing `$` and quoting. Corrected loop in section 6: `mv -vn -- "$f" "${f%.txt}"`; `-vn` no-clobber verified live. |
| No git workflow | Skill adds Safety Branch before, Diff Gate after, plus `validate_git_diff.sh`. |

## 8. Environment notes

- **zsh:** `path` is a special array tied to `PATH`. A loop `read -r type path` overwrites `PATH` and breaks command lookup (`bash: command not found`). Skill uses `kind`/`p`; validator uses `epath`/`rel`/`p`. Always run scripts with bash shebang or `bash script.sh`.
- **Android/Termux:** hardlinks cannot be created on app storage (`ln: Permission denied`); the generated `cp_hardlink` fails with exit 1 and restores the original duplicate name (no `.temp` left). `sh:handler=reflink` emits no commands (filesystem unsupported). `rmlint --is-reflink` returns 5 (fiemap unavailable) even for separate files. Report these as unsupported; never claim success.
- **Termux temp dir:** `/tmp` may not exist. Use `TMPDIR` or `$PREFIX/tmp`; both skill snippets do this.
- **GNU find:** mode C and hidden-file pruning use `-mindepth`, `-print0`, `-prune` (GNU findutils; present on Termux/Linux). On platforms without them, adapt carefully or stay with Mode A/B.
- **Paths with spaces/parentheses:** quoted throughout; live delete test covered `notes/todo (1).txt` and validator reported PASS.

## 9. Git finalization (only when the user asks)

```bash
# Keep the result: commit on the safety branch
git -C "$REPO" add -A
git -C "$REPO" commit -m "chore(rmlint): deduplicate <DIR>"
git -C "$REPO" switch "$START_BRANCH"
git -C "$REPO" merge --ff-only "$SAFE_BRANCH"

# Discard the result and return to the starting branch
git -C "$REPO" restore --source="$BASE" -- <newly changed tracked paths>
git -C "$REPO" switch "$START_BRANCH"   # if START_BRANCH is not empty
git -C "$REPO" branch -D "$SAFE_BRANCH"
```

- Mutating runs only start from a clean tracked tree (`baseline.diff` empty), so `restore --source="$BASE"` is safe for newly changed paths.
- Report-only runs on a dirty tree: baseline.diff subtraction in the validator keeps pre-existing edits from being blamed; do not restore pre-existing dirty paths.
- Never `git reset --hard`, `git clean`, or force-push from this skill.

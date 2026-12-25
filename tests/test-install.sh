#!/usr/bin/env bash
# Tests for install.sh across sh, bash and zsh (when available).
# Usage: bash tests/test-install.sh

set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INSTALL="$ROOT/install.sh"
SKILL_SRC="$ROOT/skills/rmlint-deduplication"

TMPROOT="${TMPDIR:-${PREFIX:+$PREFIX/tmp}}"
TMPROOT="${TMPROOT:-/tmp}"
mkdir -p "$TMPROOT"
WORK="$(mktemp -d "$TMPROOT/rmlint-install-tests.XXXXXX")"
trap 'rm -rf -- "$WORK"' EXIT

PASS=0
FAIL=0
declare -a FAILED_TESTS=()
ok() { PASS=$((PASS + 1)); printf 'ok   - %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); FAILED_TESTS+=("$1"); printf 'FAIL - %s\n' "$1"; }
check() { local desc="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$desc"; else bad "$desc"; fi; }
same_tree() { diff -r "$1" "$2" >/dev/null 2>&1; }

echo "== Syntax and shell availability =="
for shell_bin in sh bash zsh; do
  if command -v "$shell_bin" >/dev/null 2>&1; then
    if "$shell_bin" -n "$INSTALL" >/dev/null 2>&1; then
      ok "install.sh parses under $shell_bin -n"
    else
      bad "install.sh parses under $shell_bin -n"
    fi
  else
    printf 'skip - %s not installed\n' "$shell_bin"
  fi
done

echo
echo "== Install / update / uninstall under each shell =="
for shell_bin in sh bash zsh; do
  command -v "$shell_bin" >/dev/null 2>&1 || continue
  H="$WORK/home-$shell_bin"; mkdir -p "$H"
  if HOME="$H" "$shell_bin" "$INSTALL" --target universal >/dev/null 2>&1; then
    ok "[$shell_bin] install --target universal exits 0"
  else
    bad "[$shell_bin] install --target universal exits 0"
  fi
  DEST="$H/.agents/skills/rmlint-deduplication"
  [ -f "$DEST/SKILL.md" ] && ok "[$shell_bin] SKILL.md installed at universal path" || bad "[$shell_bin] SKILL.md installed at universal path"
  same_tree "$SKILL_SRC" "$DEST" && ok "[$shell_bin] installed tree matches source" || bad "[$shell_bin] installed tree matches source"
  [ -x "$DEST/scripts/validate_git_diff.sh" ] && ok "[$shell_bin] scripts are executable" || bad "[$shell_bin] scripts are executable"

  if HOME="$H" "$shell_bin" "$INSTALL" --target universal >/dev/null 2>&1; then
    bad "[$shell_bin] reinstall without --update is refused"
  else
    ok "[$shell_bin] reinstall without --update is refused"
  fi

  printf '# user local edit\n' >> "$DEST/SKILL.md"
  if HOME="$H" "$shell_bin" "$INSTALL" --target universal --update >/dev/null 2>&1 && same_tree "$SKILL_SRC" "$DEST"; then
    ok "[$shell_bin] --update replaces existing install"
  else
    bad "[$shell_bin] --update replaces existing install"
  fi

  printf 'keep me\n' > "$H/.agents/skills/keep-me.txt"
  if HOME="$H" "$shell_bin" "$INSTALL" --uninstall --target universal >/dev/null 2>&1; then
    ok "[$shell_bin] --uninstall exits 0"
  else
    bad "[$shell_bin] --uninstall exits 0"
  fi
  [ ! -e "$DEST" ] && ok "[$shell_bin] --uninstall removes the skill dir" || bad "[$shell_bin] --uninstall removes the skill dir"
  [ -f "$H/.agents/skills/keep-me.txt" ] && ok "[$shell_bin] --uninstall preserves sibling files" || bad "[$shell_bin] --uninstall preserves sibling files"
done

echo
echo "== Target mapping and dedupe =="
H="$WORK/home-targets"; mkdir -p "$H"
HOME="$H" bash "$INSTALL" --target claude,opencode,cursor,codex,universal,copilot,windsurf >/dev/null 2>&1
for rel in \
  .claude/skills/rmlint-deduplication \
  .config/opencode/skills/rmlint-deduplication \
  .cursor/skills/rmlint-deduplication \
  .agents/skills/rmlint-deduplication \
  .copilot/skills/rmlint-deduplication \
  .codeium/windsurf/skills/rmlint-deduplication
do
  [ -f "$H/$rel/SKILL.md" ] && ok "target path installed: $rel" || bad "target path installed: $rel"
done

echo
echo "== Project-local install =="
PROJ="$WORK/proj"; mkdir -p "$PROJ"; H="$WORK/home-proj"; mkdir -p "$H"
( cd "$PROJ" && HOME="$H" bash "$INSTALL" --project --target universal,claude,opencode,copilot ) >/dev/null 2>&1
for rel in \
  .agents/skills/rmlint-deduplication \
  .claude/skills/rmlint-deduplication \
  .opencode/skills/rmlint-deduplication \
  .github/skills/rmlint-deduplication
do
  [ -f "$PROJ/$rel/SKILL.md" ] && ok "project-local path installed: $rel" || bad "project-local path installed: $rel"
done

echo
echo "== Custom --dir and --dry-run =="
H="$WORK/home-custom"; mkdir -p "$H"
CUSTOM="$WORK/custom/skills-base"
HOME="$H" bash "$INSTALL" --dir "$CUSTOM" >/dev/null 2>&1
[ -f "$CUSTOM/rmlint-deduplication/SKILL.md" ] && ok "--dir installs into custom skills base" || bad "--dir installs into custom skills base"
DRY="$WORK/dry/skills-base"
HOME="$H" bash "$INSTALL" --dry-run --dir "$DRY" >/dev/null 2>&1
[ ! -e "$DRY" ] && ok "--dry-run creates nothing" || bad "--dry-run creates nothing"

echo
echo "== --all-detected =="
H="$WORK/home-detect"; mkdir -p "$H/.claude" "$H/.config/opencode" "$H/.cursor" "$H/.factory"
HOME="$H" bash "$INSTALL" --all-detected >/dev/null 2>&1
for rel in \
  .agents/skills/rmlint-deduplication \
  .claude/skills/rmlint-deduplication \
  .config/opencode/skills/rmlint-deduplication \
  .cursor/skills/rmlint-deduplication \
  .factory/skills/rmlint-deduplication
do
  [ -f "$H/$rel/SKILL.md" ] && ok "--all-detected installed: $rel" || bad "--all-detected installed: $rel"
done
[ ! -e "$H/.qwen/skills/rmlint-deduplication" ] && ok "--all-detected skips undetected agents" || bad "--all-detected skips undetected agents"

echo
echo "== Remote/piped bootstrap mode (local git repo, stdin) =="
SRC_REPO="$WORK/source-repo"; mkdir -p "$SRC_REPO/skills"
cp -R "$SKILL_SRC" "$SRC_REPO/skills/rmlint-deduplication"
git -C "$SRC_REPO" init -q -b main
git -C "$SRC_REPO" config user.email test@example.com
git -C "$SRC_REPO" config user.name Test
git -C "$SRC_REPO" add -A && git -C "$SRC_REPO" commit -qm init
EMPTY="$WORK/empty-cwd"; mkdir -p "$EMPTY"
H="$WORK/home-remote"; mkdir -p "$H"
( cd "$EMPTY" && cat "$INSTALL" | HOME="$H" RMLINT_SKILL_REPO="$SRC_REPO" RMLINT_SKILL_BRANCH=main sh -s -- --target claude ) >/dev/null 2>&1
DEST="$H/.claude/skills/rmlint-deduplication"
[ -f "$DEST/SKILL.md" ] && ok "piped install clones source repo and installs" || bad "piped install clones source repo and installs"
same_tree "$SKILL_SRC" "$DEST" && ok "piped install matches source tree" || bad "piped install matches source tree"

echo
echo "== Error handling =="
H="$WORK/home-errors"; mkdir -p "$H"
if HOME="$H" bash "$INSTALL" --target nope >/dev/null 2>&1; then bad "unknown target exits nonzero"; else ok "unknown target exits nonzero"; fi
if HOME="$H" bash "$INSTALL" --bogus >/dev/null 2>&1; then bad "unknown option exits nonzero"; else ok "unknown option exits nonzero"; fi
if HOME="$H" bash "$INSTALL" --help >/dev/null 2>&1; then ok "--help exits 0"; else bad "--help exits 0"; fi

echo
echo "======================================"
echo "PASS=$PASS FAIL=$FAIL"
if [ "$FAIL" -gt 0 ]; then
  printf 'Failed tests:\n'
  for t in "${FAILED_TESTS[@]}"; do printf '  - %s\n' "$t"; done
  exit 1
fi
exit 0

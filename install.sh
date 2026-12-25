#!/bin/sh
# Universal installer for the rmlint-deduplication Agent Skill.
# POSIX sh: runs with sh, bash, or zsh on Linux, macOS and Termux.
#
# Usage: sh install.sh [options]
#        curl -fsSL https://raw.githubusercontent.com/camillanapoles/rmlint-deduplication/main/install.sh | sh
#
# Options:
#   --target LIST      Comma-separated targets (default: universal).
#                      universal, claude, opencode, cursor, gemini, copilot,
#                      windsurf, amp, cline, roo, kiro, qwen, kimi, continue,
#                      pi, hermes, openclaw, warp, zed, openhands, goose,
#                      dexto, aiderdesk, augment, junie, kilo, trae, droid,
#                      kimi-code, qoder, deepseek-harness, antigravity,
#                      antigravity-cli, all-detected, all
#   --dir PATH         Extra/custom skills base directory (repeatable).
#                      The skill is copied to PATH/rmlint-deduplication.
#   --project          Use each target's project-local path under $PWD.
#   --all-detected     Install into universal plus every known agent config
#                      directory that exists under $HOME.
#   --update, --force  Replace an existing installation of the skill.
#   --uninstall        Remove installed copies from the selected targets.
#   --dry-run          Show what would be done; change nothing.
#   --repo URL         Override source repo for remote bootstrap
#                      (env: RMLINT_SKILL_REPO).
#   --branch NAME      Override git branch for remote bootstrap
#                      (env: RMLINT_SKILL_BRANCH, default: main).
#   -h, --help         Show this help.

set -eu

SKILL_NAME="rmlint-deduplication"
DEFAULT_REPO_URL="https://github.com/camillanapoles/rmlint-deduplication.git"
REPO_URL="${RMLINT_SKILL_REPO:-$DEFAULT_REPO_URL}"
BRANCH="${RMLINT_SKILL_BRANCH:-main}"

ACTION="install"
TARGETS=""
DIRS=""
FORCE=0
DRY_RUN=0
ALL_DETECTED=0
PROJECT=0
TMP_DIR=""

usage() {
  cat <<'EOF'
Universal installer for the rmlint-deduplication Agent Skill.

Usage:
  sh install.sh [options]
  curl -fsSL https://raw.githubusercontent.com/camillanapoles/rmlint-deduplication/main/install.sh | sh

Options:
  --target LIST      Comma-separated targets (default: universal).
                     universal, claude, opencode, cursor, gemini, copilot,
                     windsurf, amp, cline, roo, kiro, qwen, kimi, continue,
                     pi, hermes, openclaw, warp, zed, openhands, goose,
                     dexto, aiderdesk, augment, junie, kilo, trae, droid,
                     kimi-code, qoder, deepseek-harness, antigravity,
                     antigravity-cli, all-detected, all
  --dir PATH         Extra/custom skills base directory (repeatable).
  --project          Use each target's project-local path under $PWD.
  --all-detected     Install into universal plus every known agent config
                     directory that exists under $HOME.
  --update, --force  Replace an existing installation of the skill.
  --uninstall        Remove installed copies from the selected targets.
  --dry-run          Show what would be done; change nothing.
  --repo URL         Override source repo for remote bootstrap.
  --branch NAME      Override git branch for remote bootstrap.
  -h, --help         Show this help.

Examples:
  ./install.sh
  ./install.sh --target claude,opencode,codex
  ./install.sh --target all-detected
  ./install.sh --project --target universal,claude
  ./install.sh --dir "$HOME/.my-agent/skills"
  ./install.sh --update --target universal
  ./install.sh --uninstall --target universal,claude
EOF
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

info() {
  printf '%s\n' "$*"
}

warn() {
  printf 'warning: %s\n' "$*" >&2
}

cleanup() {
  if [ -n "${TMP_DIR:-}" ] && [ -d "$TMP_DIR" ]; then
    rm -rf -- "$TMP_DIR"
  fi
}

trap cleanup EXIT HUP INT TERM

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --target)
      [ "$#" -ge 2 ] || die "--target needs a value"
      TARGETS="$TARGETS,$2"
      shift 2
      ;;
    --target=*)
      TARGETS="$TARGETS,${1#*=}"
      shift
      ;;
    --dir)
      [ "$#" -ge 2 ] || die "--dir needs a value"
      DIRS="$DIRS
$2"
      shift 2
      ;;
    --dir=*)
      DIRS="$DIRS
${1#*=}"
      shift
      ;;
    --project)
      PROJECT=1
      shift
      ;;
    --all-detected)
      ALL_DETECTED=1
      shift
      ;;
    --update|--force)
      FORCE=1
      shift
      ;;
    --uninstall)
      ACTION="uninstall"
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --repo)
      [ "$#" -ge 2 ] || die "--repo needs a value"
      REPO_URL="$2"
      shift 2
      ;;
    --branch)
      [ "$#" -ge 2 ] || die "--branch needs a value"
      BRANCH="$2"
      shift 2
      ;;
    --)
      shift
      break
      ;;
    -*)
      die "unknown option: $1 (try --help)"
      ;;
    *)
      die "unexpected argument: $1 (use --target/--dir; try --help)"
      ;;
  esac
done

[ "$#" -eq 0 ] || die "unexpected argument: $1 (use --target/--dir; try --help)"
[ -n "${HOME:-}" ] || die "HOME is not set"

# resolve_target prints the skills base directory for a target name.
resolve_target() {
  case "$1" in
    universal|codex|dexto|goose|openhands|warp|witsy|zed|zencoder)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.agents/skills' "$PWD"; else printf '%s/.agents/skills' "$HOME"; fi
      ;;
    claude|claude-code)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.claude/skills' "$PWD"; else printf '%s/.claude/skills' "$HOME"; fi
      ;;
    opencode)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.opencode/skills' "$PWD"; else printf '%s/.config/opencode/skills' "$HOME"; fi
      ;;
    cursor)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.agents/skills' "$PWD"; else printf '%s/.cursor/skills' "$HOME"; fi
      ;;
    gemini)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.gemini/skills' "$PWD"; else printf '%s/.gemini/skills' "$HOME"; fi
      ;;
    copilot)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.github/skills' "$PWD"; else printf '%s/.copilot/skills' "$HOME"; fi
      ;;
    windsurf)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.windsurf/skills' "$PWD"; else printf '%s/.codeium/windsurf/skills' "$HOME"; fi
      ;;
    amp|kimi)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.agents/skills' "$PWD"; else printf '%s/.config/agents/skills' "$HOME"; fi
      ;;
    cline)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.cline/skills' "$PWD"; else printf '%s/.cline/skills' "$HOME"; fi
      ;;
    roo)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.roo/skills' "$PWD"; else printf '%s/.roo/skills' "$HOME"; fi
      ;;
    kiro)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.kiro/skills' "$PWD"; else printf '%s/.kiro/skills' "$HOME"; fi
      ;;
    qwen)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.qwen/skills' "$PWD"; else printf '%s/.qwen/skills' "$HOME"; fi
      ;;
    continue)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.continue/skills' "$PWD"; else printf '%s/.continue/skills' "$HOME"; fi
      ;;
    pi)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.pi/skills' "$PWD"; else printf '%s/.pi/agent/skills' "$HOME"; fi
      ;;
    hermes)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.hermes/skills' "$PWD"; else printf '%s/.hermes/skills' "$HOME"; fi
      ;;
    openclaw)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/skills' "$PWD"; else printf '%s/.openclaw/skills' "$HOME"; fi
      ;;
    aiderdesk)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.aider-desk/skills' "$PWD"; else printf '%s/.aider-desk/skills' "$HOME"; fi
      ;;
    augment)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.augment/skills' "$PWD"; else printf '%s/.augment/skills' "$HOME"; fi
      ;;
    junie)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.junie/skills' "$PWD"; else printf '%s/.junie/skills' "$HOME"; fi
      ;;
    kilo|kilocode)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.kilo/skills' "$PWD"; else printf '%s/.kilo/skills' "$HOME"; fi
      ;;
    trae)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.trae/skills' "$PWD"; else printf '%s/.trae/skills' "$HOME"; fi
      ;;
    droid)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.factory/skills' "$PWD"; else printf '%s/.factory/skills' "$HOME"; fi
      ;;
    kimi-code)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.kimi-code/skills' "$PWD"; else printf '%s/.kimi-code/skills' "$HOME"; fi
      ;;
    qoder)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.qoder/skills' "$PWD"; else printf '%s/.qoder/skills' "$HOME"; fi
      ;;
    deepseek-harness)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.dsh/skills' "$PWD"; else printf '%s/.dsh/skills' "$HOME"; fi
      ;;
    antigravity)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.agents/skills' "$PWD"; else printf '%s/.gemini/config/skills' "$HOME"; fi
      ;;
    antigravity-cli)
      if [ "$PROJECT" -eq 1 ]; then printf '%s/.agents/skills' "$PWD"; else printf '%s/.gemini/antigravity-cli/skills' "$HOME"; fi
      ;;
    *)
      return 1
      ;;
  esac
}

# detect_targets prints detected targets (universal + agents with config dirs).
detect_targets() {
  printf '%s\n' "universal"
  for pair in \
    "claude:$HOME/.claude" \
    "opencode:$HOME/.config/opencode" \
    "cursor:$HOME/.cursor" \
    "gemini:$HOME/.gemini" \
    "copilot:$HOME/.copilot" \
    "windsurf:$HOME/.codeium/windsurf" \
    "amp:$HOME/.config/agents" \
    "cline:$HOME/.cline" \
    "roo:$HOME/.roo" \
    "kiro:$HOME/.kiro" \
    "qwen:$HOME/.qwen" \
    "continue:$HOME/.continue" \
    "pi:$HOME/.pi" \
    "hermes:$HOME/.hermes" \
    "openclaw:$HOME/.openclaw" \
    "aiderdesk:$HOME/.aider-desk" \
    "junie:$HOME/.junie" \
    "droid:$HOME/.factory" \
    "kimi-code:$HOME/.kimi-code" \
    "trae:$HOME/.trae" \
    "augment:$HOME/.augment" \
    "deepseek-harness:$HOME/.dsh"
  do
    name="${pair%%:*}"
    probe="${pair#*:}"
    if [ -d "$probe" ]; then
      printf '%s\n' "$name"
    fi
  done
}

if [ "$ALL_DETECTED" -eq 1 ]; then
  TARGETS="$TARGETS
$(detect_targets)"
fi

[ -n "$TARGETS" ] || TARGETS="universal"

DESTS=""
add_dest() {
  d="$1"
  [ -n "$d" ] || return 0
  case "$d" in
    /*) ;;
    *) d="$PWD/$d" ;;
  esac
  if printf '%s\n' "$DESTS" | grep -Fxq -- "$d" 2>/dev/null; then
    return 0
  fi
  if [ -z "$DESTS" ]; then
    DESTS="$d"
  else
    DESTS="$DESTS
$d"
  fi
}

normalized_targets="$(printf '%s' "$TARGETS" | tr ',' '\n')"

while IFS= read -r target; do
  [ -n "$target" ] || continue
  case "$target" in
    all|all-detected)
      detected="$(detect_targets)"
      while IFS= read -r det; do
        [ -n "$det" ] || continue
        dir="$(resolve_target "$det")" || die "unknown target: $det"
        add_dest "$dir"
      done <<EOF
$detected
EOF
      ;;
    *)
      dir="$(resolve_target "$target")" || die "unknown target: $target (try --dir PATH for a custom directory)"
      add_dest "$dir"
      ;;
  esac
done <<EOF
$normalized_targets
EOF

while IFS= read -r custom_dir; do
  [ -n "$custom_dir" ] || continue
  add_dest "$custom_dir"
done <<EOF
$DIRS
EOF

[ -n "$DESTS" ] || die "no destination directories resolved"

if [ "$ACTION" = "install" ] && [ "$FORCE" -eq 0 ]; then
  while IFS= read -r base; do
    [ -n "$base" ] || continue
    if [ -e "$base/$SKILL_NAME" ]; then
      die "already installed at $base/$SKILL_NAME (use --update to replace)"
    fi
  done <<EOF
$DESTS
EOF
fi

if [ "$DRY_RUN" -eq 1 ]; then
  while IFS= read -r base; do
    [ -n "$base" ] || continue
    if [ "$ACTION" = "uninstall" ]; then
      if [ -e "$base/$SKILL_NAME" ]; then
        info "would remove: $base/$SKILL_NAME"
      else
        info "not installed: $base/$SKILL_NAME"
      fi
    else
      if [ -e "$base/$SKILL_NAME" ]; then
        info "would replace: $base/$SKILL_NAME"
      else
        info "would install: $base/$SKILL_NAME"
      fi
    fi
  done <<EOF
$DESTS
EOF
  exit 0
fi

if [ "$ACTION" = "uninstall" ]; then
  removed=0
  while IFS= read -r base; do
    [ -n "$base" ] || continue
    dest="$base/$SKILL_NAME"
    if [ -e "$dest" ]; then
      rm -rf -- "$dest"
      info "removed: $dest"
      removed=$((removed + 1))
    else
      info "not installed: $dest"
    fi
  done <<EOF
$DESTS
EOF
  info "Uninstalled from $removed location(s)."
  exit 0
fi

# ---- Locate or fetch the skill source ----
SOURCE_DIR=""

if [ -n "${RMLINT_SKILL_SOURCE:-}" ] && [ -f "$RMLINT_SKILL_SOURCE/SKILL.md" ]; then
  SOURCE_DIR="$RMLINT_SKILL_SOURCE"
fi

if [ -z "$SOURCE_DIR" ]; then
  self_name="$(basename "$0" 2>/dev/null || printf '%s' "$0")"
  script_dir=""
  case "$self_name" in
    sh|bash|zsh|dash|ash|-sh|-bash|-zsh|"")
      ;;
    *)
      script_dir="$(CDPATH= cd -- "$(dirname "$0")" 2>/dev/null && pwd || true)"
      ;;
  esac
  if [ -n "$script_dir" ] && [ -f "$script_dir/skills/$SKILL_NAME/SKILL.md" ]; then
    SOURCE_DIR="$script_dir/skills/$SKILL_NAME"
  elif [ -f "$PWD/skills/$SKILL_NAME/SKILL.md" ]; then
    SOURCE_DIR="$PWD/skills/$SKILL_NAME"
  fi
fi

if [ -z "$SOURCE_DIR" ]; then
  command -v git >/dev/null 2>&1 || die "git is required for remote install; install git or clone the repo and run ./install.sh"
  command -v mktemp >/dev/null 2>&1 || die "mktemp is required"
  TMPROOT="${TMPDIR:-${PREFIX:+$PREFIX/tmp}}"
  TMPROOT="${TMPROOT:-/tmp}"
  mkdir -p "$TMPROOT" 2>/dev/null || true
  TMP_DIR="$(mktemp -d "$TMPROOT/rmlint-skill-install.XXXXXX")" || die "cannot create temp dir under $TMPROOT"
  info "Downloading $SKILL_NAME from $REPO_URL ($BRANCH)..."
  if ! git clone --depth 1 --branch "$BRANCH" "$REPO_URL" "$TMP_DIR/repo" >/dev/null 2>&1; then
    die "git clone failed: $REPO_URL (branch $BRANCH)"
  fi
  SOURCE_DIR="$TMP_DIR/repo/skills/$SKILL_NAME"
fi

[ -f "$SOURCE_DIR/SKILL.md" ] || die "skill source not found (missing $SOURCE_DIR/SKILL.md)"

# ---- Install ----
installed=0
while IFS= read -r base; do
  [ -n "$base" ] || continue
  dest="$base/$SKILL_NAME"
  mkdir -p -- "$base"
  tmp_dest="$base/.$SKILL_NAME.tmp.$$"
  rm -rf -- "$tmp_dest"
  if ! cp -R -- "$SOURCE_DIR" "$tmp_dest"; then
    rm -rf -- "$tmp_dest"
    die "failed to copy skill to $tmp_dest"
  fi
  if [ -d "$tmp_dest/scripts" ]; then
    chmod +x "$tmp_dest"/scripts/*.sh 2>/dev/null || true
  fi
  [ -f "$tmp_dest/SKILL.md" ] || {
    rm -rf -- "$tmp_dest"
    die "copy verification failed: missing SKILL.md"
  }
  if [ -e "$dest" ]; then
    rm -rf -- "$dest"
  fi
  if ! mv -- "$tmp_dest" "$dest"; then
    rm -rf -- "$tmp_dest"
    die "failed to move skill into $dest"
  fi
  info "installed: $dest"
  installed=$((installed + 1))
done <<EOF
$DESTS
EOF

info "Installed $SKILL_NAME to $installed location(s)."
info "Runtime dependencies: rmlint (tested 2.11.0), jq, git, bash; GNU findutils for per-folder mode."
for tool in rmlint jq git bash; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    warn "'$tool' is not on PATH yet; the skill needs it at runtime."
  fi
done
info "Restart or reload your agent CLI if the skill does not appear automatically."
exit 0

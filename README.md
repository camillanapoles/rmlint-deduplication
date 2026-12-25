# rmlint-deduplication

[![tests](https://github.com/camillanapoles/rmlint-deduplication/actions/workflows/test.yml/badge.svg)](https://github.com/camillanapoles/rmlint-deduplication/actions/workflows/test.yml)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![rmlint tested](https://img.shields.io/badge/rmlint-2.11.0-informational.svg)](https://rmlint.readthedocs.io/en/latest/rmlint.1.html)

[Português (Brasil)](README.pt-BR.md) · [Validation report](VALIDATION-REPORT.md)

A universal [Agent Skill](https://agentskills.io/) for safe, auditable, deterministic duplicate-file deduplication with [`rmlint`](https://rmlint.readthedocs.io/en/latest/rmlint.1.html).

It is designed to be read literally by coding agents without hallucinating flags or deleting user data: every run passes through **Safety Branch → Audit Gate → Diff Gate**, with explicit human authorization before any mutation.

## What it does

- **Content truth:** compares file bytes with SHA-256 (`-a sha256`); filenames, extensions and download suffixes (`(1)`, `.md.txt`) do not matter.
- **Deterministic retention:** `-S mla` keeps the oldest file, then the shortest basename (`doc.md` over `doc.md.txt` / `doc (1).md`), then alphabetical tie-break.
- **Explicit topology:** flat (`-d 1`), global recursive, per-folder isolated (`find` + `-d 1` per directory), or protected master via `//` with `-k -m`.
- **Read-only by default:** `rmlint` only produces `rmlint.json` and `rmlint.sh`; the agent never runs the script on its own. Report-only is the default action; mutation requires an explicit action (`delete`/`hardlink`/`reflink`) and an audit gate.
- **Auditability:** parses `rmlint.json` with `jq`, presents the exact KEEP/DEL list and reclaimable bytes, and requires human-in-the-loop confirmation for untracked deletions or interactive `-i` mode.
- **Git safety net:** creates a safety branch (`rmlint-dedupe/...`) before, refuses mutation on a dirty tracked tree, and validates the post-run git diff against the expected removals.
- **Link verification:** counts emitted handler commands and verifies hardlinks (inode) or reflinks (`rmlint --is-reflink`) instead of trusting exit codes.
- **Clean workspace:** all artifacts live in a fresh `$AUDIT` directory outside the target tree and are removed only after validation (or kept for forensics on failure).

Full behavior and verified pitfalls live in [`skills/rmlint-deduplication/SKILL.md`](skills/rmlint-deduplication/SKILL.md) and [`references/rmlint-reference.md`](skills/rmlint-deduplication/references/rmlint-reference.md).

## Requirements

Runtime (on the machine where the agent runs the skill):

- [`rmlint`](https://rmlint.readthedocs.io/en/latest/install.html) — tested with **2.11.0**
- `jq`
- `git` (for the safety branch and diff gate)
- `bash` and GNU `findutils` (per-folder isolated mode)

Install examples:

```sh
# Debian / Ubuntu
sudo apt-get install -y rmlint jq git bash findutils

# macOS (Homebrew)
brew install rmlint jq git bash findutils

# Termux (Android)
pkg install rmlint jq git bash findutils
```

The installer itself only needs POSIX `sh` (works with `sh`, `bash`, `zsh`), `cp`, `mkdir`, `rm`, `git` (only when using the piped remote install) and `mktemp`.

> Tested end-to-end on Termux/Android with rmlint 2.11.0 (76/76 skill assertions + 53/53 installer assertions). macOS users need GNU coreutils/findutils for some helper scripts (`stat -c`, `find -mindepth`). See [Portability](#portability).

## Install

### GitHub CLI (recommended)

Requires the GitHub CLI with the `skill` preview command (`gh skill`, tested with `gh 2.108+`):

```sh
# User scope — available in every project (universal path: ~/.agents/skills)
gh skill install camillanapoles/rmlint-deduplication rmlint-deduplication --agent universal --scope user

# Or pick a specific agent
gh skill install camillanapoles/rmlint-deduplication rmlint-deduplication --agent claude-code --scope user
gh skill install camillanapoles/rmlint-deduplication rmlint-deduplication --agent opencode --scope user

# Project scope — inside the current git repository (default agent is github-copilot)
gh skill install camillanapoles/rmlint-deduplication rmlint-deduplication --agent claude-code --scope project

# Pin a release, preview, update
gh skill install camillanapoles/rmlint-deduplication rmlint-deduplication@v1.0.1 --agent universal --scope user
gh skill preview camillanapoles/rmlint-deduplication rmlint-deduplication
gh skill update --all
```

`gh skill install` resolves the latest tagged release, copies the skill folder from `skills/rmlint-deduplication/`, and injects source metadata for `gh skill update`. The repository is discovered through the standard `skills/*/SKILL.md` convention and the `agent-skills` topic. Run `gh skill install --help` for all supported `--agent` values and `--dir` for custom paths.

### Fallback installer (multi-agent in one command, no `gh` needed)

Our own POSIX installer (`sh`/`bash`/`zsh`) is still available for environments without `gh`, for installing into many agents at once, and for local checkouts. It installs into `~/.agents/skills/rmlint-deduplication` by default:

```sh
curl -fsSL https://raw.githubusercontent.com/camillanapoles/rmlint-deduplication/main/install.sh | sh
```

Choose specific agents or pass other options (`sh -s -- ...` works with bash/zsh too):

```sh
curl -fsSL https://raw.githubusercontent.com/camillanapoles/rmlint-deduplication/main/install.sh \
  | sh -s -- --target claude,opencode,codex,cursor,gemini

curl -fsSL https://raw.githubusercontent.com/camillanapoles/rmlint-deduplication/main/install.sh \
  | sh -s -- --all-detected
```

### Clone and run

```sh
git clone https://github.com/camillanapoles/rmlint-deduplication.git
cd rmlint-deduplication

./install.sh                                  # ~/.agents/skills (universal)
./install.sh --target claude,opencode,codex   # specific agents
./install.sh --all-detected                   # universal + detected agent config dirs
./install.sh --project --target claude,opencode   # ./.claude/skills, ./.opencode/skills
./install.sh --dir "$HOME/.my-agent/skills"   # custom skills directory
./install.sh --update                         # replace an existing install
./install.sh --uninstall                      # remove installed copies
./install.sh --help
```

### skillshare

If you manage skills with [`skillshare`](https://github.com/runkids/skillshare):

```sh
skillshare install github.com/camillanapoles/rmlint-deduplication
skillshare audit
skillshare sync
```

`skillshare` can sync the skill to its 80 supported targets from one source; target selection is yours.

### Other Agent Skills CLIs / manual copy

Any Agent Skills-compatible client can consume the skill folder directly from `skills/rmlint-deduplication/`:

```sh
# examples of manual copy
cp -R skills/rmlint-deduplication ~/.agents/skills/       # universal / codex / zed / openhands / ...
cp -R skills/rmlint-deduplication ~/.claude/skills/       # Claude Code
cp -R skills/rmlint-deduplication ~/.config/opencode/skills/  # OpenCode
cp -R skills/rmlint-deduplication ~/.cursor/skills/       # Cursor
```

For CLIs that read project-local skills, copy to `.agents/skills/`, `.claude/skills/`, `.opencode/skills/`, etc.

### Installer targets

`--target` accepts a comma-separated list. Run `./install.sh --help` for the full list of names. Common mappings:

| Target | Global path | Project path (`--project`) |
| :--- | :--- | :--- |
| `universal`, `codex`, `dexto`, `goose`, `openhands`, `warp`, `zed` | `~/.agents/skills` | `.agents/skills` |
| `claude` | `~/.claude/skills` | `.claude/skills` |
| `opencode` | `~/.config/opencode/skills` | `.opencode/skills` |
| `cursor` | `~/.cursor/skills` | `.agents/skills` |
| `gemini` | `~/.gemini/skills` | `.gemini/skills` |
| `copilot` | `~/.copilot/skills` | `.github/skills` |
| `windsurf` | `~/.codeium/windsurf/skills` | `.windsurf/skills` |
| `amp`, `kimi` | `~/.config/agents/skills` | `.agents/skills` |
| `cline` | `~/.cline/skills` | `.cline/skills` |
| `roo` | `~/.roo/skills` | `.roo/skills` |
| `kiro` | `~/.kiro/skills` | `.kiro/skills` |
| `qwen` | `~/.qwen/skills` | `.qwen/skills` |
| `continue` | `~/.continue/skills` | `.continue/skills` |
| `pi` | `~/.pi/agent/skills` | `.pi/skills` |
| `hermes` | `~/.hermes/skills` | `.hermes/skills` |
| `openclaw` | `~/.openclaw/skills` | `skills` |
| `antigravity` | `~/.gemini/config/skills` | `.agents/skills` |
| `deepseek-harness` | `~/.dsh/skills` | `.dsh/skills` |
| any other agent | `--dir /path/to/its/skills` | `--dir ./.myagent/skills` |

Multiple names that resolve to the same directory are deduplicated (e.g. `codex,universal` installs once).

## Usage

Just ask your agent naturally (the skill triggers on duplicate-file / disk-space / rmlint tasks):

```text
Find duplicate files in ./photos and show me what would be removed.
Deduplicate ./backup recursively — delete the duplicates.
Hardlink identical copies in ./data.
Deduplicate each subfolder of ./projects separately.
Free disk space in ./downloads, keeping the oldest file of each group.
```

What the agent will do:

1. Create/resolve a safety branch (when inside a git work tree) and record `baseline.diff`.
2. Scan read-only into `$AUDIT/rmlint.json` + `$AUDIT/rmlint.sh` using `-T df -a sha256 -S mla` and the chosen topology/action.
3. Show the audit (KEEP/DEL list, sets, reclaimable bytes, tracked vs UNTRACKED removals) and stop for explicit authorization unless the user already named an action.
4. Run `rmlint.sh -d -p` only after authorization; for links, verify emitted actions and real inode/reflink state.
5. Validate the git diff against the expected changes; keep the branch for review or give rollback commands on failure.
6. Clean `$AUDIT` on success/report; keep it on failure for forensics; report results in a fixed template.

### Safety model

| Gate | When | Guarantee |
| :--- | :--- | :--- |
| **Safety Branch** | before scan | pre-run commit is restorable; dirty tracked tree blocks mutation |
| **Audit Gate** | after read-only scan, before execution | no mutation without an explicit action + review of exact paths; UNTRACKED deletions always need confirmation after audit |
| **Execution** | only after the gate | `rmlint.sh -d -p` rechecks byte-equality before acting; no edited scripts |
| **Diff Gate** | after execution, always | only expected paths changed; unexpected changes trigger fail + rollback commands |
| **Link verification** | after hardlink/reflink | inode or reflink confirmed per pair; silent no-op handlers are rejected |
| **Cleanup** | after validation | JSON/script/scratch removed on PASS/report, kept on failure |

`rmlint` itself never deletes files; only the generated script mutates the tree. The skill keeps every artifact in a fresh temp `$AUDIT` directory outside the target.

## Repository layout

```text
.
├── install.sh                      # universal POSIX installer (sh/bash/zsh)
├── README.md / README.pt-BR.md
├── LICENSE                         # MIT
├── VALIDATION-REPORT.md            # live test evidence + corrections
├── skills/
│   └── rmlint-deduplication/
│       ├── SKILL.md                # Agent Skill entrypoint
│       ├── agents/openai.yaml
│       ├── references/rmlint-reference.md
│       └── scripts/
│           ├── validate_git_diff.sh
│           └── verify_link_pairs.sh
├── tests/
│   ├── run-tests.sh                # 76 live rmlint assertions
│   └── test-install.sh             # 53 installer assertions
└── .github/workflows/test.yml
```

## Tests

```sh
bash tests/test-install.sh   # sh/bash/zsh install, targets, uninstall, piped bootstrap
bash tests/run-tests.sh      # live rmlint: modes, JSON, handlers, git gates, edge cases
```

Both suites create temp fixtures and clean up after themselves. The skill suite requires `rmlint`, `jq`, `git`, `bash` and GNU findutils.

## Portability

- **Installer:** POSIX `sh`, verified under `sh`, `bash`, and `zsh`. Supports Linux, Termux/Android and macOS paths (`$HOME`, `$TMPDIR`, `mktemp -d`).
- **Skill runtime:** developed and tested on Linux/Termux with `rmlint 2.11.0`, `bash`, GNU `findutils` and GNU coreutils (`stat -c`, `realpath -m`). On macOS, install `bash`, GNU `coreutils` and GNU `findutils` (`brew install bash coreutils findutils`) and make sure `stat`/`realpath`/`find` resolve to GNU versions or adapt `scripts/verify_link_pairs.sh`/Mode C.
- **Android/Termux:** hardlinks are blocked on app storage and reflink is unavailable; the skill reports these as not applied and validates failure paths safely.
- **No secrets or network calls at skill runtime:** the skill runs locally; the only network step is the optional piped installer cloning this repository.

## Uninstall

```sh
./install.sh --uninstall --target universal,claude,opencode
# or remove the single folder you copied manually
rm -rf ~/.agents/skills/rmlint-deduplication
```

## License

[MIT](LICENSE). `rmlint` itself is GPLv3 and is not bundled here; this repository contains only instructions, shell helpers and tests. See the [rmlint documentation](https://rmlint.readthedocs.io/en/latest/rmlint.1.html) for the tool itself.

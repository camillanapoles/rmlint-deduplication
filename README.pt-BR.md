# rmlint-deduplication

[![tests](https://github.com/camillanapoles/rmlint-deduplication/actions/workflows/test.yml/badge.svg)](https://github.com/camillanapoles/rmlint-deduplication/actions/workflows/test.yml)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![rmlint tested](https://img.shields.io/badge/rmlint-2.11.0-informational.svg)](https://rmlint.readthedocs.io/en/latest/rmlint.1.html)

[English](README.md) · [Relatório de validação](VALIDATION-REPORT.md)

Uma [Agent Skill](https://agentskills.io/) universal para deduplicação de arquivos segura, auditável e determinística com [`rmlint`](https://rmlint.readthedocs.io/en/latest/rmlint.1.html).

Projetada para ser lida literalmente por agentes de código sem alucinar flags nem apagar dados do usuário: toda execução passa por **Safety Branch → Audit Gate → Diff Gate**, com autorização humana explícita antes de qualquer mutação.

## O que faz

- **Verdade por conteúdo:** compara bytes com SHA-256 (`-a sha256`); nomes, extensões e sufixos de download (`(1)`, `.md.txt`) não importam.
- **Retenção determinística:** `-S mla` mantém o mais antigo, depois o menor basename (`doc.md` vence `doc.md.txt` / `doc (1).md`), depois ordem alfabética.
- **Topologia explícita:** flat (`-d 1`), recursivo global, isolado por pasta (`find` + `-d 1` em cada diretório) ou mestre protegido via `//` com `-k -m`.
- **Read-only por padrão:** o `rmlint` só gera `rmlint.json` e `rmlint.sh`; o agente nunca roda o script sozinho. O padrão é apenas relatório; mutação exige ação explícita (`delete`/`hardlink`/`reflink`) e auditoria.
- **Auditabilidade:** lê `rmlint.json` com `jq`, mostra a lista exata KEEP/DEL e bytes recuperáveis; exige confirmação para exclusões UNTRACKED e modo interativo `-i`.
- **Rede de segurança Git:** cria branch `rmlint-dedupe/...` antes, bloqueia mutação com árvore rastreada suja e valida o diff pós-execução contra as remoções esperadas.
- **Verificação de links:** conta comandos emitidos e confere hardlink (inode) ou reflink (`rmlint --is-reflink`) em vez de confiar no exit code.
- **Workspace limpo:** artefatos em `$AUDIT` temporário fora da árvore; removidos só após validação (ou preservados em falha para perícia).

Detalhes e armadilhas verificadas em [`skills/rmlint-deduplication/SKILL.md`](skills/rmlint-deduplication/SKILL.md) e [`references/rmlint-reference.md`](skills/rmlint-deduplication/references/rmlint-reference.md).

## Requisitos

Em tempo de execução:

- [`rmlint`](https://rmlint.readthedocs.io/en/latest/install.html) — testado com **2.11.0**
- `jq`
- `git` (Safety Branch e Diff Gate)
- `bash` e GNU `findutils` (modo isolado por pasta)

Exemplos:

```sh
# Debian / Ubuntu
sudo apt-get install -y rmlint jq git bash findutils

# macOS (Homebrew)
brew install rmlint jq git bash findutils

# Termux (Android)
pkg install rmlint jq git bash findutils
```

O instalador só precisa de `sh` POSIX (funciona com `sh`, `bash`, `zsh`), `cp`, `mkdir`, `rm`, `mktemp` e `git` (somente no bootstrap remoto via pipe).

> Testado ponta a ponta em Termux/Android com rmlint 2.11.0: **76/76** asserções da skill + **53/53** asserções do instalador. No macOS, instale GNU coreutils/findutils para os helpers (`stat -c`, `find -mindepth`). Veja [Portabilidade](#portabilidade).

## Instalação

### GitHub CLI (recomendado)

Requer o GitHub CLI com o comando preview `skill` (`gh skill`, testado com `gh 2.108+`):

```sh
# Escopo user — disponível em todos os projetos (caminho universal: ~/.agents/skills)
gh skill install camillanapoles/rmlint-deduplication rmlint-deduplication --agent universal --scope user

# Ou escolha um agente específico
gh skill install camillanapoles/rmlint-deduplication rmlint-deduplication --agent claude-code --scope user
gh skill install camillanapoles/rmlint-deduplication rmlint-deduplication --agent opencode --scope user

# Escopo project — dentro do repositório git atual (agente padrão: github-copilot)
gh skill install camillanapoles/rmlint-deduplication rmlint-deduplication --agent claude-code --scope project

# Fixar release, visualizar, atualizar
gh skill install camillanapoles/rmlint-deduplication rmlint-deduplication@v1.0.1 --agent universal --scope user
gh skill preview camillanapoles/rmlint-deduplication rmlint-deduplication
gh skill update --all
```

O `gh skill install` resolve a release/tag mais recente, copia a pasta da skill de `skills/rmlint-deduplication/` e injeta metadados de origem para o `gh skill update`. O repositório é descoberto pela convenção `skills/*/SKILL.md` e pelo tópico `agent-skills`. Veja `gh skill install --help` para todos os `--agent` suportados e `--dir` para caminhos customizados.

### Instalador alternativo (multi-agente em um comando, sem `gh`)

Nosso instalador POSIX (`sh`/`bash`/`zsh`) continua disponível para ambientes sem `gh`, para instalar em vários agentes de uma vez e para checkouts locais. Instala em `~/.agents/skills/rmlint-deduplication` por padrão:

```sh
curl -fsSL https://raw.githubusercontent.com/camillanapoles/rmlint-deduplication/main/install.sh | sh
```

Escolha agentes específicos ou passe outras opções (`sh -s -- ...` funciona com bash/zsh também):

```sh
curl -fsSL https://raw.githubusercontent.com/camillanapoles/rmlint-deduplication/main/install.sh \
  | sh -s -- --target claude,opencode,codex,cursor,gemini

curl -fsSL https://raw.githubusercontent.com/camillanapoles/rmlint-deduplication/main/install.sh \
  | sh -s -- --all-detected
```

### Clonar e executar

```sh
git clone https://github.com/camillanapoles/rmlint-deduplication.git
cd rmlint-deduplication

./install.sh                                       # ~/.agents/skills (universal)
./install.sh --target claude,opencode,codex        # agentes específicos
./install.sh --all-detected                        # universal + diretórios de agentes detectados
./install.sh --project --target claude,opencode    # ./.claude/skills, ./.opencode/skills
./install.sh --dir "$HOME/.my-agent/skills"        # diretório de skills customizado
./install.sh --update                              # substitui uma instalação existente
./install.sh --uninstall                           # remove as cópias instaladas
./install.sh --help
```

### skillshare

Se você gerencia skills com [`skillshare`](https://github.com/runkids/skillshare):

```sh
skillshare install github.com/camillanapoles/rmlint-deduplication
skillshare audit
skillshare sync
```

O `skillshare` sincroniza a partir de uma fonte para os alvos suportados; a escolha dos alvos é sua.

### Outros CLIs de Agent Skills / cópia manual

Qualquer cliente compatível com Agent Skills lê `skills/rmlint-deduplication/` diretamente:

```sh
cp -R skills/rmlint-deduplication ~/.agents/skills/            # universal / codex / zed / openhands / ...
cp -R skills/rmlint-deduplication ~/.claude/skills/            # Claude Code
cp -R skills/rmlint-deduplication ~/.config/opencode/skills/   # OpenCode
cp -R skills/rmlint-deduplication ~/.cursor/skills/            # Cursor
```

Para skills de projeto: `.agents/skills/`, `.claude/skills/`, `.opencode/skills/` etc.

### Alvos do instalador

`--target` aceita lista separada por vírgula; `./install.sh --help` mostra todos os nomes. Principais caminhos:

| Alvo | Global | Projeto (`--project`) |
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
| outro agente | `--dir /caminho/para/skills` | `--dir ./.meuagente/skills` |

Nomes que resolvem para o mesmo diretório são deduplicados (ex.: `codex,universal` instala uma vez).

## Uso

Basta pedir ao agente (a skill dispara para tarefas de duplicatas / espaço em disco / rmlint):

```text
Encontre arquivos duplicados em ./fotos e mostre o que seria removido.
Deduplique ./backup recursivamente — apague as duplicatas.
Faça hardlink das cópias idênticas em ./dados.
Deduplique cada subpasta de ./projetos separadamente.
Libere espaço em ./downloads mantendo o arquivo mais antigo de cada grupo.
```

O agente:

1. Cria/resolve branch de segurança (se estiver em work tree git) e registra `baseline.diff`.
2. Varre read-only em `$AUDIT/rmlint.json` + `$AUDIT/rmlint.sh` com `-T df -a sha256 -S mla` e a topologia/ação escolhidas.
3. Mostra a auditoria (KEEP/DEL, conjuntos, bytes recuperáveis, rastreados vs UNTRACKED) e para para autorização explícita, salvo se o usuário já nomeou a ação.
4. Só após autorização roda `rmlint.sh -d -p`; em links, verifica comandos emitidos e inode/reflink reais.
5. Valida o diff git contra as mudanças esperadas; mantém a branch para revisão ou dá comandos de rollback em falha.
6. Limpa `$AUDIT` em sucesso/relatório; preserva em falha; relata em template fixo.

### Modelo de segurança

| Gate | Quando | Garantia |
| :--- | :--- | :--- |
| **Safety Branch** | antes da varredura | commit pré-execução restaurável; árvore rastreada suja bloqueia mutação |
| **Audit Gate** | após varredura read-only, antes de executar | nenhuma mutação sem ação explícita + revisão dos caminhos; UNTRACKED sempre exige confirmação pós-auditoria |
| **Execução** | só depois do gate | `rmlint.sh -d -p` recheca igualdade byte a byte; scripts não editados |
| **Diff Gate** | depois de executar, sempre | só caminhos esperados mudam; mudança inesperada = falha + rollback |
| **Verificação de link** | após hardlink/reflink | inode ou reflink confirmado por par; handler no-op silencioso é rejeitado |
| **Limpeza** | após validação | JSON/script/scratch removidos em PASS/relatório; mantidos em falha |

O `rmlint` em si nunca apaga arquivos; só o script gerado muta a árvore. Todos os artefatos ficam em `$AUDIT` temporário fora do alvo.

## Estrutura do repositório

```text
.
├── install.sh                      # instalador POSIX universal (sh/bash/zsh)
├── README.md / README.pt-BR.md
├── LICENSE                         # MIT
├── VALIDATION-REPORT.md            # evidências de teste + correções
├── skills/
│   └── rmlint-deduplication/
│       ├── SKILL.md                # entrada da Agent Skill
│       ├── agents/openai.yaml
│       ├── references/rmlint-reference.md
│       └── scripts/
│           ├── validate_git_diff.sh
│           └── verify_link_pairs.sh
├── tests/
│   ├── run-tests.sh                # 76 asserções ao vivo com rmlint
│   └── test-install.sh             # 53 asserções do instalador
└── .github/workflows/test.yml
```

## Testes

```sh
bash tests/test-install.sh   # instalação sh/bash/zsh, alvos, uninstall, bootstrap via pipe
bash tests/run-tests.sh      # rmlint ao vivo: modos, JSON, handlers, git gates, edge cases
```

Ambas criam fixtures temporários e limpam ao final. A suíte da skill exige `rmlint`, `jq`, `git`, `bash` e GNU findutils.

## Portabilidade

- **Instalador:** `sh` POSIX, verificado em `sh`, `bash` e `zsh`; caminhos Linux, Termux/Android e macOS (`$HOME`, `$TMPDIR`, `mktemp -d`).
- **Runtime da skill:** desenvolvido/testado em Linux/Termux com `rmlint 2.11.0`, `bash`, GNU `findutils` e coreutils (`stat -c`, `realpath -m`). No macOS, instale `bash`, GNU `coreutils` e GNU `findutils` (`brew install bash coreutils findutils`) e garanta que `stat`/`realpath`/`find` sejam os GNU (ou adapte `scripts/verify_link_pairs.sh`/Modo C).
- **Android/Termux:** hardlink bloqueado no armazenamento de apps e reflink indisponível; a skill reporta como não aplicado e valida os caminhos de falha com segurança.
- **Sem segredos nem rede em runtime:** a skill roda local; a única etapa de rede é o instalador via pipe baixando este repositório.

## Desinstalar

```sh
./install.sh --uninstall --target universal,claude,opencode
# ou remova a pasta copiada manualmente
rm -rf ~/.agents/skills/rmlint-deduplication
```

## Licença

[MIT](LICENSE). O `rmlint` é GPLv3 e não é empacotado aqui; este repositório contém apenas instruções, helpers shell e testes. Veja a [documentação do rmlint](https://rmlint.readthedocs.io/en/latest/rmlint.1.html).

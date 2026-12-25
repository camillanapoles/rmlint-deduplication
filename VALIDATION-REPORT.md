# Relatório de Validação — `rmlint-deduplication`

**Data:** 2026-12-24
**Ambiente:** Termux/Android aarch64 · `rmlint 2.11.0+gfd20430e` · `jq 1.8.2` · `git 2.56.1` · `bash 5.3.20`
**Fontes de verdade:** <https://rmlint.readthedocs.io/en/latest/rmlint.1.html> e `/en/master/` (ambas 2.11.0), código-fonte `lib/formats/{json.c,sh.c,sh.sh}`, mais testes ao vivo com dados de teste.

## Resultado da suíte

```text
cd /data/data/com.termux/files/home/projetos/skill-creator
bash tests/run-tests.sh
PASS=76 FAIL=0
```

A suíte cria fixtures temporários (removidos ao final) e exercita a skill de ponta a ponta: varredura, auditoria JSON, execução, Diff Gate e verificação de links. `tests/run-tests.sh` pode ser reexecutado a qualquer momento.

## Entregáveis

| Arquivo | Papel |
| :--- | :--- |
| `skills/rmlint-deduplication/SKILL.md` | Skill principal (266 linhas, 19.926 bytes < limite de 20 KB) |
| `skills/rmlint-deduplication/references/rmlint-reference.md` | Referência sob demanda: flags, ranking, handlers, JSON, `rmlint.sh`, armadilhas corrigidas, notas de ambiente |
| `skills/rmlint-deduplication/scripts/validate_git_diff.sh` | Diff Gate: valida mudanças rastreadas contra `baseline.diff` + `expected.tsv` |
| `skills/rmlint-deduplication/scripts/verify_link_pairs.sh` | Verifica hardlink (inode) ou reflink (`rmlint --is-reflink`) por par duplicata→original |
| `skills/rmlint-deduplication/agents/openai.yaml` | Metadados de interface no padrão da skill de referência |
| `install.sh` | Instalador POSIX universal (`sh`, `bash`, `zsh`) com alvos por agente, projeto, `--all-detected`, `--dir`, `--update`, `--uninstall`, `--dry-run` e bootstrap remoto via pipe |
| `tests/run-tests.sh` | Suíte de regressão executável (76 asserções) |
| `tests/test-install.sh` | Suíte do instalador (53 asserções em sh/bash/zsh, alvos, update, uninstall, bootstrap remoto) |
| `README.md` / `README.pt-BR.md` | Documentação de instalação, uso, segurança, portabilidade e desinstalação |
| `.github/workflows/test.yml` | CI no GitHub Actions (sintaxe, instalador e suíte ao vivo com rmlint) |

## Validação dos 5 pilares

| Pilar | Critério | Como está na skill | Evidência nos testes |
| :--- | :--- | :--- | :--- |
| 1. Identificação e retenção | `-a sha256`; conteúdo manda; `-S ml` (mais antigo, depois nome mais curto); `M/d/p//` quando pedido | `-S mla` (ver divergência nº 5); `m`+`l` garantem antigo e nome limpo; `a` só desempata; `//` no Modo D | hashes SHA-256 iguais em `doc.md`, `doc.md.txt`, `doc (1).md`; `doc.md` mantido; `tie-x` vence empate |
| 2. Escopo e topologia | Flat `-d 1`; global sem `-d`; isolado por pasta com `find -type d` + `-d 1`; mestre protegido | Modos A/B/C/D; Modo C grava `sub-N.json` em `$AUDIT` e poda `.` ocultos; Modo D com `-k -m` | A: só raiz; B: cruza pastas; C: `d1`/`d2` isolados, `cross.txt` intocado, `.hidden` podado; D: mestre nunca em DEL |
| 3. Segurança e decisão | Varredura read-only; proibido executar sem autorização; relatório/interativo/lote; `fdupes:stdout` | Auditoria obrigatória; `report` é padrão; `delete`/`hardlink`/`reflink` explícitos; `-i` entregue ao usuário; `fdupes:stdout` é preview | preview sem artefatos; `-d -i -p` com y/n; `-p` cancela duplicata modificada; nada escrito no alvo durante scan |
| 4. Parsing do JSON | Índice 0 = cabeçalho; `-1` = rodapé; `.[1:-1]` = arquivos; `is_original` nativo; query jq obrigatória | Query obrigatória com `.[1:-1][]` (corrigida); `true` = guardar, `false` = agir; `expected.tsv` + `pairs.tsv` gerados | query retorna 3 objetos válidos; query sem `[]` falha; rodapé validado; `total_lint_count` ausente |
| 5. Armadilhas e pós-processamento | `print_originals` proibido; higiene de artefatos; ocultos/vazios; `mv -vn -- "$f" "${f%.txt}"` | Lista de chaves válidas; `$AUDIT` fora da árvore, novo a cada execução, limpo só após Diff Gate; normalização opcional ao final | `sh:rm` inválido não gera script; `print_originals` inválido; `mv -vn` não sobrescreve `.md` existente e renomeia quando alvo ausente |

## Divergências entre o enunciado dos pilares e o comportamento real (testado)

1. **`total_lint_count` não existe.** O rodapé real do `rmlint.json` traz `duplicates`, `duplicate_sets`, `total_lint_size` (confirmado com `jq '.[-1]'`). A skill usa `duplicates`.
2. **`./rmlint.sh -d` não apaga `rmlint.json`.** O script apaga apenas a si mesmo; o JSON permanece. A skill mantém o JSON em `$AUDIT` para o Diff Gate e só remove o diretório de auditoria após PASS (equivale a `rm -f rmlint.json rmlint.sh` + arquivos de trabalho).
3. **A query jq do pilar 4 falha como escrita.** `jq '.[1:-1] | select(.path != null) | ...'` retorna `Cannot index array with string ("path")`; é obrigatório iterar: `.[1:-1][] | select(.path != null) | ...`. A skill contém a query corrigida.
4. **Arquivos de 0 bytes não são simplesmente "ignorados" por padrão.** Ocultos são ignorados por padrão (sim). Porém o `-T defaults` reporta vazios como `emptyfile`/`emptydir` e o script gerado os apaga (`handle_emptyfile`/`handle_emptydir` verificados). A skill força `-T df`, então vazios nunca são reportados nem tocados; além disso, `-s 1` já os exclui da busca de duplicatas.
5. **`-S ml` não é determinístico em empate.** Com mtime e tamanho de nome iguais, `-S ml` escolheu `y.txt`; `-S mla` escolheu `x.txt`. A skill usa `-S mla` (m → l → a): mantém os critérios do pilar e adiciona desempate estável.
6. **Chaves JSON válidas do formatter:** `no_header`, `no_footer`, `no_body`, `oneline`, `unique`, `traversed`. `print_originals` é rejeitado (`Invalid key`, nenhum JSON gerado, exit 1) — confirmado ao vivo.
7. **Handlers `sh`:**
   - `-c sh:rm` é inválido e não gera `rmlint.sh`; usar `-c 'sh:handler=remove'`.
   - `-c sh:hardlink` é preset `hardlink,symlink` (tem fallback); `-c 'sh:handler=hardlink'` no Android/Termux falha com `ln: Permission denied` e o script restaura a duplicata (exit 1). A skill verifica inodes com `verify_link_pairs.sh`.
   - `-c 'sh:handler=reflink'` em filesystem sem suporte emite **zero** comandos; o script sai 0 sem mudar nada. O Diff Gate sozinho (git) daria PASS falso; a skill conta comandos emitidos antes de executar e valida com `verify_link_pairs.sh`.
   - `-D` + handler de link transforma o diretório duplicado em symlink (verificado); por isso a skill restringe `-D` a delete.
8. **Modo interativo:** `rmlint.sh -i -p` mostra primeiro a pausa global ("type any string"), depois `rm -ri` por arquivo. `rmlint.sh -d -i -p` pula só a pausa global e mantém a confirmação por arquivo. A skill entrega esse comando ao usuário.
9. **`-d` tem significados diferentes:** no `rmlint`, `-d 1` = profundidade máxima (flat); no `rmlint.sh`, `-d` = não confirmar. `-p` no `rmlint` = algoritmo byte-a-byte; no `rmlint.sh` = rechecar igualdade antes de agir. A skill alerta sobre isso.
10. **zsh:** usar `path` como variável de loop sobrescreve `PATH` (é array especial ligado a `PATH`), derrubando `bash`/`git` no meio da execução. Os loops da skill usam `kind`/`p`; há teste estático garantindo isso.
11. **Termux/Android:** hardlinks bloqueados no armazenamento de apps, reflink indisponível, `rmlint --is-reflink` retorna 5 (fiemap indisponível). A skill documenta como "não aplicado", sem alegar sucesso.
12. **`-o fdupes:stdout`:** verificado — imprime grupos no stdout sem criar artefatos; incluído como preview read-only, sem substituir o Audit Gate JSON.

## Segurança Git (pré/pós, diff, remoções, JSON)

- **Pré:** cria `rmlint-dedupe/<timestamp>-<pid>` a partir do `HEAD`; registra `BASE`, `STATUS` e `baseline.diff`; exige árvore rastreada limpa para mutação. A branch é o backup pré-execução.
- **Pós:** `validate_git_diff.sh` compara diff pós vs `baseline.diff`, aceita apenas `D` esperados (arquivo exato ou dentro de `duplicate_dir`) e verifica se os caminhos esperados sumiram (delete) ou permanecem (link). Casos negativos testados: modificação inesperada, remoção inesperada, caminho esperado ainda existente, modo inválido; `baseline.diff` com sujeira pré-existente é subtraído corretamente.
- **Remoções/link:** `expected.tsv` (paths a mudar), `pairs.tsv` (duplicata→original), contagem de comandos emitidos, `verify_link_pairs.sh`; `rmlint.sh -d -p` com rechecagem de igualdade.
- **JSON/artefatos:** `$AUDIT` sempre fora da árvore, novo por execução; `rmlint.json` fica até o Diff Gate; em FAIL/erro o `$AUDIT` é preservado para perícia; em PASS/report é removido; artefatos pré-existentes do usuário nunca são apagados.
- **Falhas e rollback:** em FAIL, `git restore --source="$BASE"` para arquivos rastreados + comandos para abandonar a branch; arquivos não rastreados não são restauráveis por git e exigem confirmação pós-auditoria.

## Limitações dos testes neste dispositivo

- O caminho de **sucesso** de hardlink não pôde ser executado (Android bloqueia `ln`); foi testado o caminho de falha seguro (exit 1 + restauração + `verify_link_pairs` rejeitando).
- O caminho de **sucesso** de reflink não pôde ser executado (fs sem suporte); foi testado o no-op (0 comandos emitidos + rejeição pelo verificador).
- O restante (delete real, `-D`, modos A/B/C/D, interativo, `-p`, preview, JSON, git pré/pós, rollback e pós-limpeza `mv -vn`) foi executado ao vivo.

## Publicação e instalação universal

- **Repositório público:** <https://github.com/camillanapoles/rmlint-deduplication> (branch `main`, tópicos `agent-skills`, `rmlint`, `deduplication`, `claude-skills`, `codex-skills`, `opencode-skills`, `ai-agents`; releases `v1.0.0` e `v1.0.1`).
- **Layout Agent Skills:** `skills/rmlint-deduplication/SKILL.md` (+ `references/`, `scripts/`, `agents/`), com `license: MIT` no frontmatter; compatível com `gh skill`, `skillshare`, cópia manual e instalador próprio.
- **GitHub CLI (`gh skill`, método principal, preview):**
  ```sh
  gh skill install camillanapoles/rmlint-deduplication rmlint-deduplication --agent universal --scope user
  gh skill install camillanapoles/rmlint-deduplication rmlint-deduplication --agent claude-code --scope project
  gh skill preview camillanapoles/rmlint-deduplication rmlint-deduplication
  gh skill update --all
  ```
  Validado com `gh 2.108`: `gh skill publish --dry-run` passou sem avisos de frontmatter (só o aviso opcional de proteção de tags); `gh skill preview` renderizou a árvore; `--agent universal --scope user` instalou em `~/.agents/skills/rmlint-deduplication`; `--agent claude-code --scope project` instalou em `.claude/skills/rmlint-deduplication`; `--dir` funcionou; metadados `metadata.github-*` foram injetados; `gh skill list` reconheceu a skill instalada; o comando resolve a release/tag mais recente do repositório.
- **Instalador próprio (fallback multi-agente, sh/bash/zsh):**
  ```sh
  curl -fsSL https://raw.githubusercontent.com/camillanapoles/rmlint-deduplication/main/install.sh | sh
  ```
  Instala em `~/.agents/skills/rmlint-deduplication`. Opções: `--target claude,opencode,codex,cursor,gemini,copilot,windsurf,...`, `--project`, `--all-detected`, `--dir PATH`, `--update`, `--uninstall`, `--dry-run`.
- **Testes do instalador:** `bash tests/test-install.sh` → `PASS=53 FAIL=0` (parse em `sh`/`bash`/`zsh`, instalação/update/uninstall em cada shell, mapeamento de alvos, dedupe de caminhos, projeto, `--dir`, `--all-detected`, bootstrap remoto via pipe, erros).
- **Teste real de ponta a ponta:** `curl | sh` a partir da URL pública do GitHub instalou a árvore idêntica à do repositório em `~/.agents/skills`; `curl | sh -s -- --target claude,opencode` instalou nos dois alvos; `--uninstall` removeu sem tocar em arquivos vizinhos.
- **CI:** workflow `tests` passou no GitHub Actions (`ubuntu-latest`, rmlint instalado via apt, jq, zsh, bash, git): sintaxe + instalador + suíte de 76 asserções.

## Como reinstalar/executar

- Repositório público: <https://github.com/camillanapoles/rmlint-deduplication>
- GitHub CLI: `gh skill install camillanapoles/rmlint-deduplication rmlint-deduplication --agent universal --scope user`
- Checkout local: `./install.sh` (ou `./install.sh --target claude,opencode`)
- Fallback remoto sem `gh`: `curl -fsSL https://raw.githubusercontent.com/camillanapoles/rmlint-deduplication/main/install.sh | sh`
- Testes locais: `bash tests/run-tests.sh` e `bash tests/test-install.sh`

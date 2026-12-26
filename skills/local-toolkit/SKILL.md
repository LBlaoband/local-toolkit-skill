---
name: local-toolkit
description: >-
  CLI-first, environment-aware skill for file/code retrieval, structured/AST
  queries, and complex local shell workflows (Windows/macOS/Linux). Probes OS,
  shell, runtimes, and CLI tools (rg, fd, es, git, jq, yq, ast-grep), then
  routes with output budgets and 3-tier safety. Use for file/code search,
  JSON/YAML/TOML/SQLite, AST/Git history, cross-shell/encoding/path traps, or
  multi-step/unfamiliar builds (skip for single explicit commands like git
  status). 适用于文件查找、代码全文/正则/AST检索、Git历史、JSON/YAML/SQLite查询、
  环境探测与跨平台Shell排错/构建（单条简单命令如 git status 无需激活）。
---

# Local Toolkit (CLI-First, Environment-Aware)

Use **Fast-Path** for single explicit commands; else **probe once**, **route CLI-first**, and enforce **budgets + 3-tier safety**.

## 1. Fast-Path vs One-Time Probe

- **Fast-Path (Skip Probe)**: if the task is a **single explicit command** needing no tool routing/disambiguation (`git status/diff`, `pytest <file>`, `npm test`, `python <script>`), OR this session already probed the **same CWD**. Still obey Section 3.
- **Probe Once** for search, structured/AST queries, unfamiliar repos, multi-step workflows, or post-install (`--refresh`):
  - **Windows**: `powershell -NoProfile -ExecutionPolicy Bypass -File "<skill_dir>/scripts/probe.ps1"` *(in `pwsh`: `pwsh -NoProfile -File ...`)*
  - **POSIX (macOS/Linux/Git Bash/WSL)**: `sh "<skill_dir>/scripts/probe.sh"`
  - **Blocked `.ps1` inline fallback**:
    ```powershell
    @('rg','fd','es','git','jq','yq','ast-grep','python','node','winget','scoop') | % { $n=$_; $c=Get-Command $n -CommandType Application -EA SilentlyContinue | ? { $n -notlike 'python*' -or $_.Source -notlike '*\Microsoft\WindowsApps\*' } | select -First 1; "$n=$($c.Source)" }
    ```

Scripts: [probe.ps1](./scripts/probe.ps1) | [probe.sh](./scripts/probe.sh) → compact `schema: 1` JSON (`os`, `shell`, `pkg_managers`, live `workspace`, `tools`, `routing`, `missing_recommended`).

## 2. CLI-First Routing Matrix

| Domain | Field | Best → Native Fallback |
| :--- | :--- | :--- |
| **File find** | `routing.file_find` | `fd`/`fdfind` → `rg --files` → `git ls-files` → `find` / pruned .NET walk |
| **Dir tree** | `routing.tree` | `eza --tree` → `fd -d 3` → GNU `tree` → `find` / pruned PS depth≤3 |
| **Text search** | `routing.text_search` | `rg` → `ugrep` → `ag` → `git grep` → `ggrep`/`grep -rnI` / pruned `Select-String` |
| **Git history** | `routing.git_ops` | `git --no-pager ls-files`, `grep`, `log -S`/`-G`, `diff --stat` |
| **Structured** | `routing.json`/`yaml` | JSON: `jq`→`python`→`node`→`ConvertFrom-Json`; YAML: `yq` (`tools.yq.flavor`!)→`python` (if PyYAML); DB: `sqlite3 -readonly`→`python` (`as_uri()+?mode=ro`) |
| **AST/symbols** | `routing.ast` | `ast-grep` (verified `sg`) → `ctags` → language-scoped `rg` |
| **Win global** | `routing.global_find` | `es` (ONLY if `tools.es == "ready"`) → scoped `fd`/`rg --files` |

## 3. Execution, Safety & Output Budget

- **In-Place Shell**: invoke native binaries directly in `shell.active` (avoid `bash -c`/`pwsh -Command`). Obey `shell.chain_op` (`;` + `$LASTEXITCODE` on PS 5.1; `&&` on `pwsh` 7+/POSIX).
- **Windows UTF-8**: when `shell.utf8_fix_needed == true`, prefix UTF-8/Python commands with `[Console]::OutputEncoding=[System.Text.UTF8Encoding]::new($false); $OutputEncoding=[Console]::OutputEncoding; $env:PYTHONUTF8='1'`.
- **Cross-shell ONLY if**: (1) `os.wsl_path == true` → `wsl --cd <linux_path> -- <cmd>`; (2) POSIX-only tool in Git Bash/WSL; (3) required `pwsh` 7+ feature.
- **Tier 1 (Read-only)**: `rg`, `fd`, `es`, `git status/diff/log/grep`, `jq`, read-only `ast-grep`, `sqlite3 -readonly` → run directly with caps.
- **Tier 2 (Build/test/scoped writes)**: prefer `workspace.runtimes`/`manifests` (`.venv`, `uv run`, `node_modules/.bin`, `pnpm exec`); set `CI=1`, `GIT_PAGER=cat`, `PAGER=cat`, `NO_COLOR=1`; bound long logs.
- **Tier 3 (Destructive/system-wide)**: `rm -rf`, `Remove-Item -Recurse -Force`, `git reset --hard`, `git push --force`, `git clean -fd`, process kill, registry/service/env edits, `sed -i`, `ast-grep --update-all` → **dry-run preview + explicit user confirmation first**.
- **Output budget**: two-phase search (`rg -l`/`rg -c`/`fd --max-results 50` first); hard caps ≤ **100 lines** (pipe `rg` to `head -n 100` / `Select-Object -First 100`), `--max-columns 200 --max-columns-preview`, `es -n 50`, `git log -n 20`, SQL `LIMIT 50`. Respect `.gitignore`; prune `.git`/`node_modules`/`dist`/`build`/`target`/`.venv` in fallbacks.
- **Graceful fallback**: never block on missing tools; append at most **one** short tip per tool per session from `missing_recommended[].install` only on actual degradation; never auto-install.

## 4. On-Demand References (Load Only When Needed)

| Guide | Load ONLY when... |
| :--- | :--- |
| [shell-windows.md](./references/shell-windows.md) | Windows + PS/cmd/WSL quoting, BOM, `[id]` paths, or cross-shell |
| [shell-posix.md](./references/shell-posix.md) | macOS/Linux + BSD vs GNU flags or POSIX piping |
| [search-recipes.md](./references/search-recipes.md) | Complex `fd`/`rg`/`es`/`git` or pruned native fallback searches |
| [structured-and-ast.md](./references/structured-and-ast.md) | JSON/YAML/TOML/SQLite or AST/symbol queries |
| [install-hints.md](./references/install-hints.md) | User asks install commands or `missing_recommended[].install` is `null` |

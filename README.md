# `local-toolkit` — Universal Agent Skill for Environment-Aware Local Commands & File Retrieval

**English** | [简体中文](./README.zh-CN.md) | [架构设计文档 (ZH)](./docs/DESIGN.md)

`local-toolkit` is a cross-platform, cross-agent skill following the open **Agent Skills (`SKILL.md`)** specification. It equips AI coding agents (Antigravity, Claude Code, Codex, Cursor, OpenCode, etc.) with a fast, zero-dependency environment probe and CLI-first routing recipes so they always pick the best local tools without falling into Windows/macOS/Linux shell traps.

## Highlights

- **Fast-Path + ultra-lean `SKILL.md` (≤ 120 lines / ≤ 6 KB)**: Single explicit commands (e.g. `git status`, `pytest <file>`, `npm test`) skip probing entirely to avoid extra LLM turns, while still enforcing safety and UTF-8 guardrails; full probing activates only for search, structured/AST queries, or unfamiliar/multi-step workflows.
- **Zero-dependency high-speed two-layer probe** (`probe.ps1` using pure .NET PATH lookup for PowerShell 5.1+/7; minimal-fork POSIX `probe.sh` for macOS / Linux / Git Bash / WSL):
  - **Layer 1 (Machine cache)**: Detects OS, shell dialect, UTF-8 needs, runnable alternative shells, package managers, and disambiguated CLI binaries. Cached by `hash(OS + Shell + normalized_PATH)` (surgically filtering known per-command agent shims like `plugin_cli_shims/agy-plugin-cli-*` while keeping real `Temp`/`/tmp` toolchains) plus an in-cache `PATH` directory `mtime` signature—so installing or removing binaries inside existing `PATH` directories (e.g., `WinGet\Links`, `scoop\shims`, `~/.cargo/bin`, `/opt/homebrew/bin`) auto-invalidates and refreshes the cache in place—with a 6-hour TTL, `--refresh`, `--no-cache`, and graceful read-only fallback.
  - **Layer 2 (Live workspace, zero spawns)**: Detects CWD, Git repository/root (pure filesystem `.git` walk), `.gitignore`, WSL path boundaries, and local project runtimes (`.venv`, `node_modules/.bin`, `uv.lock`, `pnpm-lock.yaml`, `Cargo.toml`, `go.mod`, etc.) in real time.
- **Real-world binary disambiguation**:
  - Rejects broken Windows Store `Microsoft\WindowsApps\python*.exe` stubs.
  - Distinguishes `ast-grep` from Linux `shadow-utils` `sg`.
  - Distinguishes Mike Farah Go `yq` v4 from Kislyuk Python `yq`.
  - Resolves Debian/Ubuntu aliases (`fdfind`, `batcat`).
  - Checks liveness for Windows Everything CLI (`es.exe`) and WSL distros before advertising them.
  - Discovers Git Bash from `git.exe` sibling directories even when `bash` is not on `PATH`.
- **CLI-first 7-domain routing**: File discovery, full-text/regex search, Git-aware & history search, structured data (JSON/YAML/TOML/SQLite), AST/symbol search, Windows global search (`es.exe`), and safe cross-platform command execution.
- **3-tier safety guardrails & token budgeting**: Enforces two-phase searches, 100-line / 200-column defaults, non-interactive flags, UTF-8 encoding fixes, in-place host shell syntax, and mandatory dry-run/confirmation before destructive commands.
- **Graceful fallback + one-time install tip**: Never blocks on missing tools; appends a single package-manager-matched install hint per session only when degradation occurs.

Full Chinese architecture & design documentation is persisted in [docs/DESIGN.md](./docs/DESIGN.md).

---

## Repository Layout

```text
local-toolkit-skill/
├── README.md
├── docs/DESIGN.md                         # Persisted architecture & design spec
├── scripts/
│   ├── install.ps1                        # Windows installer (default: ~/.agents/skills/local-toolkit)
│   └── install.sh                         # macOS / Linux installer
├── tests/
│   ├── test_probe.ps1                     # Windows probe, cache & mock disambiguation suite
│   ├── test_probe.sh                      # POSIX sh probe, cache & mock disambiguation suite
│   └── verify_skill.py                    # Skill frontmatter, link & token-budget linter
└── skills/local-toolkit/                  # Portable Agent Skill bundle
    ├── SKILL.md                           # Concise English routing manual + EN/ZH triggers
    ├── scripts/
    │   ├── probe.ps1
    │   └── probe.sh
    └── references/
        ├── shell-windows.md
        ├── shell-posix.md
        ├── search-recipes.md
        ├── structured-and-ast.md
        └── install-hints.md
```

---

## Installation

### Windows (PowerShell 5.1 / pwsh)

```powershell
# Default: install to ~/.agents/skills/local-toolkit (Antigravity / Codex / OpenCode)
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1

# Install for another agent or multiple agents
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1 -Agent claude
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1 -Agent cursor
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1 -Agent all

# Install to a custom workspace (.agents/skills/local-toolkit)
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1 -TargetPath "D:\my-repo\.agents\skills\local-toolkit"
```

### macOS / Linux / Git Bash / WSL

```sh
# Default: install to ~/.agents/skills/local-toolkit
sh ./scripts/install.sh

# Install for specific agents (--agent agents|claude|codex|cursor|all)
sh ./scripts/install.sh --agent claude
sh ./scripts/install.sh --agent all

# Install as symlink instead of copy
sh ./scripts/install.sh --link
```

---

## Running the Probe Manually

```powershell
# Windows PowerShell
powershell -NoProfile -ExecutionPolicy Bypass -File .\skills\local-toolkit\scripts\probe.ps1 --pretty
powershell -NoProfile -ExecutionPolicy Bypass -File .\skills\local-toolkit\scripts\probe.ps1 --refresh --pretty
```

```sh
# macOS / Linux / Git Bash / WSL
sh ./skills/local-toolkit/scripts/probe.sh --pretty
sh ./skills/local-toolkit/scripts/probe.sh --refresh --pretty
```

Supported flags on both probes:
- `--refresh`: Ignore existing machine cache and re-probe tools.
- `--no-cache`: Probe without reading or writing cache files.
- `--pretty`: Format JSON output with indentation (default is single-line compact JSON).
- `--cache-dir <path>`: Override cache directory (primarily for tests or custom environments).

---

## Running Automated Verification

```powershell
# 1. Windows PowerShell probe & disambiguation test suite
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\test_probe.ps1

# 2. POSIX sh probe test suite (macOS / Linux / WSL / Git Bash sh.exe)
sh ./tests/test_probe.sh

# 3. Skill structure, frontmatter, links & line-budget linter
python ./tests/verify_skill.py
```

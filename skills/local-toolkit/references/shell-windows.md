# Windows Shell Reference (PowerShell 5.1, pwsh 7, cmd, Git Bash, WSL)

Load this guide only when operating on Windows (`os.family == "windows"`).

## 1. PowerShell 5.1 vs pwsh 7 Syntax

| Need | PowerShell 5.1 (`chain_op: ";"`) | pwsh 7+ (`chain_op: "&&"`) |
| :--- | :--- | :--- |
| Chain dependent commands | `cmd1; if ($LASTEXITCODE -eq 0) { cmd2 }` | `cmd1 && cmd2` |
| Chain independent commands | `cmd1; cmd2` | `cmd1; cmd2` |
| Temporary env var for one cmd | `$env:GIT_PAGER='cat'; git log -n 20` | `$env:GIT_PAGER='cat'; git log -n 20` |
| Redirect stderr to stdout | `cmd 2>&1` | `cmd 2>&1` |
| Suppress stderr | `cmd 2>$null` | `cmd 2>$null` |
| Head first N lines | `cmd \| Select-Object -First 100` | `cmd \| Select-Object -First 100` |
| Tail last N lines | `cmd \| Select-Object -Last 80` | `cmd \| Select-Object -Last 80` |

## 2. UTF-8 Encoding Fix (Prevent Mojibake on Non-UTF8 Consoles)

Whenever `shell.utf8_fix_needed == true` or reading/printing non-ASCII filenames/text:

```powershell
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
$OutputEncoding = [Console]::OutputEncoding
$env:PYTHONUTF8 = '1'
```

- **UTF-8 BOM trap (PS 5.1)**: `Set-Content -Encoding UTF8` in PowerShell 5.1 writes a UTF-8 BOM that breaks strict JSON/TOML parsers. When writing UTF-8 files without BOM, use `[IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding($false)))`. When reading Windows files in Python, prefer `encoding='utf-8-sig'`.

## 3. PowerShell Alias Collisions (High-Frequency Traps)

Never assume these names behave like POSIX utilities in PowerShell:

| Command | PowerShell Trap | Safe Replacement |
| :--- | :--- | :--- |
| `find` | Calls Windows `find.exe` (line filter), NOT GNU `find` | Use `fd`, `rg --files`, or `Get-ChildItem` |
| `where` | Alias for `Where-Object` | Use `where.exe <bin>` or `Get-Command <bin>` |
| `curl` / `wget` | Alias for `Invoke-WebRequest` | Use `curl.exe` explicitly |
| `sort` | Alias for `Sort-Object` (different flags) | Use `Sort-Object -Unique` or `sort.exe` |
| `diff` | Alias for `Compare-Object` | Use `git diff --no-index` |
| `ls` / `cat` / `rm` | Aliases for `Get-ChildItem` / `Get-Content` / `Remove-Item` | Use native cmdlet flags (`-Recurse`, `-First`, `-Force`), NOT `-la`, `-rf`, `-n` |

## 4. Quoting Native CLI Arguments in PowerShell

- Prefer **single quotes `'...'`** for regexes and globs so PowerShell does not expand `$var` or backticks:
  ```powershell
  rg -n 'function\s+\w+\(' -g '!*.min.js' --max-count 20 --max-columns 200
  ```
- Inside single quotes, escape a literal single quote by doubling it (`''`).
- When passing JSON or complex double-quoted expressions to `jq` / `node -e` / `python -c` in PowerShell 5.1, prefer single quotes outside or pass the filename as `sys.argv[1]` (PS 5.1 strips unescaped inner `"` when passing to native `.exe`!). PowerShell does **NOT** support POSIX `< file` stdin redirection — pipe via `Get-Content -LiteralPath ... -Raw -Encoding UTF8 |` instead:
  ```powershell
  Get-Content -LiteralPath package.json -Raw -Encoding UTF8 | python -c 'import json,sys; d=json.load(sys.stdin); print(list(d.keys()))'
  ```
- **Bracket `[id]` wildcard trap**: PowerShell cmdlets (`Set-Location`, `Get-ChildItem`, `Get-Content`, `Test-Path`, `Remove-Item`) treat `[...]` in `-Path` as wildcard character classes (breaking Next.js/SvelteKit paths like `app/posts/[id]`). Always pass `-LiteralPath` when a path may contain square brackets.

## 5. Project Local Runtimes on Windows

When `workspace.runtimes` reports local environments, invoke them directly:
- Python venv: `.\.venv\Scripts\python.exe` or `uv run <cmd>` (when `uv.lock` exists)
- Node local bins: `.\node_modules\.bin\<tool>.cmd` or `npx --no-install <tool>` / `pnpm exec <tool>`

## 6. Conditional Cross-Shell Escalation

Only cross-invoke another shell when one of these triggers matches:

1. **WSL path boundary** (`os.wsl_path == true`, e.g., `\\wsl$\Ubuntu\home\...` or `\\wsl.localhost\...`):
   ```powershell
   wsl --cd /home/user/project -- rg -n 'pattern' --max-count 20
   ```
2. **POSIX-only pipeline tool exclusively in Git Bash** (when `git-bash` is in `shell.alt_shells`):
   ```powershell
   & "C:\Program Files\Git\bin\bash.exe" -lc "cd '/c/path/to/repo' && <posix_pipeline>"
   ```
3. **PowerShell 7 feature required** (when `pwsh` is in `shell.alt_shells`):
   ```powershell
   pwsh -NoProfile -Command "<command>"
   ```

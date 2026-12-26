# Search Recipes (File Discovery, Full-Text, Everything CLI, Git)

Load this guide when crafting complex search or fallback commands. Always enforce
the output budget (**≤ 100 lines**, **≤ 200 columns**, two-phase `-l`/`-c` first).

---

## 1. Project File Discovery (`routing.file_find`)

### Tier 1: `fd` / `fdfind`
```sh
# Find files by name pattern (respects .gitignore, capped at 100)
fd -t f --max-results 100 'pattern' .

# Filter by extension and exclude tests
fd -t f -e ts -e tsx -E '*.test.*' --max-results 100 .

# Include hidden/ignored files ONLY when explicitly needed
fd -H -I --max-results 100 '.env' .

# Directory overview (depth 3)
fd -d 3 --max-results 100 .
```
*(Substitute `fdfind` when `tools.fd == "fdfind"`.)*

### Tier 2: `rg --files` or `git ls-files`
```sh
# rg file listing filtered by glob
rg --files -g '*.py' -g '!**/__pycache__/**' | head -n 100

# Git-tracked files (ultra-fast in large repos)
git ls-files '*.ts' '*.tsx' | head -n 100
```
*(On Windows PowerShell, replace `| head -n 100` with `| Select-Object -First 100`.)*

### Tier 3 Native Fallbacks
- **POSIX `find`** (always prune noise directories!):
  ```sh
  find . \( -name .git -o -name node_modules -o -name dist -o -name build -o -name target -o -name .venv \) -prune -o -type f -name '*pattern*' -print | head -n 100
  ```
- **Windows PowerShell pruned file walk** (truly prunes noise dirs before descending; handles `[id]` brackets literally; stops at 100):
  ```powershell
  $skip='^(\.git|node_modules|dist|build|target|\.venv)$'; $q=[Collections.Generic.Stack[string]]::new(); $q.Push((Get-Location).ProviderPath); $out=@()
  while($q.Count -and $out.Count -lt 100){ $d=$q.Pop(); try{ foreach($s in [IO.Directory]::EnumerateDirectories($d)){ if([IO.Path]::GetFileName($s) -notmatch $skip){ $q.Push($s) } }; foreach($f in [IO.Directory]::EnumerateFiles($d,'*pattern*')){ $out+=$f; if($out.Count -ge 100){ break } } }catch{} }; $out
  ```
- **Windows PowerShell pruned directory tree fallback** (depth ≤ 3, skips noise dirs; never use Windows `tree.com`):
  ```powershell
  $skip='^(\.git|node_modules|dist|build|target|\.venv)$'; $root=(Get-Location).ProviderPath; $q=[Collections.Generic.Queue[object]]::new(); $q.Enqueue(@($root,0)); $out=@()
  while($q.Count -and $out.Count -lt 100){ $cur=$q.Dequeue(); if($cur[1] -ge 3){ continue }; try{ foreach($s in [IO.Directory]::EnumerateDirectories($cur[0])){ if([IO.Path]::GetFileName($s) -notmatch $skip){ $out+=$s.Substring($root.Length+1)+'\'; $q.Enqueue(@($s,$cur[1]+1)) } } }catch{} }; $out | Select-Object -First 100
  ```

---

## 2. Full-Text & Regex Search (`routing.text_search`)

### Tier 1: `rg` (ripgrep)
```sh
# Phase 1: check match volume first on unknown/large scopes
rg -c 'pattern' . | head -n 50
rg -l 'pattern' . | head -n 50

# Phase 2: targeted matches with line numbers, bounded per-file & global lines, and column width
# (On Windows PowerShell, replace `| head -n 100` with `| Select-Object -First 100`)
rg -n -C 2 --max-count 20 --max-columns 200 --max-columns-preview 'pattern' src/ | head -n 100

# Fixed literal string (skip regex escaping)
rg -n -F --max-count 20 --max-columns 200 'exact.literal(call)' src/ | head -n 100

# Language-filtered search (-t py, -t ts, -t rust, -t go, etc.)
rg -n -t py --max-count 20 --max-columns 200 'def\s+authenticate' . | head -n 100

# Multiline regex search
rg -n -U --max-count 15 --max-columns 200 'struct\s+Config\s*\{[\s\S]*?timeout' src/ | head -n 100
```

### Tier 2: `ugrep` / `ag` / `git grep`
```sh
# ugrep
ugrep -rn --ignore-files -m 20 'pattern' . | head -n 100

# ag (the_silver_searcher)
ag --nogroup -m 20 'pattern' . | head -n 100

# git grep (fast inside Git repos, tracked files only)
git --no-pager grep -n -I --max-count=20 'pattern' -- 'src/' | head -n 100
```

### Tier 3 Native Fallbacks
- **POSIX `grep`**:
  ```sh
  grep -rnI -E --exclude-dir=.git --exclude-dir=node_modules --exclude-dir=dist --exclude-dir=target --exclude-dir=.venv -m 20 'pattern' . | head -n 100
  ```
- **Windows PowerShell pruned `Select-String`** (prunes noise dirs before scanning; handles `[id]` via `-LiteralPath`; forces UTF-8 and truncates long lines):
  ```powershell
  $skip='^(\.git|node_modules|dist|build|target|\.venv)$'; $q=[Collections.Generic.Stack[string]]::new(); $q.Push((Get-Location).ProviderPath); $files=@()
  while($q.Count){ $d=$q.Pop(); try{ foreach($s in [IO.Directory]::EnumerateDirectories($d)){ if([IO.Path]::GetFileName($s) -notmatch $skip){ $q.Push($s) } }; foreach($f in [IO.Directory]::EnumerateFiles($d)){ if($f -match '\.(py|ts|tsx|js|jsx|md|json|go|rs)$'){ $files+=$f } } }catch{} }
  $files | ForEach-Object { Select-String -LiteralPath $_ -Encoding UTF8 -Pattern 'pattern' } | Select-Object -First 100 Path, LineNumber, @{N='Line';E={if($_.Line.Length -gt 200){$_.Line.Substring(0,200)+'...'}else{$_.Line}}}
  ```

---

## 3. Windows Global Search via Everything CLI (`routing.global_find == "es"`)

Use ONLY when `tools.es == "ready"` and the user needs cross-directory or whole-machine file lookup outside the current project.

```powershell
# Always cap results with -n and filter by path/extension/type
es -n 50 'ext:pdf invoice 2026'
es -n 50 'path:"D:\Projects" ext:json package.json'
es -n 50 -r '^settings.*\.ya?ml$'
es -n 50 /ad 'my-folder-name'    # directories only
es -n 50 /a-d 'exact-name.exe'   # files only
```

If `tools.es == "service_stopped"`, notify the user that Everything CLI is installed but the Everything service/GUI is not running, and fall back to a directory-scoped `fd` / `Get-ChildItem` search.

---

## 4. Git-Aware & Change History Search (`routing.git_ops == "git"`)

Always force `--no-pager` (or `GIT_PAGER=cat`) and limit log depth:

```sh
# Workspace status & compact diff overview
git --no-pager status -sb
git --no-pager diff --stat

# Recent commit overview
git --no-pager log -n 20 --oneline --decorate

# Pickaxe: find commits that added/removed a literal string (-S) or regex (-G)
git --no-pager log -n 15 --oneline -S 'symbolName'
git --no-pager log -n 15 --oneline -G 'regex_pattern' -- path/to/dir

# Inspect a specific commit summary without blowing context
git --no-pager show --stat <commit>
```

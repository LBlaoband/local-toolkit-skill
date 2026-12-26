# POSIX Shell Reference (macOS, Linux, Git Bash, WSL)

Load this guide only when operating on macOS, Linux, WSL, or POSIX `sh`/`bash`/`zsh`.

## 1. Non-Interactive & Clean Output Prefix

Always disable pagers and ANSI clutter on commands that may paginate or prompt:

```sh
CI=1 GIT_PAGER=cat PAGER=cat NO_COLOR=1 <command>
```

When `shell.utf8_fix_needed == true`:

```sh
LC_ALL=C.UTF-8 LANG=C.UTF-8 <command>
```
*(On macOS where `C.UTF-8` may be absent, use `LC_ALL=en_US.UTF-8`.)*

## 2. macOS BSD vs Linux GNU Differences

Check `tools.grep_flavor` (`gnu`, `gnu-ggrep`, or `bsd`) and `os.family`:

| Task | GNU (Linux / `g*` on macOS) | macOS BSD Native | Portable / Recommended |
| :--- | :--- | :--- | :--- |
| Recursive grep w/ binary skip | `grep -rnI --exclude-dir=.git --exclude-dir=node_modules 'pat' .` | Same (`-r -n -I` supported on modern BSD grep) | Prefer `rg` or `git grep` |
| Regex extended mode | `grep -E` | `grep -E` | Always use `-E` (avoid `-P` on BSD!) |
| In-place `sed` (Tier 3!) | `sed -i 's/a/b/g' file` | `sed -i '' 's/a/b/g' file` | Preview first without `-i`; confirm before Tier 3 edit |
| `xargs` skip empty input | `xargs -r` | No `-r` on older macOS (BSD skips empty by default!) | Guard input or use `find ... -exec ... +` |
| Resolve canonical path | `readlink -f path` | `realpath path` or `python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))'` | Avoid `readlink -f` on older macOS |
| `find` depth / max results | `find . -maxdepth 3 ... \| head -n 100` | Same | Prefer `fd` / `rg --files` |

## 3. Safe Filename Handling & Piping

- Always quote variable expansions: `"$file"`, `"$dir"`.
- For filenames containing spaces or special characters, use NUL delimiters:
  ```sh
  fd -t f -0 '*.ts' | xargs -0 rg -l 'export default' | head -n 100
  ```
- Avoid `ls` in pipes; use `fd`, `rg --files`, or `find`.

## 4. Project Local Runtimes on POSIX

When `workspace.runtimes` / `manifests` indicate local environments:
- Python venv: `./.venv/bin/python`, `./.venv/bin/pytest`, or `uv run <cmd>`
- Node local bins: `./node_modules/.bin/<tool>`, `pnpm exec <tool>`, or `npx --no-install <tool>`

## 5. WSL Boundary Note

If `os.is_wsl == true` and `os.wsl_path == true` (working under `/mnt/c/...` from WSL), filesystem metadata walks (`find`, `git status`, `rg` on huge trees) across the 9P mount are significantly slower than native Linux paths. Limit depth/globs aggressively (`rg -g '*.ts'`, `fd -d 4`) or narrow to the exact target subdirectory.

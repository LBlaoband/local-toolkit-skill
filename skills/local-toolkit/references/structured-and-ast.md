# Structured Data & AST / Symbol Search Recipes

Load this guide when querying JSON, YAML, TOML, SQLite, or searching code by AST / symbol structure.

---

## 1. JSON (`routing.json`)

Always inspect top-level keys/shape first on large JSON files before dumping data.

### Tier 1: `jq`
```sh
# Inspect top-level keys or array length
jq 'if type=="object" then keys else length end' data.json

# Extract bounded slice / projected fields
jq '.[0:20] | map({id, name, status})' items.json

# Filter and output raw strings
jq -r '.scripts | to_entries[] | "\(.key): \(.value)"' package.json
```

### Tier 2: Python (`python` / `python3`)
```sh
# Uses utf-8-sig to handle both standard UTF-8 and Windows UTF-8-with-BOM files; no nested quotes (PS 5.1 & bash safe)
python -c "import json,sys; d=json.load(open(sys.argv[1], encoding='utf-8-sig')); print(list(d.keys())[:50] if isinstance(d,dict) else len(d))" data.json
```

### Tier 3: Node / PowerShell `ConvertFrom-Json`
```sh
# Strip optional UTF-8 BOM (common in files created by Windows PowerShell 5.1)
node -e "const d=JSON.parse(require('fs').readFileSync(process.argv[1],'utf8').replace(/^\uFEFF/,'')); console.log(Array.isArray(d)?d.length:Object.keys(d).slice(0,50))" data.json
```
```powershell
(Get-Content -LiteralPath package.json -Raw -Encoding UTF8 | ConvertFrom-Json).scripts
```

---

## 2. YAML & TOML (`routing.yaml`)

**CRITICAL**: Check `tools.yq.flavor` before invoking `yq`! The two `yq` implementations have incompatible syntax. If `routing.yaml` is `null`, neither `yq` nor Python `PyYAML` is installed (still use Python `tomllib` for TOML on Python 3.11+, or bounded `rg` for simple YAML key lookup).

| Operation | Mike Farah Go `yq` (`yq:mikefarah`) | Kislyuk Python `yq` (`yq:kislyuk`) |
| :--- | :--- | :--- |
| Query key | `yq '.services \| keys' docker-compose.yml` | `yq -r '.services \| keys' docker-compose.yml` |
| Extract raw value | `yq '.metadata.name' deploy.yaml` | `yq -r '.metadata.name' deploy.yaml` |
| Convert YAML → JSON | `yq -o=json '.' file.yaml` | `yq '.' file.yaml` |
| Query TOML | `yq -p=toml '.project.dependencies' pyproject.toml` | Use `tomlq` or Python `tomllib` |

### Python Fallback (TOML built-in on Python 3.11+; YAML if PyYAML installed)
```sh
# TOML (zero third-party deps on Python 3.11+; utf-8-sig handles Windows BOM files safely)
python -c "import tomllib,sys; d=tomllib.loads(open(sys.argv[1], encoding='utf-8-sig').read()); print(list(d.keys()))" pyproject.toml

# YAML (if PyYAML available)
python -c "import yaml,sys; d=yaml.safe_load(open(sys.argv[1], encoding='utf-8-sig')); print(list(d.keys())[:50])" config.yaml
```

---

## 3. SQLite (`tools.sqlite3` or Python `sqlite3`)

Always open **read-only** for inspection and enforce `LIMIT`!

```sh
# Tier 1: sqlite3 CLI (read-only mode)
sqlite3 -readonly app.db ".tables"
sqlite3 -readonly app.db ".schema users"
sqlite3 -readonly -header -column app.db "SELECT id, email, created_at FROM users LIMIT 20;"

# Tier 2: Python built-in sqlite3 (RFC-safe read-only file URI — safely handles #, ?, spaces; zero nested quotes)
python -c "import pathlib,sqlite3,sys; u=pathlib.Path(sys.argv[1]).resolve().as_uri()+'?mode=ro'; c=sqlite3.connect(u,uri=True); print([r[0] for r in c.execute('SELECT name FROM sqlite_master WHERE type=?',('table',))])" app.db
```

---

## 4. Code Structure, AST & Symbol Search (`routing.ast`)

### Tier 1: `ast-grep` (or verified `sg`)
```sh
# Find function/method calls structurally (ignores comments & strings!)
ast-grep run -p 'fetch($URL, $$$OPTS)' -l ts src/

# Find Python class definitions inheriting from a base class
ast-grep run -p 'class $NAME(BaseModel): $$$BODY' -l py src/

# Find Go error-handling pattern
ast-grep run -p 'if err != nil { $$$ }' -l go .
```
*(Remember: `ast-grep run --rewrite ... --update-all` is a **Tier 3 destructive edit** — ALWAYS run without `--update-all` first to preview the diff and ask for user confirmation!)*

### Tier 2: Universal `ctags`
```sh
# List symbols in a file or directory without writing a persistent tags file
ctags -x --sort=no src/auth.py | head -n 100
```

### Tier 3: Language-Scoped `rg` Symbol Heuristics (`routing.ast == "rg-heuristic"`)
*(Note: `--max-count` caps matches **per file**; always pipe to `| head -n 100` on POSIX or `| Select-Object -First 100` on PowerShell to enforce the global 100-line cap.)*
```sh
# TypeScript / JavaScript definitions & exports
rg -n -t ts -t js --max-count 30 --max-columns 200 '^\s*(export\s+)?(async\s+)?(function|class|interface|type|const\s+\w+\s*=)' src/ | head -n 100

# Python definitions
rg -n -t py --max-count 30 --max-columns 200 '^\s*(async\s+def|def|class)\s+\w+' src/ | head -n 100

# Go definitions
rg -n -t go --max-count 30 --max-columns 200 '^\s*(func(\s*\([^)]+\))?\s+\w+|type\s+\w+\s+(struct|interface))' . | head -n 100

# Rust definitions
rg -n -t rust --max-count 30 --max-columns 200 '^\s*(pub(\([^)]+\))?\s+)?(async\s+)?(fn|struct|enum|trait|impl)\s+' src/ | head -n 100
```

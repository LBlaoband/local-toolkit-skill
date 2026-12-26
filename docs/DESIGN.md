# `local-toolkit` — 通用 Agent 本地命令调用与文件检索 Skill 设计文档

> 本文档为 `local-toolkit` 项目的正式落盘设计文档，完整记录架构目标、核心决策、双层探测与缓存引擎、二进制消歧规则、七大能力 CLI 优先路由矩阵、三层安全护栏、多 Shell 适配策略、渐进式披露目录组织以及验证体系。

---

## 1. 背景与核心目标

不同操作系统（Windows PowerShell 5.1 / pwsh 7 / cmd / Git Bash / WSL、macOS BSD 工具链、Linux GNU/Alpine 环境）与不同 AI Coding Agent（Antigravity、Claude Code、Codex、Cursor、OpenCode 等）在本地命令执行和文件检索上存在大量碎片化差异：

1. **盲猜工具导致失败或低效**：在没有 `rg` / `fd` / `jq` 的机器上直接拼装命令报错，或在有 `rg` / `fd` / `es.exe` 的机器上退化为缓慢的 `find` / `Get-ChildItem -Recurse` 扫描整个 `node_modules`。
2. **跨 Shell 语法与编码陷阱**：Windows PowerShell 5.1 不支持 `&&`、默认中文终端编码容易导致 UTF-8 乱码、PowerShell 别名（`find`/`where`/`curl`/`sort`/`diff`）与 POSIX 工具同名冲突、嵌套 `bash -c` 引发引号地狱。
3. **二进制同名异义陷阱**：Linux 上 `sg` 常是 `shadow-utils` 而非 `ast-grep`；Windows 上 `python3` 常命中 `Microsoft\WindowsApps` 商店假桩；`yq` 存在语法互不兼容的 Go v4 与 Python 两个流派；`es.exe` 装了但 Everything 后台未运行；`wsl.exe` 存在但机器并未安装任何 Linux 发行版。
4. **上下文爆炸与命令风险**：无上限的全量输出撑爆 LLM 上下文窗口；交互式分页器（`git log` / `less`）挂起命令；破坏性操作缺乏前置预览。

**`local-toolkit` 的目标**是提供一个遵循开放 Agent Skills（`SKILL.md`）标准的**跨平台、跨 Agent 通用 Skill**：先用极速零依赖探针摸清本机与当前工作区画像，再以 **CLI 工具优先** 策略路由到最合适的原生命令，全程强制执行输出预算与三层安全护栏。

---

## 2. 关键架构决策总览

| 维度 | 最终设计决策 |
| :--- | :--- |
| **适用范围** | 跨平台（Windows / macOS / Linux）+ 跨 Agent 通用（Antigravity / Claude Code / Codex / Cursor / OpenCode） |
| **整体架构** | **混合架构**：零依赖双平台探针脚本（`probe.ps1` + `probe.sh`）+ 精简主路由文档（`SKILL.md`）+ 按需加载的模块化手册（`references/`） |
| **工具优先级** | **CLI 工具优先**：文件发现、全文检索、Git/结构化/AST 查询与本地命令统一优先通过探针选出的最优原生 CLI 工具执行，保证跨 Agent 行为一致 |
| **能力矩阵** | **3 大核心**（文件发现与目录总览、全文正则检索、跨平台本地命令调用与安全控流）+ **4 大扩展**（Git 感知与历史、结构化数据、代码结构/AST、Windows Everything `es.exe` 整机检索） |
| **探测与缓存** | **Fast-Path + 双层探测**：单条明确简单命令跳过探针直出；复杂/检索任务走 Layer 1 机器级缓存（按 `hash(OS + ActiveShell + normalized_PATH)` 建单文件，内置 `PATH` 目录 `mtime` 签名自动失效，TTL 6 小时，支持 `--refresh` / `--no-cache`，只读环境无声降级）+ Layer 2 工作区/Git/运行时实时扫描 |
| **缺失工具处理** | **先无感降级完成任务，再一次性提示**：根据探测到的包管理器生成精确安装建议，同一缺失工具每会话至多提示 1 次，绝不静默自动安装 |
| **安全控制深度** | **三层安全分级**（Tier 1 只读 / Tier 2 工作区受控执行 / Tier 3 高危操作必须 dry-run 预览并经用户确认）+ 强制 UTF-8 / 非交互环境变量 / 输出截断 + 项目本地运行时优先 |
| **多 Shell 策略** | **原地适配优先，按需跨壳**：默认直接使用当前宿主 Shell 语法调用原生可执行文件；仅在 WSL 路径边界、POSIX 独有管道工具或明确需要 `pwsh 7` 特性时显式跨壳 |
| **文档语言** | `SKILL.md` 与 `references/` 使用**精炼英文**（省 Token、跨模型遵循度最高）；`frontmatter.description` 包含**中英双语触发词** |

---

## 3. 系统架构与工作流

```mermaid
flowchart TD
    A["用户发起文件检索或本地命令请求"] --> FP{"单条明确且无需路由的简单命令?"}
    FP -- "是 (Fast-Path)" --> F
    FP -- "否" --> B{"当前上下文已有本目录最新环境画像?"}
    B -- "否 / 切换目录 / 需刷新" --> C["单次运行 probe.ps1 或 probe.sh"]
    B -- "是" --> E["按 probe.routing 选定最优原生工具"]
    C --> D["Layer 1: 机器级工具缓存<br/>Layer 2: 工作区 / Git / 运行时实时检测"]
    D --> E
    E --> F{"安全分级判定"}
    F -- "Tier 1 只读检索/诊断" --> G["原地 Shell 执行（UTF-8 + 非交互 + 输出限流）"]
    F -- "Tier 2 工作区构建/测试/受控写入" --> H["优先使用项目本地运行时（限时 + 聚焦错误）"]
    F -- "Tier 3 高危/破坏/系统级修改" --> I["先 Dry-Run 预览并获用户明确确认"]
    I --> G
    G --> J{"本次是否触发首选工具降级?"}
    H --> J
    J -- "是（本会话尚未提示）" --> K["返回结果 + 末尾附 1 条对应包管理器的安装建议"]
    J -- "否" --> L["直接返回结构化结果"]
```

### 3.1 渐进式披露（Progressive Disclosure）分层

1. **常驻发现层（Frontmatter）**：`name: local-toolkit` 与精炼的中英双语 `description`（含显式负触发边界，避免单条 `git status` 等简单命令误激活）。
2. **主控路由层（`SKILL.md`，严格控制 ≤ 120 行且 ≤ 6,000 字节）**：内置 **Fast-Path 跳过探针规则**（单条明确命令免探针直出，仅保留安全/UTF-8 护栏），并精简呈现探针入口、7 域路由简表、三层安全与输出预算铁律、降级提示规则及 `references/` 按需加载表。
3. **按需参考层（`references/*.md`）**：按平台与领域拆分为 5 份独立文档，Agent 仅在命中对应平台或检索场景时读取，杜绝无关规则占用上下文：
   - `references/shell-windows.md`
   - `references/shell-posix.md`
   - `references/search-recipes.md`
   - `references/structured-and-ast.md`
   - `references/install-hints.md`

---

## 4. 环境探测引擎设计（`probe.ps1` & `probe.sh`）

### 4.1 零依赖与命令行契约

- **Windows**：兼容 PowerShell 5.1+ 与 PowerShell 7（`pwsh`），调用方式：
  `powershell -NoProfile -ExecutionPolicy Bypass -File "<skill_dir>/scripts/probe.ps1" [--refresh] [--no-cache] [--pretty] [--cache-dir <dir>]`
- **Unix / macOS / Linux / Git Bash / WSL**：严格遵守 POSIX `sh`（无 bashism、不依赖 `python`/`jq`），调用方式：
  `sh "<skill_dir>/scripts/probe.sh" [--refresh] [--no-cache] [--pretty] [--cache-dir <dir>]`

### 4.2 双层探测与缓存失效策略

| 层级 | 内容 | 缓存策略 |
| :--- | :--- | :--- |
| **Layer 1（机器级）** | OS 家族与架构、当前 Shell 与链接符、UTF-8 修正需求、可用替代 Shell、包管理器优先级列表、所有候选工具实名与流派消歧、预计算工具路由与缺失安装建议 | 缓存至 `%LOCALAPPDATA%\Temp\local-toolkit\`（Windows）或 `${XDG_CACHE_HOME:-$HOME/.cache}/local-toolkit/`（POSIX），文件名键为 `sha256(os + shell + normalized_PATH)` 前 16 位（仅精准剔除已知的每会话随机 shim 如 `plugin_cli_shims/agy-plugin-cli-*`，保留正常 `Temp`/`/tmp` 工具链路径），并在缓存体内保存各 `PATH` 已存在目录的 `mtime` 签名（`path_mtime_sig`）；TTL 默认 **21600 秒（6 小时）**，`PATH` 变更或**任意已有 `PATH` 目录增删可执行文件**均会自动即时失效并原地覆写；写失败时静默退化为无缓存 |
| **Layer 2（工作区级）** | `cwd`、`is_git`、`git_root`、`has_gitignore`、`wsl_path` 边界、项目本地运行时（`.venv`/`venv`/`node_modules/.bin`）及清单文件（`pyproject.toml`/`uv.lock`/`package.json`/`pnpm-lock.yaml`/`yarn.lock`/`Cargo.toml`/`go.mod`/`Makefile`/`justfile`） | 每次调用实时扫描（纯 .NET / 纯 POSIX 向上遍历 `.git`，零外部进程开销），不落盘缓存 |

### 4.3 真实世界二进制消歧规则

1. **Windows Store Python 假桩与遮蔽过滤**：`probe.ps1` 按 `PATH` 顺序检测 `python` / `python3` / `py`，跳过 `Microsoft\WindowsApps` 商店假桩；若某裸名在更高优先级 `PATH` 已被商店假桩遮蔽，则优先改用未被遮蔽的 `py` 或返回真实可执行文件的完整路径，彻底避免运行时落回假桩。同时在缺失 `yq` 时校验 `PyYAML` 可用性，避免 `routing.yaml` 盲路由到未装 `yaml` 模块的 `python`。
2. **Git Bash 兄弟目录发现**：Windows 上 `git.exe` 在 `PATH` 中时，`bash.exe` / `sh.exe` 往往位于同级安装树的 `..\bin\bash.exe` 而不在 `PATH` 中；探针会自动检查 `git.exe` 兄弟目录以准确发现 `git-bash`。
3. **`wsl.exe` 发行版存活校验**：Win11 自带 `wsl.exe`，但可能未装任何发行版（`wsl.exe -l -q` 退出非 0 且输出 UTF-16 提示）。探针仅在退出码为 `0` 且解析到至少一个非空发行版名时才将 `wsl` 列入 `alt_shells`。
4. **`ast-grep` 与 Linux `sg` 冲突消歧**：优先查 `ast-grep`；若仅发现 `sg`，必须执行 `sg --version` 并确认输出包含 `ast-grep` 才认定为结构化搜索工具，彻底排除 Linux `shadow-utils` 的 `sg`。
5. **Debian/Ubuntu 改名二进制**：自动兼容 `fd` / `fdfind` 与 `bat` / `batcat`，并在 JSON 中输出实际可调用命令名。
6. **`yq` 双流派识别**：通过 `yq --version` 区分 Mike Farah Go 版（`mikefarah`）与 Kislyuk Python 版（`kislyuk`），防止生成不兼容语法。
7. **Windows Everything CLI（`es.exe`）探活**：检测到 `es.exe` 后执行短超时探活 `es -n 1`，区分 `"ready"`（可直接整机秒搜）与 `"service_stopped"`（服务未启动，自动回退）。
8. **macOS BSD vs GNU 标记**：POSIX 探针检测 `grep` / `find` / `sed` 流派并探测 `ggrep` / `gfind` / `gsed`。
9. **Windows `tree.com` 排除与安全缓存解析**：两端探针均排除 Windows 内建 `tree.com`（无深度限制、不遵守 `.gitignore` 且 OEM 编码乱码），仅识别 GNU `tree`；`probe.sh` 采用白名单 `while IFS= read -r` 键值解析（`.kv`）替代 `. "$CACHE_FILE"`，彻底规避命令注入与严格 POSIX `dash` 语法中止风险，并通过 `run_bounded` 为外部探活命令增加超时保护。

### 4.4 统一输出 JSON 契约（`schema: 1`）

```json
{
  "meta": { "schema": 1, "cached": false, "cache_age_sec": 0 },
  "os": { "family": "windows", "arch": "x64", "is_wsl": false, "wsl_path": false },
  "shell": {
    "active": "powershell-5.1",
    "chain_op": ";",
    "utf8_fix_needed": true,
    "alt_shells": ["git-bash"]
  },
  "pkg_managers": ["winget"],
  "workspace": {
    "cwd": "C:/path/to/project",
    "is_git": true,
    "git_root": "C:/path/to/project",
    "has_gitignore": true,
    "runtimes": [".venv", "node_modules/.bin"],
    "manifests": ["pyproject.toml", "package.json"]
  },
  "tools": {
    "rg": "rg",
    "fd": "fd",
    "ugrep": null,
    "ag": null,
    "es": null,
    "git": "git",
    "jq": null,
    "yq": null,
    "ast_grep": null,
    "ctags": null,
    "sqlite3": null,
    "python": "python",
    "node": "node",
    "eza": null,
    "tree": null,
    "bat": null
  },
  "routing": {
    "file_find": "fd",
    "global_find": null,
    "text_search": "rg",
    "git_ops": "git",
    "json": "python",
    "yaml": null,
    "ast": "rg-heuristic",
    "tree": "fd -d 3"
  },
  "missing_recommended": [
    { "tool": "jq", "benefit": "Concise JSON querying & filtering", "install": "winget install jqlang.jq" },
    { "tool": "ast-grep", "benefit": "Structural AST code search", "install": "winget install ast-grep.ast-grep" },
    { "tool": "es", "benefit": "Instant whole-machine file search via Everything", "install": "winget install voidtools.Everything.CLI" }
  ]
}
```

---

## 5. 七大能力路由矩阵（CLI 优先 + 自动降级链）

| 能力域 | 首选（Tier 1） | 备选（Tier 2） | 原生兜底（Tier 3） | 默认限流与防爆策略 |
| :--- | :--- | :--- | :--- | :--- |
| **1. 文件发现与目录树** | `fd` / `fdfind` | `rg --files` → `git ls-files` | `find` / 真目录剪枝 .NET 遍历；树形 `eza --tree` → `fd -d 3` → GNU `tree` → 剪枝 PS 深度≤3（排除 `tree.com`） | 默认遵守 `.gitignore`，上限 100 条，遍历前直接剪枝 `.git`/`node_modules`/`target`/`.venv` |
| **2. 全文与正则检索** | `rg` | `ugrep` → `ag` → `git grep` | `grep -rnI` / 真目录剪枝 `Select-String -LiteralPath -Encoding UTF8` | 两段式搜索：未知规模先 `-l`/`-c`，精查加 `--max-count 20 --max-columns 200` 并配合管道全局截断 ≤ 100 行 |
| **3. Git 感知与历史** | `git ls-files` / `git grep` / `git log -S -G` | `rg` + `git status/diff` | 非 Git 目录回退常规检索 | 强制 `GIT_PAGER=cat`、`--no-pager`、`-n 20` |
| **4. 结构化数据** | JSON: `jq`；YAML: `yq`；DB: `sqlite3` | `python`（`json`/`tomllib`/`sqlite3`；YAML 仅在校验 `PyYAML` 后路由） | `node -e`（剥离 UTF-8 BOM） / PS `ConvertFrom-Json` | 先探 schema/keys/表名，再抽样提取；SQLite 用 `-readonly` 或 `Path.resolve().as_uri()+'?mode=ro'`（防 `#`/`?` 截断）+ `LIMIT` |
| **5. 代码结构 / AST** | `ast-grep`（经版本校验） | `ctags` | 语言限定 `rg -t <lang>` 定义正则 | 限定语言类型，排除构建产物，输出精确行号 |
| **6. Windows 整机检索** | `es.exe`（仅当 `es == "ready"`） | 限定路径的 `fd` / `rg --files` | 带深度上限的 `Get-ChildItem` | 强制 `-n 50` 上限与路径/扩展名过滤 |
| **7. 本地命令执行** | 当前宿主 Shell 原生执行 + 项目本地运行时 | 按需跨壳（WSL 边界 / POSIX 专属工具 / pwsh） | 宿主 Shell 内建命令 | 三层安全分级 + UTF-8 + 非交互环境 + 输出截断 |

---

## 6. 安全护栏、多 Shell 与降级提示纪律

1. **Tier 1（只读）**：直接执行，遵守 100 行 / 200 列输出预算与 ignore 规则。
2. **Tier 2（工作区构建/测试/受控写入）**：优先调用 `workspace.runtimes` 中的项目本地工具链（`.venv`、`uv run`、`node_modules/.bin`、`pnpm exec`），注入 `CI=1`、`GIT_PAGER=cat`、`PAGER=cat`、`NO_COLOR=1`，长输出聚焦错误摘要或落盘临时文件按需检索。
3. **Tier 3（破坏性/系统级操作）**：递归删除、强制改写 Git 历史（`reset --hard` / `push --force` / `clean -fd`）、杀进程、改环境变量/注册表/服务、批量原地修改（`sed -i` / `ast-grep --update-all`）——**执行前必须先做 Dry-Run 预览并获得用户明确确认**。
4. **原地适配优先**：不无故把原生二进制包在 `bash -c` 或 `pwsh -Command` 里；仅在访问 `\\wsl$\` / `\\wsl.localhost\`、需要独有 POSIX 管道工具或必需 `pwsh 7` 能力时显式跨壳。
5. **无感降级 + 一次性提示**：缺失首选 CLI 工具时先降级完成任务；若本次实际发生降级且本会话尚未提示该工具，在回复末尾附 1 行对应本机包管理器的安装命令，不刷屏、不擅自安装。

---

## 7. 目录结构与验证体系

```text
local-toolkit-skill/
├── README.md
├── README.zh-CN.md
├── docs/
│   └── DESIGN.md
├── scripts/
│   ├── install.ps1
│   └── install.sh
├── tests/
│   ├── test_probe.ps1
│   ├── test_probe.sh
│   └── verify_skill.py
└── skills/
    └── local-toolkit/
        ├── SKILL.md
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

验证包含三道自动化防线：
1. `tests/test_probe.ps1`（38 项）：实机探测、`WindowsApps` Python 假桩与遮蔽过滤、缓存命中与 `PATH` 目录 `mtime` 自动失效、`--refresh`、`PATH` 变更失效、只读/损坏/过期缓存自愈、进程树超时强杀、Mock `sg`/`yq`/`PyYAML`/`tree.com` 消歧与降级路由断言。
2. `tests/test_probe.sh`（39 项）：POSIX `sh` 语法与严格 JSON 校验、安全 `.kv` 无 `source` 防注入缓存、缓存生命周期与 `mtime` 自动失效、挂起进程超时强杀、Mock `sg`/`fdfind`/`yq`/`PyYAML` 消歧测试。
3. `tests/verify_skill.py`：校验 `SKILL.md` YAML frontmatter、中英双语触发词与负触发边界、Fast-Path 规则、≤ 120 行且 ≤ 6,000 字节预算、所有相对链接可达性、POSIX LF 换行、落盘文档存在性及全局部署同步一致性。

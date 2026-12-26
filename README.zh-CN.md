# `local-toolkit` — 环境感知的通用 Agent 本地命令调用与文件检索 Skill

[English](./README.md) | **简体中文** | [架构设计文档](./docs/DESIGN.md)

`local-toolkit` 是一个遵循开放 **Agent Skills (`SKILL.md`)** 规范的跨平台、跨 Agent 通用 Skill，适用于 **Antigravity、Claude Code、Codex、Cursor、OpenCode** 等主流 AI Coding Agent，覆盖 **Windows / macOS / Linux**。

它的核心理念是：**先探测环境，再 CLI 优先路由，全程强制输出控流与三层安全护栏**——彻底避免 Agent 在本地盲猜命令、踩中跨 Shell/编码陷阱，或因无上限检索输出撑爆上下文窗口。

---

## 核心特性

- **Fast-Path 快路径 + 超轻量 `SKILL.md`（≤ 120 行 / ≤ 6 KB）**：单条明确简单命令（如 `git status`、`pytest <file>`、`npm test`）自动跳过探针、免去多余模型轮次，同时保留安全与 UTF-8 护栏；仅在文件/代码检索、结构化/AST 查询或复杂多步工作流时触发单次环境探测。
- **零依赖双层环境探测**（Windows 使用 `probe.ps1`，兼容 PS 5.1+ 与 pwsh 7，采用纯 .NET 路径索引替代慢速 `Get-Command`；macOS / Linux / Git Bash / WSL 使用最小化 `fork` 的纯 POSIX `probe.sh`）：
  - **Layer 1（机器级缓存）**：扫描 OS/架构、当前 Shell 与链接符、UTF-8 修正需求、可用替代 Shell、包管理器、已安装并消歧后的 CLI 工具链。文件名按 `hash(OS + Shell + normalized_PATH)` 索引，并在缓存体内记录各 `PATH` 目录的 `mtime` 签名——无论 `PATH` 变更还是向已有目录（如 `WinGet\Links`、`scoop\shims`、`~/.cargo/bin`、`/opt/homebrew/bin`）增删工具，都会自动即时失效并原地刷新；默认 TTL 6 小时，支持 `--refresh` 强刷，只读沙箱自动无声降级。
  - **Layer 2（工作区级实时检测）**：零子进程实时检测当前目录（CWD）、Git 仓库与根目录、`.gitignore`、WSL 跨文件系统边界，以及项目本地运行时与清单（`.venv`、`venv`、`node_modules/.bin`、`pyproject.toml`、`uv.lock`、`package.json`、`pnpm-lock.yaml`、`Cargo.toml`、`go.mod`、`Makefile`、`justfile`）。
- **真实世界二进制陷阱消歧**：
  - 自动跳过 Windows Store 假桩（`Microsoft\WindowsApps\python3.exe`），确保路由到真实 Python。
  - 区分 `ast-grep` 与 Linux `shadow-utils` 的同名命令 `sg`。
  - 区分 Mike Farah Go 版 `yq` v4 与 Kislyuk Python 版 `yq`（语法互不兼容）。
  - 自动识别 Debian/Ubuntu 改名工具（`fdfind`、`batcat`）。
  - 对 Windows Everything CLI（`es.exe`）做短超时 IPC 探活，区分 `ready` 与 `service_stopped`。
  - 对 `wsl.exe` 做发行版存活检查，避免未装发行版的 Windows 11 误报 `wsl` 可用。
  - 即使 `bash` 不在 `PATH` 中，也能自动通过 `git.exe` 兄弟目录发现 Git Bash。
- **CLI 工具优先的七大能力域**：文件发现与目录树、全文与正则检索、Git 感知与历史追踪、结构化数据（JSON / YAML / TOML / SQLite）、代码结构与 AST/符号检索、Windows 整机极速检索（Everything）、跨平台安全本地命令执行。
- **三层安全护栏 + 防爆上下文预算**：默认两段式搜索（先 `-l`/`-c` 摸底再拉行）、默认 100 行 / 200 列截断、强制非交互环境变量、高危破坏性操作先 Dry-Run 预览并确认。
- **无感降级 + 一次性安装提示**：缺工具时先自动降级完成当前任务，不阻塞；仅在本次实际降级且本会话未提示过时，在末尾附 1 条匹配本机包管理器的安装命令，绝不擅自安装。

---

## 目录结构

```text
local-toolkit-skill/
├── README.md                          # 英文说明文档
├── README.zh-CN.md                    # 本文档（中文使用手册）
├── docs/
│   └── DESIGN.md                      # 完整架构与工程设计文档
├── scripts/
│   ├── install.ps1                    # Windows 安装脚本（默认同步至 ~/.agents/skills/local-toolkit）
│   └── install.sh                     # macOS / Linux / WSL / Git Bash 安装脚本
├── tests/
│   ├── test_probe.ps1                 # Windows 探针、缓存、消歧与降级自动化测试
│   ├── test_probe.sh                  # POSIX sh 探针与消歧自动化测试
│   └── verify_skill.py                # Frontmatter、双语触发词、链接、LF 换行与部署一致性校验
└── skills/
    └── local-toolkit/                 # ★ 可独立分发/安装的标准化 Skill 包
        ├── SKILL.md                   # 主控指令（精炼英文 + Fast-Path + 中英双语触发与负触发边界）
        ├── scripts/
        │   ├── probe.ps1              # Windows 零依赖探针
        │   └── probe.sh               # POSIX sh 零依赖探针
        └── references/                # 按需加载的模块化参考手册（渐进式披露）
            ├── shell-windows.md       # PS 5.1/pwsh 7/cmd/Git Bash/WSL 语法、编码与别名避坑
            ├── shell-posix.md         # macOS BSD vs GNU 差异与 POSIX 管道规范
            ├── search-recipes.md      # fd/rg/es/git grep/find/Select-String 检索配方
            ├── structured-and-ast.md  # jq/yq(双流派)/sqlite3/ast-grep/ctags 配方
            └── install-hints.md       # 全平台包管理器推荐工具安装速查表
```

---

## 快速安装

### Windows（PowerShell 5.1 / pwsh 7）

```powershell
# 默认安装到全局开放标准目录：~/.agents/skills/local-toolkit（适用于 Antigravity / Codex / OpenCode）
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1

# 安装到其他 Agent 目录
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1 -Agent claude
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1 -Agent cursor
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1 -Agent all

# 安装为目录联接（Junction），便于修改源码后实时生效
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1 -Link

# 安装到某个项目的局部目录（随仓库提交给团队共享）
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install.ps1 -TargetPath "D:\my-repo\.agents\skills\local-toolkit"
```

### macOS / Linux / Git Bash / WSL

```sh
# 默认安装到 ~/.agents/skills/local-toolkit
sh ./scripts/install.sh

# 指定 Agent（agents | antigravity | claude | codex | cursor | all）
sh ./scripts/install.sh --agent claude
sh ./scripts/install.sh --agent all

# 使用符号链接安装
sh ./scripts/install.sh --link

# 安装到自定义目录
sh ./scripts/install.sh --target "/path/to/repo/.agents/skills/local-toolkit"
```

---

## 手动运行环境探针

你可以随时在终端里直接运行探针，查看当前机器和工作区被识别出的工具画像与路由决策：

```powershell
# Windows PowerShell（格式化输出）
powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.agents\skills\local-toolkit\scripts\probe.ps1" --pretty

# 安装新工具后强制刷新缓存
powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.agents\skills\local-toolkit\scripts\probe.ps1" --refresh --pretty
```

```sh
# macOS / Linux / Git Bash / WSL
sh "$HOME/.agents/skills/local-toolkit/scripts/probe.sh" --pretty
sh "$HOME/.agents/skills/local-toolkit/scripts/probe.sh" --refresh --pretty
```

### 支持的参数

| 参数 | 说明 |
| :--- | :--- |
| `--refresh` | 忽略现有机器级缓存，重新扫描所有工具并更新缓存 |
| `--no-cache` | 本次不读取也不写入任何缓存文件 |
| `--pretty` | 以缩进 JSON 格式化输出（默认输出单行紧凑 JSON 以节省 Agent Token） |
| `--cache-dir <路径>` | 指定自定义缓存目录（常用于自动化测试或隔离环境） |

---

## 七大能力与路由规则速查

当 Agent 激活 `local-toolkit` 后，会先读取探针输出的 `routing` 字段，严格按以下优先级链选择最优本地工具：

| 能力域 | 首选（Tier 1） | 备选（Tier 2） | 原生兜底（Tier 3） | 默认限流保护 |
| :--- | :--- | :--- | :--- | :--- |
| **项目文件发现** | `fd` / `fdfind` | `rg --files` → `git ls-files` | `find` / `Get-ChildItem` | 默认遵守 `.gitignore`，上限 100 条 |
| **目录结构树** | `eza --tree` | `fd -d 3` → `tree` | `find` / `Get-ChildItem` | 默认深度 ≤ 3，排除构建与依赖目录 |
| **全文与正则检索** | `rg` | `ugrep` → `ag` → `git grep` | `ggrep` / `grep -rnI` / `Select-String` | 未知规模先 `-l`/`-c` 摸底，精查限 20 处/文件、200 列 |
| **Git 感知与历史** | `git ls-files` / `git grep` / `git log -S -G` | `rg` + `git status/diff` | 常规目录检索 | 强制 `--no-pager` 与 `GIT_PAGER=cat`，日志限 20 条 |
| **结构化数据** | JSON: `jq`；YAML: `yq`；DB: `sqlite3 -readonly` | `python`（`json`/`tomllib`/`sqlite3`） | `node -e` / PS `ConvertFrom-Json` | 先探 schema/keys/表结构再抽样，SQL 必加 `LIMIT` |
| **代码结构 / AST** | `ast-grep`（或经校验的 `sg`） | `ctags` | `rg -t <lang>` 语言定向定义正则 | 限定语言过滤测试/产物，输出行号 |
| **Windows 整机检索** | `es`（仅当 `tools.es == "ready"`） | 限定路径的 `fd` / `rg --files` | 限路径与深度的 `Get-ChildItem` | 强制 `-n 50` 条数上限与路径/后缀过滤 |

---

## 三层本地命令安全护栏

1. **Tier 1（只读查询与诊断）**：如 `rg`、`fd`、`es`、`git status/diff/log`、`jq`、只读 `ast-grep`、`sqlite3 -readonly`——直接执行并强制输出截断。
2. **Tier 2（工作区构建/测试/受控写入）**：如 `pytest`、`npm test`、`cargo check`、`go test`、`git add/commit`——优先使用探针检测到的项目本地运行时（`.venv`、`uv run`、`node_modules/.bin`、`pnpm exec`），强制注入 `CI=1`、`GIT_PAGER=cat`、`PAGER=cat`、`NO_COLOR=1`。
3. **Tier 3（破坏性/不可逆/系统级修改）**：如递归删除（`rm -rf` / `Remove-Item -Recurse -Force`）、强制改写 Git 历史（`git reset --hard` / `git push --force` / `git clean -fd`）、杀进程、修改注册表/环境变量/服务、批量原地改写（`sed -i` / `ast-grep --update-all`）——**必须先以 Dry-Run 预览影响范围，经用户明确确认后再执行**。

---

## 多 Shell 适配原则（Windows 重点）

- **原地适配优先**：宿主给的是 PowerShell 5.1 就生成纯 PS 5.1 语法（用 `;` 搭配 `$LASTEXITCODE`，绝不使用 `&&`），直接调用 `rg.exe`、`fd.exe`、`git.exe` 等原生二进制，避免套壳 `bash -c` 带来的转义灾难。
- **UTF-8 防乱码**：当 `shell.utf8_fix_needed == true` 时，自动前置 UTF-8 输出编码与 `$env:PYTHONUTF8 = '1'`。
- **按需跨壳**：仅在以下 3 种情况显式跨壳：
  1. 目标位于 WSL 路径（`\\wsl$\...` / `\\wsl.localhost\...`）→ 通过 `wsl --cd <linux_path> -- <cmd>` 在 Linux 侧执行。
  2. 任务明确依赖仅在 Git Bash / WSL 中存在的 POSIX 管道工具。
  3. 任务明确依赖 `pwsh` 7+ 特性且本机已安装 `pwsh`。

---

## 推荐提效工具速查（可选安装）

本 Skill 在缺失工具时会自动降级，但如果想获得极致的检索速度与体验，可按需安装以下工具（以 Windows `winget` 为例；更多包管理器见 [install-hints.md](./skills/local-toolkit/references/install-hints.md)）：

```powershell
winget install BurntSushi.ripgrep.MSVC      # rg: 极速全文正则检索
winget install sharkdp.fd                   # fd: 极速文件与目录发现
winget install jqlang.jq                    # jq: JSON 精准查询与过滤
winget install MikeFarah.yq                 # yq: YAML / TOML 查询
winget install ast-grep.ast-grep            # ast-grep: 语法树级代码结构检索
winget install voidtools.Everything.CLI     # es: Windows 整机毫秒级文件查找（需同时运行 Everything）
```

安装完成后运行一次 `probe.ps1 --refresh`（或 `probe.sh --refresh`）即可立即刷新机器画像。

---

## 自动化验证与维护

修改探针或参考文档后，运行以下三套自动化校验确保零回归：

```powershell
# 1. Windows PowerShell 探针、缓存与 Mock 消歧测试
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\test_probe.ps1

# 2. POSIX sh 探针与 Mock 消歧测试（Windows 可通过 Git bin/sh.exe 运行）
& "C:\Program Files\Git\bin\sh.exe" .\tests\test_probe.sh

# 3. Skill 元数据、中英双语触发词、相对链接、行数预算、LF 换行与全局部署一致性校验
python .\tests\verify_skill.py --check-installed "$HOME\.agents\skills\local-toolkit"
```

---

## 常见问题（FAQ）

1. **为什么 `SKILL.md` 和 `references/` 正文用英文编写？**
   英文指令对主流大模型（Gemini / Claude / GPT / Codex）更省 Token 且跨模型规则遵循度最高；同时 `SKILL.md` 顶部的 `description` 同时保留了中英文触发关键词，因此无论是中文还是英文提问都能准确触发。
2. **新装了 `jq` 或 `ast-grep` 后，Agent 会自动感知吗？**
   会。无论是新增 `PATH` 目录，还是安装到已有 `PATH` 目录（如 `WinGet\Links`、`scoop\shims`、`~/.cargo/bin`、`/opt/homebrew/bin`），探针都会通过目录 `mtime` 签名自动失效并原地刷新缓存；若希望显式重扫，也可运行一次 `probe.ps1 --refresh`（或 `probe.sh --refresh`）。
3. **如何调整缓存过期时间（TTL）？**
   分别修改 `skills/local-toolkit/scripts/probe.ps1` 中的 `$CACHE_TTL_SEC = 21600` 和 `probe.sh` 中的 `CACHE_TTL_SEC=21600`（单位：秒，默认 6 小时），然后重新运行安装脚本同步即可。

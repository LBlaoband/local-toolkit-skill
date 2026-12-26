# Recommended CLI Tool Install Hints

Load this guide only when the user asks how to install missing tools or when
`missing_recommended[].install` is `null`. Never auto-install without explicit
user request.

| Tool | Windows (`winget`) | Windows (`scoop`) | macOS (`brew`) | Debian/Ubuntu (`apt-get`) | Fedora (`dnf`) | Arch (`pacman`) | Cargo (Cross-OS) |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **`rg`** (ripgrep) | `winget install BurntSushi.ripgrep.MSVC` | `scoop install ripgrep` | `brew install ripgrep` | `sudo apt-get install -y ripgrep` | `sudo dnf install -y ripgrep` | `sudo pacman -S ripgrep` | `cargo install ripgrep` |
| **`fd`** (fd-find) | `winget install sharkdp.fd` | `scoop install fd` | `brew install fd` | `sudo apt-get install -y fd-find` *(cmd: `fdfind`)* | `sudo dnf install -y fd-find` | `sudo pacman -S fd` | `cargo install fd-find` |
| **`jq`** | `winget install jqlang.jq` | `scoop install jq` | `brew install jq` | `sudo apt-get install -y jq` | `sudo dnf install -y jq` | `sudo pacman -S jq` | — |
| **`yq`** (Go v4) | `winget install MikeFarah.yq` | `scoop install yq` | `brew install yq` | Snap/release binary (`mikefarah/yq`) | `sudo dnf install -y yq` | `sudo pacman -S go-yq` | — |
| **`ast-grep`** | `winget install ast-grep.ast-grep` | `scoop install ast-grep` | `brew install ast-grep` | `cargo install ast-grep --locked` or `npm i -g @ast-grep/cli` | `cargo install ast-grep --locked` | `sudo pacman -S ast-grep` | `cargo install ast-grep --locked` |
| **`es`** (Everything CLI) | `winget install voidtools.Everything.CLI` *(needs Everything app)* | `scoop install everything-cli` | — | — | — | — | — |
| **`eza`** | `winget install eza-community.eza` | `scoop install eza` | `brew install eza` | `sudo apt-get install -y eza` | `sudo dnf install -y eza` | `sudo pacman -S eza` | `cargo install eza` |
| **`bat`** | `winget install sharkdp.bat` | `scoop install bat` | `brew install bat` | `sudo apt-get install -y bat` *(cmd: `batcat`)* | `sudo dnf install -y bat` | `sudo pacman -S bat` | `cargo install bat` |

After installing any new tool, refresh the cached machine profile once:
- Windows: `powershell -NoProfile -ExecutionPolicy Bypass -File "<skill_dir>/scripts/probe.ps1" --refresh`
- POSIX: `sh "<skill_dir>/scripts/probe.sh" --refresh`

#!/bin/sh
# High-speed, zero-dependency POSIX sh environment probe for the local-toolkit Agent Skill.
# Minimizes subshell/external forks (fast even under MSYS2/Git Bash on Windows)
# and emits compact schema-v1 JSON to stdout.
#
# Flags: --refresh, --no-cache, --pretty, --cache-dir <path>

set -u

REFRESH=0
NO_CACHE=0
PRETTY=0
CUSTOM_CACHE_DIR=""
CACHE_TTL_SEC=21600

while [ $# -gt 0 ]; do
  case "$1" in
    --refresh) REFRESH=1 ;;
    --no-cache) NO_CACHE=1 ;;
    --pretty) PRETTY=1 ;;
    --cache-dir)
      if [ $# -ge 2 ]; then
        shift
        CUSTOM_CACHE_DIR="$1"
      fi
      ;;
    --cache-dir=*)
      CUSTOM_CACHE_DIR="${1#--cache-dir=}"
      ;;
  esac
  shift
done

CR_CHAR="$(printf '\r')"
TAB_CHAR="$(printf '\t')"
NL_CHAR='
'

# Zero-fork fast path for normal strings; falls back to sed/tr only when escaping is needed
emit_json_esc() {
  case "$1" in
    *\"*|*\\*|*"$CR_CHAR"*|*"$NL_CHAR"*|*"$TAB_CHAR"*)
      printf '%s' "$1" | tr -d '\r' | sed 's/\\/\\\\/g; s/"/\\"/g; s/	/\\t/g' | tr '\n' ' '
      ;;
    *)
      printf '%s' "$1"
      ;;
  esac
}

emit_json_str_or_null() {
  if [ -n "$1" ]; then
    printf '"'
    emit_json_esc "$1"
    printf '"'
  else
    printf 'null'
  fi
}

emit_kv_line() {
  _ek_k="$1"
  _ek_v="$2"
  case "$_ek_v" in
    *"$CR_CHAR"*|*"$NL_CHAR"*)
      _ek_v="$(printf '%s' "$_ek_v" | tr '\r\n' '  ')"
      ;;
  esac
  printf '%s=%s\n' "$_ek_k" "$_ek_v"
}

emit_csv_json_array() {
  _arr_in="$1"
  if [ -z "$_arr_in" ]; then
    printf '[]'
    return
  fi
  printf '['
  _first=1
  _old_ifs="$IFS"
  IFS=','
  set -f
  for _item in $_arr_in; do
    if [ -n "$_item" ]; then
      if [ $_first -eq 0 ]; then
        printf ','
      fi
      printf '"'
      emit_json_esc "$_item"
      printf '"'
      _first=0
    fi
  done
  set +f
  IFS="$_old_ifs"
  printf ']'
}

has_cmd() {
  command -v "$1" >/dev/null 2>&1
}

# Detect GNU/BSD timeout binary once (skip Windows System32/timeout.exe pause utility)
TIMEOUT_BIN=""
init_timeout_bin() {
  if [ -n "$TIMEOUT_BIN" ]; then return; fi
  for _tb in timeout gtimeout; do
    if _tp="$(command -v "$_tb" 2>/dev/null)"; then
      case "$_tp" in
        *[Ss]ystem32*|*[Ww]indows*) continue ;;
      esac
      TIMEOUT_BIN="$_tp"
      return
    fi
  done
  TIMEOUT_BIN="none"
}

run_bounded() {
  _rb_sec="$1"
  shift
  init_timeout_bin
  if [ "$TIMEOUT_BIN" != "none" ]; then
    "$TIMEOUT_BIN" "$_rb_sec" "$@"
  else
    "$@"
  fi
}

# Surgically strip only known per-command ephemeral agent shims from PATH before hashing
normalize_path_for_hash() {
  _np_out=""
  _np_old_ifs="$IFS"
  IFS=':'
  set -f
  for _seg in ${PATH:-}; do
    [ -z "$_seg" ] && continue
    case "$_seg" in
      /) ;;
      */) _seg="${_seg%/}" ;;
    esac
    case "$_seg" in
      */plugin_cli_shims/agy-plugin-cli-*|*\\plugin_cli_shims\\agy-plugin-cli-*) continue ;;
    esac
    case ":${_np_out}:" in
      *":${_seg}:"*) continue ;;
    esac
    _np_out="${_np_out:+${_np_out}:}${_seg}"
  done
  set +f
  IFS="$_np_old_ifs"
  NORM_PATH="$_np_out"
}

compute_path_mtime_sig() {
  CURR_MTIME_SIG=""
  [ -z "$NORM_PATH" ] && return
  if ! has_cmd stat; then
    CURR_MTIME_SIG="nostat"
    return
  fi
  _cm_old_ifs="$IFS"
  IFS=':'
  set -f
  set --
  for _seg in $NORM_PATH; do
    if [ -n "$_seg" ] && [ -d "$_seg" ]; then
      set -- "$@" "$_seg"
    fi
  done
  set +f
  IFS="$_cm_old_ifs"
  if [ $# -eq 0 ]; then
    CURR_MTIME_SIG="empty"
    return
  fi
  if [ "$OS_FAMILY" = "macos" ]; then
    _cm_raw="$(stat -f '%Fm:%N' -- "$@" 2>/dev/null || stat -f '%m:%N' -- "$@" 2>/dev/null || true)"
  else
    _cm_raw="$(stat -c '%y:%n' -- "$@" 2>/dev/null || stat -c '%Y:%n' -- "$@" 2>/dev/null || true)"
  fi
  if [ -n "$_cm_raw" ]; then
    CURR_MTIME_SIG="$(hash_key "$_cm_raw")"
  else
    CURR_MTIME_SIG="nostat"
  fi
}

hash_key() {
  _hk_in="$1"
  if has_cmd sha256sum; then
    _hk_raw="$(printf '%s' "$_hk_in" | sha256sum)"
    _hk_raw="${_hk_raw%% *}"
    printf '%.16s' "$_hk_raw"
  elif has_cmd shasum; then
    _hk_raw="$(printf '%s' "$_hk_in" | shasum -a 256)"
    _hk_raw="${_hk_raw%% *}"
    printf '%.16s' "$_hk_raw"
  elif has_cmd md5sum; then
    _hk_raw="$(printf '%s' "$_hk_in" | md5sum)"
    _hk_raw="${_hk_raw%% *}"
    printf '%.16s' "$_hk_raw"
  elif has_cmd md5; then
    _hk_raw="$(printf '%s' "$_hk_in" | md5 -q)"
    printf '%.16s' "$_hk_raw"
  else
    _hk_raw="$(printf '%s' "$_hk_in" | cksum)"
    set -- $_hk_raw
    printf '%s_%s' "${1:-0}" "${2:-0}"
  fi
}

# Single uname call to detect OS & arch (1 fork instead of 2-3)
UNAME_SM="$(uname -sm 2>/dev/null || printf 'unknown unknown')"
UNAME_S="${UNAME_SM%% *}"
UNAME_M="${UNAME_SM#* }"

case "$UNAME_S" in
  Darwin*) OS_FAMILY="macos" ;;
  Linux*)  OS_FAMILY="linux" ;;
  MINGW*|MSYS*|CYGWIN*) OS_FAMILY="windows-msys" ;;
  *) OS_FAMILY="$(printf '%s' "$UNAME_S" | tr '[:upper:]' '[:lower:]')" ;;
esac

case "$UNAME_M" in
  x86_64|amd64) OS_ARCH="x64" ;;
  aarch64|arm64) OS_ARCH="arm64" ;;
  i386|i686) OS_ARCH="x86" ;;
  *) OS_ARCH="$UNAME_M" ;;
esac

IS_WSL="false"
if [ "$OS_FAMILY" = "linux" ] && [ -r /proc/version ]; then
  IFS= read -r _proc_ver < /proc/version 2>/dev/null || _proc_ver=""
  case "$_proc_ver" in
    *[Mm]icrosoft*|*[Ww][Ss][Ll]*) IS_WSL="true" ;;
  esac
fi

# Zero-fork active shell & UTF-8 check
if [ -n "${SHELL:-}" ]; then
  ACTIVE_SHELL="${SHELL##*/}"
else
  ACTIVE_SHELL="sh"
fi
CHAIN_OP="&&"
LOCALE_VAL="${LC_ALL:-${LC_CTYPE:-${LANG:-}}}"
case "$LOCALE_VAL" in
  *[Uu][Tt][Ff]-8*|*[Uu][Tt][Ff]8*) UTF8_FIX_NEEDED="false" ;;
  *) UTF8_FIX_NEEDED="true" ;;
esac

# Resolve cache directory (isolate fallback under TMPDIR per UID)
if [ -n "$CUSTOM_CACHE_DIR" ]; then
  CACHE_DIR="$CUSTOM_CACHE_DIR"
elif [ -n "${XDG_CACHE_HOME:-}" ]; then
  CACHE_DIR="$XDG_CACHE_HOME/local-toolkit"
elif [ -n "${HOME:-}" ]; then
  CACHE_DIR="$HOME/.cache/local-toolkit"
else
  _uid="$(id -u 2>/dev/null || printf '0')"
  CACHE_DIR="${TMPDIR:-/tmp}/local-toolkit-${_uid}"
fi

normalize_path_for_hash
CACHE_HASH="$(hash_key "${OS_FAMILY}|${ACTIVE_SHELL}|${NORM_PATH}")"
CACHE_FILE="${CACHE_DIR}/machine_${CACHE_HASH}.kv"
NOW_UNIX="$(date +%s 2>/dev/null || printf '0')"
CURR_MTIME_SIG=""
if [ "$NO_CACHE" -eq 0 ]; then
  compute_path_mtime_sig
fi

CACHED="false"
CACHE_AGE_SEC=0

# Layer 1 variables
ALT_SHELLS=""
PKG_MANAGERS=""
T_RG=""
T_FD=""
T_UGREP=""
T_AG=""
T_ES=""
T_GIT=""
T_JQ=""
T_YQ_BIN=""
T_YQ_FLAVOR=""
T_AST_GREP=""
T_CTAGS=""
T_SQLITE3=""
T_PYTHON=""
T_PY_YAML=""
T_NODE=""
T_EZA=""
T_TREE=""
T_BAT=""
T_GREP_FLAVOR=""
PROBED_AT=0
PATH_MTIME_SIG=""

# Safe key=value parser (zero eval/source, immune to code injection & dash syntax aborts)
if [ "$NO_CACHE" -eq 0 ] && [ "$REFRESH" -eq 0 ] && [ -f "$CACHE_FILE" ] && [ -r "$CACHE_FILE" ]; then
  _cache_ok=1
  while IFS= read -r _line || [ -n "$_line" ]; do
    _line="${_line%$CR_CHAR}"
    case "$_line" in
      ''|'#'*) continue ;;
      *=*)
        _ck="${_line%%=*}"
        _cv="${_line#*=}"
        case "$_ck" in
          PROBED_AT) PROBED_AT="$_cv" ;;
          PATH_MTIME_SIG) PATH_MTIME_SIG="$_cv" ;;
          ALT_SHELLS) ALT_SHELLS="$_cv" ;;
          PKG_MANAGERS) PKG_MANAGERS="$_cv" ;;
          T_RG) T_RG="$_cv" ;;
          T_FD) T_FD="$_cv" ;;
          T_UGREP) T_UGREP="$_cv" ;;
          T_AG) T_AG="$_cv" ;;
          T_ES) T_ES="$_cv" ;;
          T_GIT) T_GIT="$_cv" ;;
          T_JQ) T_JQ="$_cv" ;;
          T_YQ_BIN) T_YQ_BIN="$_cv" ;;
          T_YQ_FLAVOR) T_YQ_FLAVOR="$_cv" ;;
          T_AST_GREP) T_AST_GREP="$_cv" ;;
          T_CTAGS) T_CTAGS="$_cv" ;;
          T_SQLITE3) T_SQLITE3="$_cv" ;;
          T_PYTHON) T_PYTHON="$_cv" ;;
          T_PY_YAML) T_PY_YAML="$_cv" ;;
          T_NODE) T_NODE="$_cv" ;;
          T_EZA) T_EZA="$_cv" ;;
          T_TREE) T_TREE="$_cv" ;;
          T_BAT) T_BAT="$_cv" ;;
          T_GREP_FLAVOR) T_GREP_FLAVOR="$_cv" ;;
          *) _cache_ok=0; break ;;
        esac
        ;;
      *) _cache_ok=0; break ;;
    esac
  done < "$CACHE_FILE"
  case "$PROBED_AT" in
    ''|*[!0-9]*) _cache_ok=0; PROBED_AT=0 ;;
  esac
  if [ "$_cache_ok" -eq 1 ] && [ "$PROBED_AT" -gt 0 ] && [ "$NOW_UNIX" -gt 0 ] && [ -n "$PATH_MTIME_SIG" ] && [ "$PATH_MTIME_SIG" = "$CURR_MTIME_SIG" ] 2>/dev/null; then
    _age=$((NOW_UNIX - PROBED_AT))
    if [ "$_age" -ge 0 ] && [ "$_age" -le "$CACHE_TTL_SEC" ]; then
      CACHED="true"
      CACHE_AGE_SEC="$_age"
    fi
  fi
fi

if [ "$CACHED" = "false" ]; then
  ALT_SHELLS=""
  for _sh in bash zsh pwsh fish; do
    if [ "$_sh" != "$ACTIVE_SHELL" ] && has_cmd "$_sh"; then
      ALT_SHELLS="${ALT_SHELLS:+${ALT_SHELLS},}${_sh}"
    fi
  done

  PKG_MANAGERS=""
  for _pm in brew apt-get dnf pacman apk winget scoop choco cargo; do
    if has_cmd "$_pm"; then
      PKG_MANAGERS="${PKG_MANAGERS:+${PKG_MANAGERS},}${_pm}"
    fi
  done

  T_RG=""; has_cmd rg && T_RG="rg"

  T_FD=""
  if has_cmd fd; then
    T_FD="fd"
  elif has_cmd fdfind; then
    T_FD="fdfind"
  fi

  T_UGREP=""
  if has_cmd ugrep; then
    T_UGREP="ugrep"
  elif has_cmd ug; then
    T_UGREP="ug"
  fi

  T_AG=""; has_cmd ag && T_AG="ag"
  T_GIT=""; has_cmd git && T_GIT="git"
  T_JQ=""; has_cmd jq && T_JQ="jq"
  T_CTAGS=""; has_cmd ctags && T_CTAGS="ctags"
  T_SQLITE3=""; has_cmd sqlite3 && T_SQLITE3="sqlite3"
  T_NODE=""; has_cmd node && T_NODE="node"

  T_EZA=""
  if has_cmd eza; then
    T_EZA="eza"
  elif has_cmd exa; then
    T_EZA="exa"
  fi

  T_TREE=""
  if _tree_path="$(command -v tree 2>/dev/null)"; then
    case "$_tree_path" in
      *[Ss]ystem32*|*tree.com|*tree.COM) T_TREE="" ;;
      *) T_TREE="tree" ;;
    esac
  fi

  T_BAT=""
  if has_cmd bat; then
    T_BAT="bat"
  elif has_cmd batcat; then
    T_BAT="batcat"
  fi

  # Disambiguate ast-grep vs Linux shadow-utils sg (bounded timeout, zero grep fork)
  T_AST_GREP=""
  if has_cmd ast-grep; then
    T_AST_GREP="ast-grep"
  elif has_cmd sg; then
    _sg_ver="$(run_bounded 2 sg --version 2>&1 || true)"
    case "$_sg_ver" in
      *[Aa][Ss][Tt]-[Gg][Rr][Ee][Pp]*) T_AST_GREP="sg" ;;
    esac
  fi

  # Disambiguate yq flavor (Mike Farah Go v4 vs Kislyuk Python, bounded timeout)
  T_YQ_BIN=""
  T_YQ_FLAVOR=""
  if has_cmd yq; then
    T_YQ_BIN="yq"
    _yq_ver="$(run_bounded 2 yq --version 2>&1 || true)"
    case "$_yq_ver" in
      *[Mm]ikefarah*|*version\ v4.*|*version\ 4.*) T_YQ_FLAVOR="mikefarah" ;;
      *[Kk]islyuk*|yq\ [0-9].[0-9]*|yq\ [0-9][0-9].[0-9]*) T_YQ_FLAVOR="kislyuk" ;;
      *) T_YQ_FLAVOR="unknown" ;;
    esac
  fi

  # Disambiguate real python (skip Windows Store stub on MSYS/Git Bash, bounded timeout)
  T_PYTHON=""
  T_PY_YAML=""
  for _py in python3 python; do
    if _py_path="$(command -v "$_py" 2>/dev/null)"; then
      case "$_py_path" in
        *WindowsApps*) continue ;;
      esac
      _py_ver="$(run_bounded 2 "$_py" --version 2>&1 || true)"
      case "$_py_ver" in
        *Python\ [0-9]*)
          T_PYTHON="$_py"
          break
          ;;
      esac
    fi
  done

  # Verify PyYAML only if yq is absent and python exists (cached in Layer 1)
  if [ -z "$T_YQ_BIN" ] && [ -n "$T_PYTHON" ]; then
    _py_yaml_out="$(run_bounded 2 "$T_PYTHON" -c "import yaml; print('PY_YAML_OK')" 2>/dev/null || true)"
    case "$_py_yaml_out" in
      *PY_YAML_OK*) T_PY_YAML="1" ;;
    esac
  fi

  # Everything CLI liveness check when running under windows-msys (bounded timeout)
  T_ES=""
  if [ "$OS_FAMILY" = "windows-msys" ] && has_cmd es; then
    if run_bounded 2 es -n 1 >/dev/null 2>&1; then
      T_ES="ready"
    else
      T_ES="service_stopped"
    fi
  fi

  # Detect GNU vs BSD grep flavor (avoid spawning grep --version on Linux/MSYS when known GNU)
  T_GREP_FLAVOR="posix"
  if has_cmd ggrep; then
    T_GREP_FLAVOR="gnu-ggrep"
  elif [ "$OS_FAMILY" = "windows-msys" ]; then
    T_GREP_FLAVOR="gnu"
  elif has_cmd grep; then
    _gv="$(run_bounded 2 grep --version 2>&1 || true)"
    case "$_gv" in
      *[Gg][Nn][Uu]*) T_GREP_FLAVOR="gnu" ;;
      *) T_GREP_FLAVOR="bsd" ;;
    esac
  fi

  PROBED_AT="$NOW_UNIX"

  if [ "$NO_CACHE" -eq 0 ]; then
    if [ -d "$CACHE_DIR" ] || mkdir -p "$CACHE_DIR" 2>/dev/null; then
      chmod 700 "$CACHE_DIR" 2>/dev/null || true
      _tmp_file="${CACHE_FILE}.tmp.$$"
      {
        emit_kv_line PROBED_AT "$PROBED_AT"
        emit_kv_line PATH_MTIME_SIG "$CURR_MTIME_SIG"
        emit_kv_line ALT_SHELLS "$ALT_SHELLS"
        emit_kv_line PKG_MANAGERS "$PKG_MANAGERS"
        emit_kv_line T_RG "$T_RG"
        emit_kv_line T_FD "$T_FD"
        emit_kv_line T_UGREP "$T_UGREP"
        emit_kv_line T_AG "$T_AG"
        emit_kv_line T_ES "$T_ES"
        emit_kv_line T_GIT "$T_GIT"
        emit_kv_line T_JQ "$T_JQ"
        emit_kv_line T_YQ_BIN "$T_YQ_BIN"
        emit_kv_line T_YQ_FLAVOR "$T_YQ_FLAVOR"
        emit_kv_line T_AST_GREP "$T_AST_GREP"
        emit_kv_line T_CTAGS "$T_CTAGS"
        emit_kv_line T_SQLITE3 "$T_SQLITE3"
        emit_kv_line T_PYTHON "$T_PYTHON"
        emit_kv_line T_PY_YAML "$T_PY_YAML"
        emit_kv_line T_NODE "$T_NODE"
        emit_kv_line T_EZA "$T_EZA"
        emit_kv_line T_TREE "$T_TREE"
        emit_kv_line T_BAT "$T_BAT"
        emit_kv_line T_GREP_FLAVOR "$T_GREP_FLAVOR"
      } > "$_tmp_file" 2>/dev/null && mv "$_tmp_file" "$CACHE_FILE" 2>/dev/null || rm -f "$_tmp_file" 2>/dev/null
    fi
  fi
fi

# Layer 2: Live workspace probe (zero external forks: pure POSIX .git upward walk)
CWD_PATH="${PWD:-$(pwd)}"
WSL_PATH="false"
if [ "$IS_WSL" = "true" ]; then
  case "$CWD_PATH" in
    /mnt/[a-zA-Z]/*|/mnt/[a-zA-Z]) WSL_PATH="true" ;;
  esac
fi

IS_GIT="false"
GIT_ROOT=""
_walk="$CWD_PATH"
while [ -n "$_walk" ]; do
  if [ -e "$_walk/.git" ]; then
    IS_GIT="true"
    GIT_ROOT="$_walk"
    break
  fi
  case "$_walk" in
    */*) _parent="${_walk%/*}" ;;
    *) break ;;
  esac
  [ "$_parent" = "$_walk" ] && break
  if [ -z "$_parent" ]; then
    if [ -e "/.git" ]; then
      IS_GIT="true"
      GIT_ROOT="/"
    fi
    break
  fi
  _walk="$_parent"
done

CHECK_ROOT="$CWD_PATH"
if [ -n "$GIT_ROOT" ]; then
  CHECK_ROOT="$GIT_ROOT"
fi

HAS_GITIGNORE="false"
if [ -f "$CWD_PATH/.gitignore" ] || [ -f "$CHECK_ROOT/.gitignore" ]; then
  HAS_GITIGNORE="true"
fi

RUNTIMES=""
for _rt in .venv venv node_modules/.bin; do
  if [ -e "$CWD_PATH/$_rt" ] || [ -e "$CHECK_ROOT/$_rt" ]; then
    RUNTIMES="${RUNTIMES:+${RUNTIMES},}${_rt}"
  fi
done

MANIFESTS=""
for _mf in pyproject.toml uv.lock package.json pnpm-lock.yaml yarn.lock Cargo.toml go.mod Makefile justfile; do
  if [ -f "$CWD_PATH/$_mf" ] || [ -f "$CHECK_ROOT/$_mf" ]; then
    MANIFESTS="${MANIFESTS:+${MANIFESTS},}${_mf}"
  fi
done

# Deterministic CLI-first routing
if [ -n "$T_FD" ]; then
  R_FILE_FIND="$T_FD"
elif [ -n "$T_RG" ]; then
  R_FILE_FIND="rg --files"
elif [ "$IS_GIT" = "true" ] && [ -n "$T_GIT" ]; then
  R_FILE_FIND="git ls-files"
else
  R_FILE_FIND="find"
fi

R_GLOBAL_FIND=""
if [ "$T_ES" = "ready" ]; then
  R_GLOBAL_FIND="es"
fi

if [ -n "$T_RG" ]; then
  R_TEXT_SEARCH="$T_RG"
elif [ -n "$T_UGREP" ]; then
  R_TEXT_SEARCH="$T_UGREP"
elif [ -n "$T_AG" ]; then
  R_TEXT_SEARCH="$T_AG"
elif [ "$IS_GIT" = "true" ] && [ -n "$T_GIT" ]; then
  R_TEXT_SEARCH="git grep"
elif [ "$T_GREP_FLAVOR" = "gnu-ggrep" ]; then
  R_TEXT_SEARCH="ggrep"
else
  R_TEXT_SEARCH="grep"
fi

R_GIT_OPS=""
if [ "$IS_GIT" = "true" ] && [ -n "$T_GIT" ]; then
  R_GIT_OPS="git"
fi

if [ -n "$T_JQ" ]; then
  R_JSON="jq"
elif [ -n "$T_PYTHON" ]; then
  R_JSON="$T_PYTHON"
elif [ -n "$T_NODE" ]; then
  R_JSON="node"
else
  R_JSON=""
fi

if [ -n "$T_YQ_BIN" ]; then
  R_YAML="${T_YQ_BIN}:${T_YQ_FLAVOR}"
elif [ -n "$T_PYTHON" ] && [ "$T_PY_YAML" = "1" ]; then
  R_YAML="$T_PYTHON"
else
  R_YAML=""
fi

if [ -n "$T_AST_GREP" ]; then
  R_AST="$T_AST_GREP"
elif [ -n "$T_CTAGS" ]; then
  R_AST="ctags"
elif [ -n "$T_RG" ]; then
  R_AST="rg-heuristic"
else
  R_AST="fallback"
fi

if [ -n "$T_EZA" ]; then
  R_TREE="${T_EZA} --tree"
elif [ -n "$T_FD" ]; then
  R_TREE="${T_FD} -d 3"
elif [ -n "$T_TREE" ]; then
  R_TREE="tree"
else
  R_TREE="find"
fi

# Primary package manager for install hints
PRIMARY_PM=""
if [ -n "$PKG_MANAGERS" ]; then
  PRIMARY_PM="${PKG_MANAGERS%%,*}"
fi

set_install_hint() {
  case "${1}:${2}" in
    rg:brew)        IH_VAL='brew install ripgrep' ;;
    rg:apt-get)     IH_VAL='sudo apt-get install -y ripgrep' ;;
    rg:dnf)         IH_VAL='sudo dnf install -y ripgrep' ;;
    rg:pacman)      IH_VAL='sudo pacman -S ripgrep' ;;
    rg:apk)         IH_VAL='apk add ripgrep' ;;
    rg:winget)      IH_VAL='winget install BurntSushi.ripgrep.MSVC' ;;
    rg:scoop)       IH_VAL='scoop install ripgrep' ;;
    rg:choco)       IH_VAL='choco install ripgrep' ;;
    rg:cargo)       IH_VAL='cargo install ripgrep' ;;

    fd:brew)        IH_VAL='brew install fd' ;;
    fd:apt-get)     IH_VAL='sudo apt-get install -y fd-find' ;;
    fd:dnf)         IH_VAL='sudo dnf install -y fd-find' ;;
    fd:pacman)      IH_VAL='sudo pacman -S fd' ;;
    fd:apk)         IH_VAL='apk add fd' ;;
    fd:winget)      IH_VAL='winget install sharkdp.fd' ;;
    fd:scoop)       IH_VAL='scoop install fd' ;;
    fd:choco)       IH_VAL='choco install fd' ;;
    fd:cargo)       IH_VAL='cargo install fd-find' ;;

    jq:brew)        IH_VAL='brew install jq' ;;
    jq:apt-get)     IH_VAL='sudo apt-get install -y jq' ;;
    jq:dnf)         IH_VAL='sudo dnf install -y jq' ;;
    jq:pacman)      IH_VAL='sudo pacman -S jq' ;;
    jq:apk)         IH_VAL='apk add jq' ;;
    jq:winget)      IH_VAL='winget install jqlang.jq' ;;
    jq:scoop)       IH_VAL='scoop install jq' ;;
    jq:choco)       IH_VAL='choco install jq' ;;

    ast-grep:brew)    IH_VAL='brew install ast-grep' ;;
    ast-grep:pacman)  IH_VAL='sudo pacman -S ast-grep' ;;
    ast-grep:winget)  IH_VAL='winget install ast-grep.ast-grep' ;;
    ast-grep:scoop)   IH_VAL='scoop install ast-grep' ;;
    ast-grep:cargo)   IH_VAL='cargo install ast-grep --locked' ;;
    ast-grep:*)       IH_VAL='cargo install ast-grep --locked' ;;

    es:winget)      IH_VAL='winget install voidtools.Everything.CLI' ;;
    es:scoop)       IH_VAL='scoop install everything-cli' ;;
    es:choco)       IH_VAL='choco install es' ;;
    *)              IH_VAL='' ;;
  esac
}

emit_missing_item() {
  if [ "$_m_first" -eq 0 ]; then
    printf ','
  fi
  set_install_hint "$1" "$PRIMARY_PM"
  printf '{"tool":"%s","benefit":"%s","install":' "$1" "$2"
  emit_json_str_or_null "$IH_VAL"
  printf '}'
  _m_first=0
}

emit_json() {
  printf '{"meta":{"schema":1,"cached":%s,"cache_age_sec":%s},' "$CACHED" "$CACHE_AGE_SEC"
  printf '"os":{"family":'; emit_json_str_or_null "$OS_FAMILY"
  printf ',"arch":'; emit_json_str_or_null "$OS_ARCH"
  printf ',"is_wsl":%s,"wsl_path":%s},' "$IS_WSL" "$WSL_PATH"
  printf '"shell":{"active":'; emit_json_str_or_null "$ACTIVE_SHELL"
  printf ',"chain_op":"%s","utf8_fix_needed":%s,"alt_shells":' "$CHAIN_OP" "$UTF8_FIX_NEEDED"
  emit_csv_json_array "$ALT_SHELLS"
  printf '},"pkg_managers":'; emit_csv_json_array "$PKG_MANAGERS"
  printf ',"workspace":{"cwd":'; emit_json_str_or_null "$CWD_PATH"
  printf ',"is_git":%s,"git_root":' "$IS_GIT"; emit_json_str_or_null "$GIT_ROOT"
  printf ',"has_gitignore":%s,"runtimes":' "$HAS_GITIGNORE"; emit_csv_json_array "$RUNTIMES"
  printf ',"manifests":'; emit_csv_json_array "$MANIFESTS"
  printf '},"tools":{"rg":'; emit_json_str_or_null "$T_RG"
  printf ',"fd":'; emit_json_str_or_null "$T_FD"
  printf ',"ugrep":'; emit_json_str_or_null "$T_UGREP"
  printf ',"ag":'; emit_json_str_or_null "$T_AG"
  printf ',"es":'; emit_json_str_or_null "$T_ES"
  printf ',"git":'; emit_json_str_or_null "$T_GIT"
  printf ',"jq":'; emit_json_str_or_null "$T_JQ"
  if [ -n "$T_YQ_BIN" ]; then
    printf ',"yq":{"bin":'; emit_json_str_or_null "$T_YQ_BIN"
    printf ',"flavor":'; emit_json_str_or_null "$T_YQ_FLAVOR"; printf '}'
  else
    printf ',"yq":null'
  fi
  printf ',"ast_grep":'; emit_json_str_or_null "$T_AST_GREP"
  printf ',"ctags":'; emit_json_str_or_null "$T_CTAGS"
  printf ',"sqlite3":'; emit_json_str_or_null "$T_SQLITE3"
  printf ',"python":'; emit_json_str_or_null "$T_PYTHON"
  printf ',"node":'; emit_json_str_or_null "$T_NODE"
  printf ',"eza":'; emit_json_str_or_null "$T_EZA"
  printf ',"tree":'; emit_json_str_or_null "$T_TREE"
  printf ',"bat":'; emit_json_str_or_null "$T_BAT"
  printf ',"grep_flavor":'; emit_json_str_or_null "$T_GREP_FLAVOR"
  printf '},"routing":{"file_find":'; emit_json_str_or_null "$R_FILE_FIND"
  printf ',"global_find":'; emit_json_str_or_null "$R_GLOBAL_FIND"
  printf ',"text_search":'; emit_json_str_or_null "$R_TEXT_SEARCH"
  printf ',"git_ops":'; emit_json_str_or_null "$R_GIT_OPS"
  printf ',"json":'; emit_json_str_or_null "$R_JSON"
  printf ',"yaml":'; emit_json_str_or_null "$R_YAML"
  printf ',"ast":'; emit_json_str_or_null "$R_AST"
  printf ',"tree":'; emit_json_str_or_null "$R_TREE"
  printf '},"missing_recommended":['
  _m_first=1
  [ -z "$T_RG" ]       && emit_missing_item "rg" "Ultra-fast gitignore-aware regex search"
  [ -z "$T_FD" ]       && emit_missing_item "fd" "Fast gitignore-aware file & directory discovery"
  [ -z "$T_JQ" ]       && emit_missing_item "jq" "Concise JSON querying & filtering"
  [ -z "$T_AST_GREP" ] && emit_missing_item "ast-grep" "Structural AST code search & refactoring"
  if [ "$OS_FAMILY" = "windows-msys" ] && [ -z "$T_ES" ]; then
    emit_missing_item "es" "Instant whole-machine file search via Everything CLI"
  fi
  printf ']}\n'
}

if [ "$PRETTY" -eq 1 ]; then
  if [ -n "$T_JQ" ]; then
    emit_json | jq .
  elif [ -n "$T_PYTHON" ]; then
    emit_json | "$T_PYTHON" -m json.tool
  else
    emit_json
  fi
else
  emit_json
fi

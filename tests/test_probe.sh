#!/bin/sh
# Automated POSIX sh test suite for skills/local-toolkit/scripts/probe.sh
# Runs on Linux, macOS, WSL, and Windows Git Bash / sh.exe.

set -u

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(dirname -- "$SCRIPT_DIR")"
PROBE="$REPO_ROOT/skills/local-toolkit/scripts/probe.sh"

PASSED=0
FAILED=0

assert_eq() {
  _got="$1"
  _exp="$2"
  _msg="$3"
  if [ "$_got" = "$_exp" ]; then
    printf '[PASS] %s\n' "$_msg"
    PASSED=$((PASSED + 1))
  else
    printf '[FAIL] %s (got=%s, expected=%s)\n' "$_msg" "$_got" "$_exp"
    FAILED=$((FAILED + 1))
  fi
}

assert_contains() {
  _hay="$1"
  _needle="$2"
  _msg="$3"
  case "$_hay" in
    *"$_needle"*)
      printf '[PASS] %s\n' "$_msg"
      PASSED=$((PASSED + 1))
      ;;
    *)
      printf '[FAIL] %s (missing substring: %s)\n' "$_msg" "$_needle"
      FAILED=$((FAILED + 1))
      ;;
  esac
}

# Find a real python for strict JSON validation if available
PY_BIN=""
for _cand in python3 python; do
  if command -v "$_cand" >/dev/null 2>&1; then
    _p="$(command -v "$_cand" 2>/dev/null || true)"
    case "$_p" in *WindowsApps*) continue ;; esac
    if "$_cand" --version >/dev/null 2>&1; then
      PY_BIN="$_cand"
      break
    fi
  fi
done

json_get() {
  _json="$1"
  _expr="$2"
  if [ -n "$PY_BIN" ]; then
    printf '%s' "$_json" | "$PY_BIN" -c "import json,sys; d=json.load(sys.stdin); v=$_expr; print('null' if v is None else ('true' if v is True else ('false' if v is False else v)))"
  else
    printf 'NO_PY'
  fi
}

TMP_BASE="${TMPDIR:-/tmp}/lt_sh_test_$$"
mkdir -p "$TMP_BASE"
cleanup() {
  rm -rf "$TMP_BASE"
}
trap cleanup EXIT

# 1. Live probe JSON validity
LIVE_OUT="$(sh "$PROBE" --no-cache)"
LIVE_RC=$?
assert_eq "$LIVE_RC" "0" "Live probe.sh exits 0"
if [ -n "$PY_BIN" ]; then
  assert_eq "$(json_get "$LIVE_OUT" 'd["meta"]["schema"]')" "1" "Live probe emits valid JSON with schema=1"
  assert_eq "$(json_get "$LIVE_OUT" 'd["meta"]["cached"]')" "false" "Live --no-cache returns cached=false"
else
  assert_contains "$LIVE_OUT" '"schema":1' "Live probe contains schema=1"
fi

# 2. Cache lifecycle: miss -> hit -> --refresh -> PATH invalidation
CACHE_DIR="$TMP_BASE/cache"
R1="$(sh "$PROBE" --cache-dir "$CACHE_DIR")"
assert_contains "$R1" '"cached":false' "Cache first run is a miss"

R2="$(sh "$PROBE" --cache-dir "$CACHE_DIR")"
assert_contains "$R2" '"cached":true' "Cache second run is a hit"

R3="$(sh "$PROBE" --cache-dir "$CACHE_DIR" --refresh)"
assert_contains "$R3" '"cached":false' "--refresh bypasses cache"

# Rotating ephemeral per-command agent shims must STILL hit the cache
R_SHIM1="$(PATH="/home/demo/.gemini/antigravity/plugin_cli_shims/agy-plugin-cli-111111:$PATH" sh "$PROBE" --cache-dir "$CACHE_DIR")"
R_SHIM2="$(PATH="/home/demo/.gemini/antigravity/plugin_cli_shims/agy-plugin-cli-999999:$PATH" sh "$PROBE" --cache-dir "$CACHE_DIR")"
assert_contains "$R_SHIM1" '"cached":true' "Ephemeral agy-plugin-cli-* shim #1 still hits cache"
assert_contains "$R_SHIM2" '"cached":true' "Ephemeral agy-plugin-cli-* shim #2 still hits cache"

# Real /tmp toolchain dirs MUST still invalidate cache
EXTRA_DIR="$TMP_BASE/extra_bin"
mkdir -p "$EXTRA_DIR"
R4="$(PATH="$EXTRA_DIR:$PATH" sh "$PROBE" --cache-dir "$CACHE_DIR")"
assert_contains "$R4" '"cached":false' "PATH mutation (including /tmp dir) still invalidates cache key"

# Installing/removing a binary INSIDE an existing PATH dir auto-invalidates cache in-place
MTIME_CACHE="$TMP_BASE/mtime_cache"
WATCH_BIN="$TMP_BASE/watch_bin"
mkdir -p "$WATCH_BIN"
MT_PATH="$WATCH_BIN:/usr/bin:/bin"
MT1="$(PATH="$MT_PATH" sh "$PROBE" --cache-dir "$MTIME_CACHE")"
MT2="$(PATH="$MT_PATH" sh "$PROBE" --cache-dir "$MTIME_CACHE")"
assert_contains "$MT1" '"cached":false' "mtime test: initial run is miss"
assert_contains "$MT2" '"cached":true' "mtime test: second run hits cache when dir unchanged"
assert_contains "$MT2" '"jq":null' "mtime test: jq initially absent"

cat > "$WATCH_BIN/jq" <<'EOF'
#!/bin/sh
echo "jq-1.7"
EOF
chmod +x "$WATCH_BIN/jq"
MT3="$(PATH="$MT_PATH" sh "$PROBE" --cache-dir "$MTIME_CACHE")"
MT4="$(PATH="$MT_PATH" sh "$PROBE" --cache-dir "$MTIME_CACHE")"
assert_contains "$MT3" '"cached":false' "Installing jq into existing PATH dir auto-invalidates cache"
assert_contains "$MT3" '"jq":"jq"' "Auto-invalidated probe immediately detects new jq"
assert_contains "$MT4" '"cached":true' "Next run hits updated single cache file"
_mt_count=0
for _mf in "$MTIME_CACHE"/machine_*.kv; do
  [ -f "$_mf" ] && _mt_count=$((_mt_count + 1))
done
assert_eq "$_mt_count" "1" "In-place mtime refresh leaves exactly 1 cache file"

rm -f "$WATCH_BIN/jq"
MT5="$(PATH="$MT_PATH" sh "$PROBE" --cache-dir "$MTIME_CACHE")"
assert_contains "$MT5" '"cached":false' "Removing jq from existing PATH dir auto-invalidates cache"
assert_contains "$MT5" '"jq":null' "Auto-invalidated probe immediately drops removed jq"

# 3. Unwritable cache path degrades gracefully
BLOCKER="$TMP_BASE/not_a_dir"
printf 'x' > "$BLOCKER"
R_RO="$(sh "$PROBE" --cache-dir "$BLOCKER")"
assert_eq "$?" "0" "Unwritable cache dir still exits 0"
assert_contains "$R_RO" '"cached":false' "Unwritable cache dir degrades to cached=false"

# 3b. Corrupt / injection-attempt cache self-heal, expired TTL refresh (isolated dir), and git worktree (.git file)
HEAL_DIR="$TMP_BASE/cache_heal"
sh "$PROBE" --cache-dir "$HEAL_DIR" >/dev/null
PWN_MARKER="$TMP_BASE/pwned_marker"
for _cf in "$HEAL_DIR"/machine_*.kv; do
  if [ -f "$_cf" ]; then
    printf "PROBED_AT='unclosed_quote\nT_RG=\$(touch %s)\n" "$PWN_MARKER" > "$_cf"
    R_HEAL="$(sh "$PROBE" --cache-dir "$HEAL_DIR")"
    assert_contains "$R_HEAL" '"cached":false' "Syntax-corrupt & injection cache .kv self-heals cleanly"
    if [ ! -e "$PWN_MARKER" ]; then
      assert_eq "safe" "safe" "Cache parser never executes shell substitutions from cache file"
    else
      assert_eq "executed" "safe" "Cache parser never executes shell substitutions from cache file"
    fi
    printf "PROBED_AT=1000\n" > "$_cf"
    R_EXP="$(sh "$PROBE" --cache-dir "$HEAL_DIR")"
    assert_contains "$R_EXP" '"cached":false' "Expired TTL cache refreshes automatically"
    break
  fi
done

WT_DIR="$TMP_BASE/wt_repo/sub/deep"
mkdir -p "$WT_DIR"
printf 'gitdir: ../origin/.git\n' > "$TMP_BASE/wt_repo/.git"
R_WT="$(cd "$WT_DIR" && sh "$PROBE" --no-cache)"
assert_contains "$R_WT" '"is_git":true' "Detects git worktree (.git file) from deep subdir"

# 3c. Extreme path chars ([id], single-quote, $, &, space) in CWD & PATH (tests noglob & quoting)
WEIRD_DIR="$TMP_BASE/it's \$100 & [id] dir"
mkdir -p "$WEIRD_DIR"
WEIRD_CACHE="$TMP_BASE/weird_cache"
R_W1="$(cd "$WEIRD_DIR" && PATH="$WEIRD_DIR:$PATH" sh "$PROBE" --cache-dir "$WEIRD_CACHE")"
R_W2="$(cd "$WEIRD_DIR" && PATH="$WEIRD_DIR:$PATH" sh "$PROBE" --cache-dir "$WEIRD_CACHE")"
assert_contains "$R_W1" '"schema":1' "Handles single-quote, $, &, [id] in CWD & PATH"
assert_contains "$R_W2" '"cached":true' "Caches cleanly with [id] & single-quote in PATH"

# 4. Mock disambiguation: fake sg vs ast-grep sg; fdfind alias; yq dual flavor
MOCK1="$TMP_BASE/mock1"
mkdir -p "$MOCK1"
cat > "$MOCK1/sg" <<'EOF'
#!/bin/sh
echo "Usage: sg group [[-c] command]" >&2
exit 1
EOF
cat > "$MOCK1/yq" <<'EOF'
#!/bin/sh
echo "yq (https://github.com/mikefarah/yq/) version v4.44.1"
EOF
cat > "$MOCK1/fdfind" <<'EOF'
#!/bin/sh
echo "fdfind 10.0.0"
EOF
chmod +x "$MOCK1/sg" "$MOCK1/yq" "$MOCK1/fdfind"

# Minimal POSIX PATH containing standard utils (sh/uname/sed/tr/grep/date/dirname/basename/mkdir/rm/mv/awk/cut)
# plus our mock dir (excluding host rg/fd/ast-grep/yq)
SYS_POSIX_PATH="/usr/bin:/bin"
M1_OUT="$(PATH="$MOCK1:$SYS_POSIX_PATH" sh "$PROBE" --no-cache)"
if [ -n "$PY_BIN" ]; then
  assert_eq "$(json_get "$M1_OUT" 'd["tools"]["ast_grep"]')" "null" "Fake shadow-utils sg is rejected"
  assert_eq "$(json_get "$M1_OUT" 'd["tools"]["fd"]')" "fdfind" "Debian fdfind alias detected as tools.fd=fdfind"
  assert_eq "$(json_get "$M1_OUT" 'd["routing"]["file_find"]')" "fdfind" "file_find routes to fdfind"
  assert_eq "$(json_get "$M1_OUT" 'd["tools"]["yq"]["flavor"]')" "mikefarah" "Mike Farah yq detected"
  assert_eq "$(json_get "$M1_OUT" 'd["routing"]["yaml"]')" "yq:mikefarah" "YAML routing uses yq:mikefarah"
else
  assert_contains "$M1_OUT" '"ast_grep":null' "Fake shadow-utils sg is rejected"
  assert_contains "$M1_OUT" '"fd":"fdfind"' "Debian fdfind alias detected"
  assert_contains "$M1_OUT" '"flavor":"mikefarah"' "Mike Farah yq detected"
fi

MOCK2="$TMP_BASE/mock2"
mkdir -p "$MOCK2"
cat > "$MOCK2/sg" <<'EOF'
#!/bin/sh
echo "ast-grep 0.30.0"
EOF
cat > "$MOCK2/yq" <<'EOF'
#!/bin/sh
echo "yq 3.2.3"
EOF
chmod +x "$MOCK2/sg" "$MOCK2/yq"

M2_OUT="$(PATH="$MOCK2:$SYS_POSIX_PATH" sh "$PROBE" --no-cache)"
if [ -n "$PY_BIN" ]; then
  assert_eq "$(json_get "$M2_OUT" 'd["tools"]["ast_grep"]')" "sg" "Verified ast-grep sg is accepted"
  assert_eq "$(json_get "$M2_OUT" 'd["routing"]["ast"]')" "sg" "AST routing picks verified sg"
  assert_eq "$(json_get "$M2_OUT" 'd["tools"]["yq"]["flavor"]')" "kislyuk" "Kislyuk yq detected"
  assert_eq "$(json_get "$M2_OUT" 'd["routing"]["yaml"]')" "yq:kislyuk" "YAML routing uses yq:kislyuk"
else
  assert_contains "$M2_OUT" '"ast_grep":"sg"' "Verified ast-grep sg is accepted"
  assert_contains "$M2_OUT" '"flavor":"kislyuk"' "Kislyuk yq detected"
fi

# 5. PyYAML verification: routing.yaml is null when yq absent and python lacks PyYAML; python when present
MOCK_PY_NOYAML="$TMP_BASE/mock_py_noyaml"
MOCK_PY_YAML="$TMP_BASE/mock_py_yaml"
mkdir -p "$MOCK_PY_NOYAML" "$MOCK_PY_YAML"
cat > "$MOCK_PY_NOYAML/python3" <<'EOF'
#!/bin/sh
if [ "$1" = "--version" ]; then echo "Python 3.12.5"; exit 0; fi
exit 1
EOF
cat > "$MOCK_PY_YAML/python3" <<'EOF'
#!/bin/sh
if [ "$1" = "--version" ]; then echo "Python 3.12.5"; exit 0; fi
echo "PY_YAML_OK"
EOF
chmod +x "$MOCK_PY_NOYAML/python3" "$MOCK_PY_YAML/python3"

MPY1_OUT="$(PATH="$MOCK_PY_NOYAML:$SYS_POSIX_PATH" sh "$PROBE" --no-cache)"
MPY2_OUT="$(PATH="$MOCK_PY_YAML:$SYS_POSIX_PATH" sh "$PROBE" --no-cache)"
if [ -n "$PY_BIN" ]; then
  assert_eq "$(json_get "$MPY1_OUT" 'd["routing"]["yaml"]')" "null" "routing.yaml is null when yq absent and python lacks PyYAML"
  assert_eq "$(json_get "$MPY2_OUT" 'd["routing"]["yaml"]')" "python3" "routing.yaml routes to python3 when PyYAML is verified"
else
  assert_contains "$MPY1_OUT" '"yaml":null' "routing.yaml is null when yq absent and python lacks PyYAML"
  assert_contains "$MPY2_OUT" '"yaml":"python3"' "routing.yaml routes to python3 when PyYAML is verified"
fi

# 6. Bounded timeout kills hung sg binary when GNU timeout is present
if command -v timeout >/dev/null 2>&1; then
  MOCK_HUNG="$TMP_BASE/mock_hung"
  mkdir -p "$MOCK_HUNG"
  cat > "$MOCK_HUNG/sg" <<'EOF'
#!/bin/sh
sleep 10
echo "ast-grep 0.30.0"
EOF
  chmod +x "$MOCK_HUNG/sg"
  _t0="$(date +%s)"
  MHUNG_OUT="$(PATH="$MOCK_HUNG:$SYS_POSIX_PATH" sh "$PROBE" --no-cache)"
  _t1="$(date +%s)"
  _dt=$((_t1 - _t0))
  assert_contains "$MHUNG_OUT" '"ast_grep":null' "Hung sg binary rejected after bounded timeout"
  if [ "$_dt" -lt 6 ]; then
    assert_eq "fast" "fast" "Hung sg killed within timeout (${_dt}s < 6s)"
  else
    assert_eq "${_dt}s" "<6s" "Hung sg killed within timeout"
  fi
fi

printf -- '--- Summary: %d passed, %d failed ---\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ]

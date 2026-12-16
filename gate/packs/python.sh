# Pack: python — virtualenv exists, lockfile is in sync (uv lock --check), and known unsafe/colliding dependencies are caught before G1-G12 run.
# Opt-outs (only when a project intentionally overrides):
#   SDLC_PYTHON_LOCK_CHECK=off      skip `uv lock --check`
#   SDLC_PYTHON_ALLOW_ORJSON=1      allow orjson despite unpatched RCE CVEs
#   SDLC_PYTHON_DEP_GUARD=off       skip CVE / NTFS collision / memray-win32 checks
_python_find_py() {
  local p pp
  for p in "${SDLC_PYTHON:-}" python3 python; do
    [ -n "$p" ] || continue
    pp="$(command -v "$p" 2>/dev/null || true)"
    [ -n "$pp" ] || continue
    case "$pp" in *WindowsApps*) continue ;; esac
    printf '%s' "$pp"; return 0
  done
  return 1
}

_python_dep_scan() { # <py_bin> <dir> <allow_orjson>
  "$1" - "$2" "$3" <<'PY'
import glob, os, re, sys

root = sys.argv[1]
allow_orjson = sys.argv[2] == "1"
findings = []

def strip_comment(line):
    out = []
    in_s = False
    in_d = False
    for ch in line:
        if ch == "'" and not in_d:
            in_s = not in_s
        elif ch == '"' and not in_s:
            in_d = not in_d
        elif ch == "#" and not in_s and not in_d:
            break
        out.append(ch)
    return "".join(out)

def ver_tuple(v):
    nums = [int(x) for x in re.findall(r"\d+", v)[:3]]
    while len(nums) < 3:
        nums.append(0)
    return tuple(nums)

# Collect declared spec lines from pyproject.toml dependency arrays and requirements*.txt
declared = set()
pinned = {}
memray_lines = []
pyproject_text = ""

pp = os.path.join(root, "pyproject.toml")
if os.path.isfile(pp):
    try:
        pyproject_text = open(pp, encoding="utf-8", errors="replace").read()
    except OSError:
        pyproject_text = ""
    # Find dependency-like quoted specs across dependencies / optional-dependencies / dependency-groups / poetry
    for raw in pyproject_text.splitlines():
        line = strip_comment(raw).strip()
        if not line or re.match(r"^(name|description|keywords|readme|license|authors|maintainers)\s*=", line):
            continue
        for q in (m.group(1) or m.group(2) for m in re.finditer(r'"([^"]+)"|\x27([^\x27]+)\x27', line)):
            m = re.match(r"^\s*([A-Za-z0-9][A-Za-z0-9._-]*)\s*(?:\[[^\]]*\])?\s*(.*)$", q)
            if not m:
                continue
            name = m.group(1).lower().replace("_", "-")
            rest = m.group(2)
            if name in ("orjson", "pyarrow", "memray", "pytest-memray", "evtx", "python-evtx"):
                if rest == "" or re.match(r"^(?:[=<>!~]=?|;|\s)", rest):
                    declared.add(name)
                    eq = re.search(r"==\s*([0-9][0-9.]*)", rest)
                    if eq:
                        pinned.setdefault(name, []).append(eq.group(1))
                    if name in ("memray", "pytest-memray"):
                        memray_lines.append(q)
        # Poetry table syntax: pkg = "==1.2.3" or pkg = { version = ... }
        pm = re.match(r"^([A-Za-z0-9][A-Za-z0-9._-]*)\s*=\s*(.+)$", line)
        if pm:
            name = pm.group(1).lower().replace("_", "-")
            val = pm.group(2)
            if name in ("orjson", "pyarrow", "memray", "pytest-memray", "evtx", "python-evtx"):
                declared.add(name)
                eq = re.search(r"['\"]==?\s*([0-9][0-9.]*)['\"]", val)
                if eq:
                    pinned.setdefault(name, []).append(eq.group(1))
                if name in ("memray", "pytest-memray"):
                    memray_lines.append(line)

for rf in sorted(glob.glob(os.path.join(root, "requirements*.txt"))):
    if not os.path.isfile(rf):
        continue
    try:
        rtxt = open(rf, encoding="utf-8", errors="replace").read()
    except OSError:
        continue
    for raw in rtxt.splitlines():
        line = strip_comment(raw).strip()
        if not line or line.startswith("-"):
            continue
        m = re.match(r"^([A-Za-z0-9][A-Za-z0-9._-]*)\s*(?:\[[^\]]*\])?\s*(.*)$", line)
        if not m:
            continue
        name = m.group(1).lower().replace("_", "-")
        rest = m.group(2)
        declared.add(name)
        eq = re.search(r"==\s*([0-9][0-9.]*)", rest)
        if eq:
            pinned.setdefault(name, []).append(eq.group(1))
        if name in ("memray", "pytest-memray"):
            memray_lines.append(line)

# Parse locked versions from uv.lock (app-local uv.lock, or repo-root uv.lock in a uv workspace monorepo)
locked = {}
ul = os.path.join(root, "uv.lock")
if not os.path.isfile(ul) and os.path.isfile("uv.lock"):
    ul = "uv.lock"
if os.path.isfile(ul):
    try:
        utxt = open(ul, encoding="utf-8", errors="replace").read()
    except OSError:
        utxt = ""
    cur = None
    for raw in utxt.splitlines():
        s = raw.strip()
        if s == "[[package]]":
            cur = None
            continue
        nm = re.match(r'^name\s*=\s*"([^"]+)"', s)
        if nm:
            cur = nm.group(1).lower().replace("_", "-")
            locked.setdefault(cur, None)
            continue
        vm = re.match(r'^version\s*=\s*"([^"]+)"', s)
        if vm and cur:
            locked[cur] = vm.group(1)

all_pkgs = declared | set(locked.keys())

if not allow_orjson and "orjson" in all_pkgs:
    findings.append(("bad", "orjson is banned (unpatched RCEs CVE-2026-120505/120506/111182) ⇒ replace with stdlib json, msgspec, or pydantic_core"))

for pkg, min_v, cve in (
    ("pyarrow", (14, 0, 1), "CVE-2023-47248"),
    ("memray", (1, 21, 0), "CVE-2026-149692"),
):
    vers = list(pinned.get(pkg, []))
    if locked.get(pkg):
        vers.append(locked[pkg])
    for v in vers:
        if ver_tuple(v) < min_v:
            min_s = ".".join(str(x) for x in min_v)
            findings.append(("bad", f"{pkg}=={v} < {min_s} ({cve}) ⇒ upgrade to {pkg}>={min_s}"))
            break

if "evtx" in all_pkgs and "python-evtx" in all_pkgs:
    findings.append(("bad", "both 'evtx' and 'python-evtx' declared/locked — module names 'evtx'/'Evtx' collide on case-insensitive Windows/macOS filesystems ⇒ remove python-evtx and keep Rust-backed 'evtx'"))

if memray_lines:
    unguarded = [
        l for l in memray_lines
        if not re.search(r"(sys_platform\s*!=\s*['\"]win32['\"]|sys_platform\s*==\s*['\"](linux|darwin)['\"]|platform_system\s*!=\s*['\"]Windows['\"]|os_name\s*!=\s*['\"]nt['\"]|markers\s*=.*win32)", l)
    ]
    if unguarded:
        findings.append(("warn", "pytest-memray/memray has no Windows wheel — add '; sys_platform != \"win32\"' in pyproject.toml (and register 'limit_memory' under [tool.pytest.ini_options] markers) so uv sync and pytest --strict-markers work on Windows VMs"))
    elif "pytest-memray" in declared and pyproject_text and "limit_memory" not in pyproject_text:
        findings.append(("warn", "pytest-memray is platform-guarded for Windows, but 'limit_memory' is not registered under [tool.pytest.ini_options] markers — pytest --strict-markers will fail on Windows VMs"))

for kind, msg in findings:
    print(f"{kind}|{msg}")
PY
}

pack_python_env() { # <app> <dir>
  local app="$1" dir="$2" has_venv=0 py_cmd report line kind msg fail=0
  [ -f "$dir/pyproject.toml" ] || [ -f "$dir/requirements.txt" ] || { skip "G0 ($app): no pyproject.toml or requirements.txt in $dir"; return 0; }

  # Virtualenv: app-local .venv/venv, repo-root .venv/venv (uv workspace / Python monorepo), or an active VIRTUAL_ENV
  if [ -x "$dir/.venv/bin/python" ] || [ -x "$dir/.venv/bin/python3" ] || [ -f "$dir/.venv/Scripts/python.exe" ] \
     || [ -x "$dir/venv/bin/python" ] || [ -x "$dir/venv/bin/python3" ] || [ -f "$dir/venv/Scripts/python.exe" ] \
     || [ -x ".venv/bin/python" ] || [ -x ".venv/bin/python3" ] || [ -f ".venv/Scripts/python.exe" ] \
     || [ -x "venv/bin/python" ] || [ -x "venv/bin/python3" ] || [ -f "venv/Scripts/python.exe" ] \
     || { [ -n "${VIRTUAL_ENV:-}" ] && [ -d "$VIRTUAL_ENV" ]; }; then
    has_venv=1
  fi
  if [ "$has_venv" = 0 ]; then
    if [ -f "$dir/uv.lock" ] || [ -f "uv.lock" ]; then bad "G0 ($app): .venv missing ⇒ cd $dir && uv sync --locked"
    elif [ -f "$dir/poetry.lock" ]; then bad "G0 ($app): virtualenv missing ⇒ cd $dir && poetry install"
    elif [ -f "$dir/pyproject.toml" ]; then bad "G0 ($app): .venv missing ⇒ cd $dir && uv sync (or python3 -m venv .venv && .venv/bin/pip install -e '.[dev]')"
    else bad "G0 ($app): .venv missing ⇒ cd $dir && python3 -m venv .venv && .venv/bin/pip install -r requirements.txt"; fi
    return 1
  fi

  # uv lockfile drift: --check verifies uv.lock against pyproject.toml without mutating or skipping drift like --frozen
  if [ "${SDLC_PYTHON_LOCK_CHECK:-on}" != off ] && command -v uv >/dev/null 2>&1; then
    if [ -f "$dir/uv.lock" ] && [ -f "$dir/pyproject.toml" ]; then
      if ! (cd "$dir" && uv lock --check >/dev/null 2>&1); then
        bad "G0 ($app): uv.lock is out of sync with pyproject.toml ⇒ cd $dir && uv lock && uv sync --locked"
        return 1
      fi
    elif [ "$dir" != "." ] && [ -f "uv.lock" ] && [ -f "pyproject.toml" ]; then
      if ! uv lock --check >/dev/null 2>&1; then
        bad "G0 ($app): root uv.lock is out of sync with workspace pyproject.toml ⇒ uv lock && uv sync --locked"
        return 1
      fi
    fi
  fi

  # Supply-chain CVE, Windows NTFS case collision, and cross-OS pytest-memray marker guards (pure stdlib, Python 3.8+ compatible)
  if [ "${SDLC_PYTHON_DEP_GUARD:-on}" != off ]; then
    py_cmd="$(_python_find_py || true)"
    if [ -n "$py_cmd" ]; then
      report="$(_python_dep_scan "$py_cmd" "$dir" "${SDLC_PYTHON_ALLOW_ORJSON:-0}" 2>/dev/null)"
      while IFS='|' read -r kind msg; do
        [ -n "$kind" ] || continue
        if [ "$kind" = bad ]; then bad "G0 ($app): $msg"; fail=1
        else warn "G0 ($app): $msg"; fi
      done <<< "$report"
      [ "$fail" = 1 ] && return 1
    fi
  fi

  ok "G0 ($app): Python environment ready"
}

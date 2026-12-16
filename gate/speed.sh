# G12 TEST SPEED helpers — what G12 times and how it reads the duration report. Shared by the gate (G12), `sdlc doctor` and `sdlc upgrade`,
# so the three always agree on an app's timed command and report format. Sourced after the project config; bash 3.2.
#
# Report formats (APP_<id>_TEST_TIMED_FORMAT):
#   jest-json     one JSON report: testResults[].name + assertionResults[].duration (ms) — vitest --reporter=json, jest --json
#   flutter-json  the `flutter test` / `dart test` JSON event stream (--file-reporter json:<file>): ms per test = testDone.time − testStart.time;
#                 hidden tests (loading <file>, setUpAll, tearDownAll) and skipped tests do not count
#   junit-xml     {out} is a directory the command fills with JUnit XML files (<testcase classname name time> in seconds; skipped tests do not count)
# Defaults: vitest/jest (TEST_PARSER) ⇒ jest-json · flutter (TEST_PARSER flutter, or TEST runs `flutter test`) ⇒ flutter-json ·
# pytest (TEST_PARSER pytest) ⇒ junit-xml (-o addopts= -o junit_family=xunit1 --junitxml={out}/junit.xml) ·
# Gradle (TEST runs gradlew with a test task) ⇒ junit-xml, the task once with one --tests <class> per changed file. A TEST_TIMED without a format
# is read the same way: flutter/dart test ⇒ flutter-json, gradlew/pytest/--junitxml ⇒ junit-xml, anything else ⇒ jest-json.

g12_var() { eval "printf '%s' \"\${APP_$1_$2:-}\""; }   # g12_var <app> <FIELD>

g12_gradle_task() { # <TEST command> → the first Gradle test task it runs after gradlew (":app:testStagingDebugUnitTest", "testDebugUnitTest", "test"); empty = none
  printf '%s\n' "$1" | awk '{ for (i = 1; i <= NF; i++) { w = $i
      if (seen && w !~ /^-/) { n = w; sub(/.*:/, "", n)
        if (n == "test" || (n ~ /^test[A-Z]/ && n !~ /Classes$/ && n !~ /^testFixtures/)) { print w; exit } }
      if (w ~ /(^|\/)gradlew?$/) seen = 1 } }'
}

g12_gradle_cmd() { # <TEST command> <task> → TEST with the task's outputs cleaned first (so it runs again) and {gradle-tests} right after the task
  printf '%s\n' "$1" | T="$2" awk '{ t = ENVIRON["T"]; n = t; sub(/.*:/, "", n); p = substr(t, 1, length(t) - length(n)); out = ""; d = 0
      for (i = 1; i <= NF; i++) { w = $i
        if (!d && seen && w == t) { w = p "clean" toupper(substr(n, 1, 1)) substr(n, 2) " " t " {gradle-tests}"; d = 1 }
        if (w ~ /(^|\/)gradlew?$/) seen = 1
        out = out (i > 1 ? " " : "") w }
      print out }'
}

g12_timed_cmd() { # <app> → the command G12 runs: {files} (app-relative test files), {out} (the report: a file, a directory for junit-xml),
  # {gradle-tests} (one --tests <class> per file); empty = no command known for this runner
  local c t; c="$(g12_var "$1" TEST_TIMED)"; [ -n "$c" ] && { printf '%s' "$c"; return; }
  t="$(g12_var "$1" TEST)"
  case "$(g12_var "$1" TEST_PARSER)" in
    vitest) printf '%s' 'npx vitest run --no-file-parallelism --reporter=json --outputFile={out} {files}'; return ;;
    jest) printf '%s' 'npx jest --runInBand --json --outputFile={out} {files}'; return ;;
    pytest)
      local launch="pytest"
      case "$t" in
        "uv run pytest"*) launch="uv run pytest" ;;
        "poetry run pytest"*) launch="poetry run pytest" ;;
        "python3 -m pytest"*) launch="python3 -m pytest" ;;
        "python -m pytest"*) launch="python -m pytest" ;;
        *"/python -m pytest"*|*"/python3 -m pytest"*|*"/python.exe -m pytest"*) launch="${t%%-m pytest*}-m pytest" ;;
        *"/pytest"|*"/pytest "*) launch="${t%%pytest*}pytest" ;;
      esac
      printf '%s' "$launch -o addopts= -o junit_family=xunit1 --junitxml={out}/junit.xml {files}"; return ;;
    flutter) case "$t" in *"flutter test"*) ;; *) t="flutter test" ;; esac ;;
  esac
  case "$t" in   # the same launcher as TEST (fvm flutter test …); the suite's own arguments are dropped
    *"flutter test"*) printf '%s' "${t%%flutter test*}flutter test --concurrency=1 --file-reporter json:{out} {files}"; return ;;
  esac
  c="$(g12_gradle_task "$t")"; [ -n "$c" ] && g12_gradle_cmd "$t" "$c"
}

g12_format() { # <app> [timed command] → the report format: TEST_TIMED_FORMAT, else read from the command (see the header)
  local f c; f="$(g12_var "$1" TEST_TIMED_FORMAT)"; [ -n "$f" ] && { printf '%s' "$f"; return; }
  c="${2-$(g12_timed_cmd "$1")}"
  case "$c" in
    "") ;;
    *"flutter test"*|*"dart test"*) printf 'flutter-json' ;;
    *gradlew*|*"{gradle-tests}"*|*pytest*|*--junitxml*) printf 'junit-xml' ;;
    *) printf 'jest-json' ;;
  esac
}

g12_jvm_classes() { # <file, readable from here> → the test classes it holds (fully qualified, one per line); none for a file outside src/test/java|kotlin
  # Java: its path after src/test/java/ (package dirs → dots). Kotlin: its top-level classes under its package line (the file may be named apart from
  # its class), else its path.
  local f="$1" rel pkg names
  case "$f" in src/test/java/*|*/src/test/java/*) rel="${f#*src/test/java/}" ;; src/test/kotlin/*|*/src/test/kotlin/*) rel="${f#*src/test/kotlin/}" ;; *) return 0 ;; esac
  case "$rel" in *.kt|*.java) ;; *) return 0 ;; esac
  rel="${rel%.*}"
  case "$f" in *.kt)
    pkg="$(awk '/^[[:space:]]*package[[:space:]]/ { p = $2; sub(/;$/, "", p); print p; exit }' "$f" 2>/dev/null)"
    case "$rel" in */*) [ -n "$pkg" ] || { pkg="${rel%/*}"; pkg="$(printf '%s' "$pkg" | tr '/' '.')"; } ;; esac
    names="$(awk '/^[A-Za-z]/ { for (i = 1; i < NF; i++) { if ($i == "class" || $i == "object") { n = $(i + 1); sub(/[^A-Za-z0-9_].*$/, "", n); if (n != "") print n; break }
                                                       if ($i !~ /^[a-z]+$/) break } }' "$f" 2>/dev/null)"
    if [ -n "$names" ]; then printf '%s\n' "$names" | awk -v p="$pkg" '{ print (p == "" ? "" : p ".") $0 }'; return; fi ;;
  esac
  printf '%s\n' "$rel" | tr '/' '.'
}

g12_gradle_module() { # <app-relative test file> → its Gradle module dir ("" = the root project)
  case "$1" in src/test/*) printf '' ;; *) printf '%s' "${1%%/src/test/*}" ;; esac
}

g12_gradle_runs_module() { # <task> <module dir> → 0 when the task runs that module's tests (an unqualified task runs every module that has it)
  local p="${1%"${1##*:}"}" m
  [ -z "$p" ] && return 0
  p="${p%:}"; case "$p" in :*) ;; *) p=":$p" ;; esac
  if [ -z "$2" ]; then m=":"; else m=":$(printf '%s' "$2" | tr '/' ':')"; fi
  [ "$p" = "$m" ]
}

g12_forks_note() { # <app dir> → how a Gradle run times classes: one JVM, one class after another, unless the build sets maxParallelForks
  if grep -rqsE 'maxParallelForks' --include='*.gradle' --include='*.gradle.kts' --exclude-dir=build --exclude-dir=.gradle "$1" 2>/dev/null; then
    printf 'the build sets maxParallelForks: classes may run in parallel'
  else printf 'classes run one after another in one Gradle test JVM'; fi
}

g12_hint() { # <format> → where the time usually goes, for the WARN/FAIL note
  case "$1" in
    flutter-json) printf 'pumpAndSettle over long or repeating animations, real-time waits (Future.delayed, timers, debounce), more widgets or data than the AC needs; the first testWidgets of a file also carries the binding warm-up (~0.2–0.4 s locally)' ;;
    junit-xml) printf 'real-time waits (Thread.sleep, time.sleep, delay, polling timeouts), heavy fixtures or framework start-up per test, more data than the AC needs' ;;
    *) printf 'queries that scan the whole rendered tree, real-time waits (sleep, debounce, fixed delays), more data than the AC needs' ;;
  esac
}

speed_rows() { # <format> <report: file, or directory for junit-xml> <repo root> <app dir> <repo-relative test files...>
  # → "file|avg ms per test|tests|3 slowest" per file the report measured
  local py="${PY_BIN:-python3}"
  "$py" - "$@" <<'PY' 2>/dev/null
import glob, json, os, re, sys
fmt, rep, root, adir = sys.argv[1], sys.argv[2], os.path.realpath(sys.argv[3]), sys.argv[4]
want = sorted(set(w.replace("\\", "/") for w in sys.argv[5:]))
rows = {}

def rel_of(path):  # a path from the report (absolute, or relative to the app dir where the runner ran) → repo-relative
    if not path:
        return ""
    if path.startswith("file://"):
        path = path[7:]
    path = path.replace("\\", "/")
    return os.path.relpath(os.path.realpath(path if os.path.isabs(path) else os.path.join(root, adir, path)), root).replace("\\", "/")

def add(rel, ms, name):
    if rel in want:
        rows.setdefault(rel, []).append((float(ms), (name or "?").replace("|", "/")))

if fmt == "jest-json":
    for r in json.load(open(rep)).get("testResults", []):
        rel = rel_of(r.get("name") or r.get("testFilePath") or "")
        for a in r.get("assertionResults", []):
            if a.get("status") in ("passed", "failed"):
                add(rel, a.get("duration") or 0, a.get("fullName") or a.get("title"))

elif fmt == "flutter-json":
    suites, starts = {}, {}
    for line in open(rep, errors="replace"):
        line = line.strip()
        if not line.startswith("{"):
            continue
        try:
            e = json.loads(line)
        except ValueError:
            continue
        t = e.get("type")
        if t == "suite":
            s = e.get("suite") or {}
            suites[s.get("id")] = s.get("path") or ""
        elif t == "testStart":
            x = e.get("test") or {}
            starts[x.get("id")] = (x.get("name") or "?", x.get("suiteID"), bool((x.get("metadata") or {}).get("skip")), float(e.get("time") or 0))
        elif t == "testDone":
            st = starts.get(e.get("testID"))
            if st is None or e.get("hidden") or e.get("skipped") or st[2]:
                continue  # hidden: "loading <file>", setUpAll, tearDownAll — no test of the file (a test may well be named "loading …")
            name, sid, _, t0 = st
            add(rel_of(suites.get(sid, "")), float(e.get("time") or 0) - t0, name)

elif fmt == "junit-xml":
    import xml.etree.ElementTree as ET
    stems = {os.path.splitext(w)[0]: w for w in want}
    texts, memo = {}, {}

    def declares(w, simple):
        if w not in texts:
            try:
                texts[w] = open(os.path.join(root, w), errors="replace").read()
            except OSError:
                texts[w] = ""
        return re.search(r"\b(class|object|struct)\s+" + re.escape(simple) + r"\b", texts[w]) is not None

    def by_class(cls):  # com.x.FooTest$Inner or tests.unit.test_x.TestCls → the changed file; else the one that declares class
        if cls in memo:
            return memo[cls]
        base = cls.split("$")[0]
        p = base.replace(".", "/")
        hit = next((w for s, w in sorted(stems.items()) if s == p or s.endswith("/" + p)), None)
        if hit is None and "/" in p:
            parent = p.rsplit("/", 1)[0]
            hit = next((w for s, w in sorted(stems.items()) if s == parent or s.endswith("/" + parent)), None)
        if hit is None:
            simple = base.rsplit(".", 1)[-1]
            hit = next((w for w in want if declares(w, simple)), None)
        memo[cls] = hit
        return hit

    files = [rep] if os.path.isfile(rep) else sorted(glob.glob(os.path.join(rep, "**", "*.xml"), recursive=True))
    for f in files:
        try:
            tree = ET.parse(f)
        except (ET.ParseError, OSError):
            continue
        for tc in tree.iter("testcase"):
            if tc.find("skipped") is not None:
                continue
            cls, name = tc.get("classname") or "", tc.get("name") or "?"
            rel = rel_of(tc.get("file") or "") if tc.get("file") else ""
            if rel not in want:
                rel = by_class(cls) if cls else None
            if rel:
                inner = cls.split("$", 1)[1] + " > " if "$" in cls else ""
                try:
                    secs = float(tc.get("time") or 0)
                except ValueError:
                    secs = 0.0
                add(rel, secs * 1000, inner + name)

for rel in sorted(rows):
    d = sorted(rows[rel], key=lambda t: -t[0])
    slow = " · ".join('"%s" %d ms' % (n if len(n) <= 70 else n[:67] + "...", round(ms)) for ms, n in d[:3])
    print("%s|%d|%d|%s" % (rel, round(sum(ms for ms, _ in d) / len(d)), len(d), slow))
PY
}

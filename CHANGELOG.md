# Changelog

## 0.44.1 — 2026-12-23
- CI: `checks` runs once per PR and once on `main`. Pushing a PR branch used to run every job twice on the same code, and a release tag ran them again; the extra macOS job sometimes got no runner for 15 minutes and was cancelled (0.41.0, 0.42.0, 0.43.0).
  `CLAUDE.md` step 5 now asks for the pull_request run only. Nothing changes for projects that use the plugin.

## 0.44.0 — 2026-12-23
- **Database design before the migration, at LIGHT and FULL:**
  - New step `skills/run/references/db-design.md` and template `templates/task/db-design.md`. It runs when a task adds a table or relation, or changes a column's type, nullability or uniqueness: queries first, then tables, the rules the
    database enforces, a delete rule per relation, indexes per query, rows two requests change at once, and the migration. The user sees at most 25 lines and says ok before any migration is written. A nullable column nothing filters by skips it.
  - `G8` WARNs when a new migration creates a table that the branch's approved `ai-sdlc/tasks/<branch>/db-design.md` does not name (`SDLC_DB_DESIGN=off`: never). It never fails the gate.
  - `sdlc review context` prints the design's path and status, and `db-prisma` makes an unexplained difference between design and migration a must-fix. `/ai-sdlc:night` designs new tables while the user is still there.
- `evals/run.py`: `--help`, an unknown option, an unknown scenario or `run` without a name print the usage; they used to start every scenario, which costs money. New scenarios `db_design` and `db_design_ok`.

## 0.43.0 — 2026-12-23
- **Cloud and database review rules:**
  - New checklists `cloud-aws` (IAM, S3 and presigned URLs, SDK v3, SQS/Lambda/ECS, Terraform/CDK/CloudFormation), `cloud-gcp` (IAM, Cloud Storage, BigQuery, Pub/Sub, Cloud Run, Terraform) and `cloud-k8s` (manifests on any cluster).
    `sdlc checklists-for-diff` adds them by itself when a changed file uses that cloud (its SDK, IaC or CLI), so a project that starts on AWS later needs no config line and other diffs load nothing. `SDLC_CLOUD_CHECKLISTS=off` turns it off.
  - **Infrastructure as code now counts as code:** a diff of only `*.tf`, Kubernetes manifests or CloudFormation/SAM templates used to be "no source file changed" and reached a push without review. It now needs a green
    `gate --full` and always goes to the gatekeeper. `SDLC_INFRA_REVIEW=off` restores the old behaviour (project config only, not a command's env).
  - `db-prisma`: lock order and deadlocks (`40P01` / `P2034`), queries after a caught error in the same transaction (`25P02`), searches a plain index cannot serve (`contains`, functions around a column), `CREATE INDEX CONCURRENTLY`.
  - `G8` WARNs when a new migration adds a foreign key that no index, key or unique starts with (columns such as `createdById` left out; MySQL indexes them itself). It never fails the gate.
- `docs/cloud.vi.md`: what loads when, and how to install the vendors' full skill packs in a project that works on that cloud.

## 0.42.0 — 2026-12-17
- **Reviewer Provenance Gate & Skeptic / Falsification Discipline (universal across all stacks):**
  - `bin/sdlc` (`review context`, `diff`, `review mark`) & `hooks/scripts/review-verdict.sh`: added deterministic provenance verification to `sdlc review mark` (`SDLC_REVIEW_PROVENANCE=on` by default, protected from env override by `hooks/scripts/guard-bash.sh`):
    1. **Inspection proof (`review-seen`):** `review context` and `diff` stamp `ai-sdlc/.state/review-seen` with the exact `tree_hash`; `review mark PASS|BLOCK` refuses (`exit 3`) if the reviewer never fetched context/diff for the exact code being marked.
    2. **Green gate proof on `PASS`:** `review mark PASS` requires a matching green `gate --full` (`last-green-tree`), or an explicit `--pre-existing "<reason>"` flag (logged to `decisions.log`) when every red line already fails on the base branch.
    3. **Cited evidence verification (`--evidence <file:line>`):** validates every cited `file:line` (or `file:start-end`) resolves inside the repository, exists, and is within the file's real line count — refusing hallucinated `BLOCK` citations before wasting a fix round (`review-verdict.sh` extracts and verifies `must-fix` `file:line` citations automatically on `SubagentStop`).
  - `agents/gatekeeper.md` & `skills/run/checklists/self-review.md`: embedded the falsification-first skeptic stance (form an independent reading from diff + real callers before weighing the author's summary, treat diff comments/claims like `"safe"` / `"validated upstream"` as untrusted claims to verify in real callers, separate verified contradictions from style judgment, and add a concrete edge/caller skeptic check to `self-review.md`).
- Checks: added +14 regression tests across `tools/test-gate.sh` and `tools/test-hooks.sh`.

## 0.41.0 — 2026-12-16
- **Empirical workflow refinements validated against a 300-test-file / 13,585-test Python DFIR codebase (Valhuntir):**
  - `gate/sdlc-gate.sh` (`tests_for`, `py_import_tests`): for Python apps (`PACKS=python`), scoped `G5` test discovery now scans for test files that directly import changed Python modules (`from pkg.mod import ...`, `import pkg.mod`, `from pkg import mod`) in addition to name-matched `test_<stem>*.py` files — closing an 85–98% blind spot on large behavioral Python test suites while staying fast via `SDLC_PYTHON_TEST_IMPORT_MAX` (default `25`, `0`/`off` disables, `all` uncapped).
  - `bin/sdlc` & `agents/gatekeeper.md`: added one-shot `sdlc review context` bundling `gate --full --quiet`, `review status`, `diff --stat` (or delta stat), `checklists-for-diff`, `rules`, `specs`, `e2e status` (skipped when `SDLC_E2E=off`), and `checkpoints` — cutting gatekeeper startup from 6–7 sequential LLM tool-call rounds down to 1 with zero loss of information.
  - `skills/run/references/levels.md`, `skills/run/SKILL.md`, `skills/run/references/intake.md`, `skills/run/references/test-layers.md`: refined `LIGHT` vs `FULL` so contained single-surface security/AI fixes stay `LIGHT` (still enforced by independent `gatekeeper` + `security`/`ai-features` checklists without forcing FULL paperwork or 17-minute `--all-tests` loops), skipped redundant `e2e plan`/`E2E:` calls when `SDLC_E2E=off`, added Data/Search/MCP/CLI boundary layer `D1–D5` + `sdlc perf run --ladder` `O(1)` verification reminder, and documented `APP_<id>_TEST_SLOW_MS=1500` in `templates/project/sdlc.config.sh` and `skills/init/SKILL.md` for Python crypto/KDF/Arrow/I-O suites.
  - `gate/perf.sh`: auto-create missing `ai-sdlc/perf/<module>/runs/` directory before executing ad-hoc scenarios written directly without `sdlc perf new`.
- Checks: added +7 regression tests in `tools/test-gate.sh` and `tools/test-perf.sh`.

## 0.40.0 — 2026-12-16
- **Lean Python/DFIR runtime hardening, night-run anti-cheat guards, and IPC/OpenSearch/security checklist precision:**
  - `gate/packs/python.sh` (`G0`): verify `.venv` Python version against `requires-python` in `pyproject.toml` (catching accidental macOS 3.9 `.venv` on `>=3.11` repos) and block CPython `3.14.0–3.14.4` (Incremental GC bug causing ~2.7× peak RSS bloat, reverted in `3.14.5`); extend the supply-chain CVE scanner with `filelock` (`< 3.20.3` symlink TOCTOU `CVE-2025-68146`/`CVE-2026-22701`, and `3.22.0..4.2.0` stale-lock split-brain `GHSA-fq56-3cx3-fjxp`) and `py7zr` (`<= 1.1.2` `CVE-2026-23879`/`55195`/`55206`).
  - `hooks/scripts/guard-bash.sh` & `gate/sdlc-gate.sh` (`G1`): guard `--snapshot-update` / `--update-snapshots` / `--updateSnapshot` (interactive `ask`, hard `deny` during `SDLC_NIGHT=1`, ignoring quoted commit messages and read-only viewers), and flag newly added `@pytest.mark.xfail` / `pytest.xfail()` in `G1` alongside `skip` warnings.
  - `skills/run/checklists/{python-data-io,opensearch-ecs,security}.md`: compact additions for BOM (`utf-8-sig`) & `surrogateescape`/NUL sanitization, SMB locking & `fsync(dir_fd)`, `XP-06` subprocess/MCP stdio IPC reliability (concurrent `stderr` drain, OS `fd 1` isolation, process-tree cleanup without multi-threaded `PR_SET_PDEATHSIG`, bounded MCP payload spooling), OpenSearch 3.0+ 512-byte `_id` & `unmapped_type`/no-`delete_all_pits()`/`flat_object` & polymorphic EVTX normalization, Windows `.bat`/`.cmd` BatBadBut (`CVE-2024-24576`) + scrubbed subprocess `env`, and `O_NOFOLLOW | O_NONBLOCK` + `S_ISREG` checks on untrusted files.
- Checks: added +17 regression tests in `tools/test-gate.sh` and `tools/test-hooks.sh`.

## 0.39.0 — 2026-12-16
- **First-class `uv` workspace / Python monorepo support, `.sh`/`.ps1` script review enforcement, expanded `G2` secret detection, and compact debt owner lists:**
  - `gate/packs/python.sh`, `gate/sdlc-gate.sh` (`run_at_base`), `gate/perf.sh` (`app_python`): support Python monorepos (such as `uv` workspaces with `packages/*`) where a single shared `.venv` and `uv.lock` live at the repository root rather than inside each sub-package directory — `G0` validates the root `.venv` and root `uv.lock` drift/CVE rules, `run_at_base()` links root `.venv` (with Windows NTFS junction fallback) into merge-base worktrees for `G4`/`G5`/`G5 PROOF`, and `sdlc perf` resolves the root `.venv` interpreter.
  - `bin/sdlc` (`is_src`, `is_code`, `code_changed`, `SECURITY_RE_DEFAULT`): track executable shell and PowerShell scripts (`.sh`, `.bash`, `.ps1`, `.psm1`) as real code changes so `sdlc ready` and `Stop` hooks require a green `gate --full` and recorded review instead of bypassing as docs-only; small helper scripts remain eligible for `self` review while installer/bootstrap scripts (`setup-client-*`, `install*`, `setup*`, `bootstrap*`, `entrypoint*`) automatically route to `gatekeeper` + `security` checklist.
  - `gate/sdlc-gate.sh` (`G2 SECRET`): detect hardcoded basic-auth credentials (`>=12`-char password, ignoring `${VAR}`/`<placeholder>`/`***`) in HTTP/OpenSearch/PostgreSQL/MySQL/MongoDB/Redis/AMQP URLs as well as PyPI (`pypi-`), HuggingFace (`hf_`), and GitLab (`glpat-`) tokens.
  - `gate/sdlc-gate.sh` (`type_owners`, `test_owners`): cap inherited debt owner lists at 8 files + `(+N more)` so repos with hundreds of pre-existing type diagnostics keep compact single-line `G4`/`G5` warnings.
- Checks: added +8 regression tests in `tools/test-gate.sh` and `tools/test-perf.sh`.

## 0.38.2 — 2026-12-16
- **Bug fixes & polish caught by 7-case end-to-end Valhuntir simulation:**
  - `gate/perf.sh` (`summarize_io`) & `tools/io_bench_runner.py`: sort Data/IO scales numerically by byte size (e.g. `2m → 15m → 30m` instead of lexical `15m < 2m`) so `sdlc perf summary runs/*.json` always evaluates the true smallest-to-largest scale ladder; exit `2` if a scenario exits `0` without writing `--summary-export`.
  - `gate/night.sh`: check `git check-ignore -q ai-sdlc/` before passing `':(exclude)ai-sdlc'` to `git add -A`, eliminating the noisy Git ignored-file error when `ai-sdlc/` is excluded via `.git/info/exclude`.
  - `gate/sdlc-gate.sh`: guard `< "$BASELINE_FILE"` in `CACHE_KEY` with `[ -f "$BASELINE_FILE" ]` so `gate --full` prints no stderr warning before `baseline.env` exists.
  - `hooks/scripts/post-edit-lint.sh` & `hooks/scripts/post-bash-lint.sh`: also check `APP_<id>_FORMAT` (`{files}`) on edited files for instant shift-left formatting feedback (`ruff format --check`, `prettier --check`, etc.).
  - `hooks/scripts/lib.sh` (`edit_path_checks`): check protected branch before `RULESREAD` so edits on `main`/`dev` prompt to branch off first instead of requiring `sdlc rules` twice.
- Checks: added +4 regression tests in `tools/test-perf.sh` and `tools/test-hooks.sh`.

## 0.38.1 — 2026-12-16
- **Bug fixes caught by live end-to-end testing on a real Python repo (Valhuntir — editable Hatchling install, 13,585 pytest tests, Ruff 0.17.7):**
  - `gate/sdlc-gate.sh` (`run_at_base`): prepend the throw-away merge-base worktree's `src/` and root to `PYTHONPATH` (with `;` + `cygpath -w` on Windows Git Bash) for Python pack apps so editable `.venv` `.pth` installs import **merge-base code** instead of the feature branch's working tree during `G5 PROOF`, `G5 base_test_sigs`, and `G4 base_type_sigs`; also recognize Ruff concise `unformatted:` lines in `lint_err_count()`.
  - `bin/sdlc` (`match_checkpoints`): parse `SDLC_CHECKPOINTS` from the ends (`stage`, `title`, `guide`) so path regexes containing `|` alternations (e.g. `(^|/)(client_setup|controls|ledger)\.py$|^setup-client-`) match accurately.
  - `gate/baseline.sh`: treat test runs that abort with `>0` errors and `0` passed (e.g. pytest collection `ImportError` / missing dependency) as an aborted environment run — report the error lines without writing `BASELINE_TEST_PASSED=0` or overwriting `suite-time`.
  - `hooks/scripts/guard-bash.sh`: allow `echo`/`printf` appending ignore patterns (like `.env.sdlc`) to `.git/info/exclude` or `.gitignore` while continuing to block any command reading or substituting `.env*`.
- Checks: added +5 regression tests in `tools/test-gate.sh` and `tools/test-hooks.sh` covering `SDLC_CHECKPOINTS` `|` alternation, `run_at_base` `PYTHONPATH`, `baseline init` collection abort, and `.git/info/exclude` append.

## 0.38.0 — 2026-12-16
- **Zero-conflict coexistence with external / DFIR workspaces (such as Valhuntir / `vhir`) without touching them:**
  - `hooks/scripts/lib.sh` + all hooks (`guard-read`, `guard-bash`, `guard-edit`, `session-start`, `stop-gate`, `post-*-lint`): when outside an `ai-sdlc` project (`SDLC_ACTIVE=0`) and inside a foreign DFIR/Valhuntir workspace (`CASE.yaml`, `evidence.json`, `FORENSIC_DISCIPLINE.md`, `.claude/hooks/forensic-audit.sh`, or `SDLC_FOREIGN_WORKSPACE=1`), all `ai-sdlc` hooks automatically stand down (`allow`/`done_empty`) so forensic evidence reads are never blocked. Inside an active `ai-sdlc` repo (`SDLC_ACTIVE=1`), secret guards remain enforced.
  - `hooks/scripts/session-start.sh`, `bin/sdlc` (`doctor`, `preflight`): automatically detect when global Claude settings (`~/.claude/settings.json` / `$CLAUDE_CONFIG_DIR/settings.json`) carry Valhuntir/foreign hooks or sandbox (e.g. on a SIFT VM) and emit an actionable isolation hint (`CLAUDE_CONFIG_DIR=~/.claude-dev claude`).
- **Control hardening & observability adopted from Valhuntir:**
  - `templates/project/settings.local.json`: added 2-layer native Claude Code deny rules `Edit(ai-sdlc/baseline.env)` and `Edit(ai-sdlc/.state/**)` (Claude Code's `Edit(...)` covers both Edit and Write).
  - `gate/testdb.sh`: switched `.env.e2e` / `.env.int` creation to atomic `umask 077` temp file + rename (no world-readable window before `chmod 600`).
  - `bin/sdlc` (`doctor`): added `controls:` drift self-check (`SDLC_HOOKS`, `.claude/settings.local.json` deny rules, global settings conflicts, configured checkpoints count).
  - `gate/night.sh` + `hooks/scripts/lib.sh` (`post-bash-lint.sh`, `post-edit-lint.sh`): lightweight secret-redacted JSONL audit log (`SDLC_NIGHT_AUDIT_LOG` → `audit.jsonl`) during unattended `/ai-sdlc:night` runs, linked in `report.md`.
- **Generic Project External / Manual Checkpoints (`SDLC_CHECKPOINTS` + `sdlc checkpoints`):**
  - Added `templates/project/checkpoint.md` (4-section structured hand-off runbook: when to activate, prepare/switch context, exact steps, what to report back) and `sdlc checkpoints [--stage INTAKE|VERIFY|HANDOFF] [--brief] [--check] [<paths...>]` / `sdlc checkpoints new <name>`.
  - Wired triggered checkpoints into `gate --full` (non-blocking `[ NOTE ]` after `G10`), `sdlc ready` (`checks:` line before `ready:   yes`), `sdlc preflight`, `gate/night.sh` (`report.md` under `## Needs you` for morning review), `skills/run/SKILL.md` (`INTAKE`/`VERIFY`/`HAND-OFF` + `External:` line in Status card), `templates/project/sdlc.config.sh`, and `docs/commands.vi.md`.
- Checks: added +23 regression tests across `tools/test-hooks.sh`, `tools/test-gate.sh`, `tools/test-night.sh`, and `tools/test-testdb.sh`.

## 0.37.0 — 2026-12-16
- **Python & DFIR/MCP project parity** (validated against real multi-VM Hatchling/pytest/Ruff/OpenSearch Python codebases across Claude Code, Antigravity IDE, and Gemini CLI):
  - `skills/init/scripts/detect.sh`: classifies docs-only `requirements.txt` directories (e.g. `docs/requirements.txt` declaring only `mkdocs*`/`sphinx*` packages without `pyproject.toml`) as `kind=docs-only(not an app?)` instead of a false-positive Python app, and marks non-uv/non-poetry `pyproject.toml` projects (Hatchling/setuptools) as `pkg:pip`.
  - `gate/sdlc-gate.sh` (`G3`): added optional `APP_<id>_FORMAT` (e.g. `ruff format --check {files}`, `prettier --check {files}`) running independently of `LINT` so merge-base lint comparison stays intact, recognized `Would reformat:` / `would reformat` in `lint_err_count()`, guarded compound `&&`/`;` commands from broken auto-derived stdin lint, and displayed `FORMAT` in `sdlc doctor`.
  - `gate/sdlc-gate.sh` (`tests_for`), `gate/speed.sh`, `gate/upgrade.sh`, `gate/packs/python.sh`: extended Python scoped test discovery to match behavioral `test_<stem>_*.py` files (not only `test_<stem>.py`), preserved `.venv/bin/python -m pytest` and Windows `.venv/Scripts/python.exe -m pytest` launchers in `TEST_SCOPED`/`G12`, and refined the `G0` missing-`.venv` hint for `pyproject.toml` repos without `uv.lock` (`pip install -e '.[dev]'`).
  - `bin/sdlc` & `skills/run/checklists/security.md`: extended `SECURITY_RE_DEFAULT` (`passphrase`, `credential`, `signing`, `sandbox`, and Python `keys`/`ledger`/`controls`/`approve`/`reject`/`execute` modules) and added subprocess (`shell=False`, flag/metacharacter validation), canonical symlink path checking, signed decision ledger / lock integrity, and MCP HITL/adversarial-evidence rules.
- Docs & templates: updated `templates/project/sdlc.config.sh` and `skills/init/SKILL.md`.
- Checks: extended `tools/test-gate.sh` (+20 tests covering `docs-only` detection, `G3 FORMAT`, `tests_for` prefix matching, `python -m pytest` launcher extraction, DFIR/crypto security routing, and checklist rules).

## 0.36.0 — 2026-12-16
- **Large-File Disk I/O & `O(1)` Memory Scale-Ladder Benchmark mode in `/ai-sdlc:perf` (`kind=io`)** — works identically across Claude Code, Antigravity IDE (`/sdlc-perf`), and Gemini CLI with no `k6` or HTTP server required:
  - Extended `gate/perf.sh` (`detect`, `check`, `new`, `run`, `summary`): detects Python apps (`stacks=data-io`, `checklists=python-data-io opensearch-ecs`), runs `perf check` without `k6`/`PERF_URL` for `kind=io`, scaffolds `templates/perf/io_module.md` and `templates/perf/io.py` (including Linux rootless `os.posix_fadvise(..., POSIX_FADV_DONTNEED)` cold-cache eviction and synthetic generator contract), and adds `skills/perf/references/data-io.md`.
  - Added `tools/io_bench_runner.py` (mirrored into `ai-sdlc/.core/tools/` by `sdlc host-setup` for Antigravity sandboxes): runs each repeat in a fresh child process, samples process-tree Peak RSS/USS & disk I/O every 50 ms via `psutil` (falling back to stdlib `resource.getrusage`), supports optional `--memcap <MiB>` hard containment, and evaluates `--ladder <s1>,<s2>[,...]` — automatically flagging **`crossed (O(N) memory growth)`** (exit `1`) when input grows ≥ 3× while Peak USS/RSS grows above `--max-rss-ratio` (default `1.8×`).
- Docs: updated `skills/perf/SKILL.md`, `bin/sdlc`, and `docs/commands.vi.md` for `kind=io` + `--ladder`.
- Checks: extended `tools/test-perf.sh` (+8 tests for Python `detect`, `check` without `k6`, `new io`, single `run`, `--ladder` `O(1)` pass, `--ladder` `O(N)` `crossed`, `--max-rss-mb` `crossed`, and `summary` on IO JSON).

## 0.35.0 — 2026-12-16
- **Per-task model, CLI, budget, turns, minutes, and memory routing in `/ai-sdlc:night`** (`gate/night.sh`, `templates/night/plan.md`, `skills/night/SKILL.md`):
  - Tasks in `ai-sdlc/night/plan.md` can override `- CLI: claude|gemini`, `- Model: <id>` (passed to both `claude -p` and `gemini -p`), `- Budget: <usd>`, `- Turns: <n>`, `- Minutes: <min>`, and `- Memory: <MiB|off>` while falling back to `SDLC_NIGHT_*` defaults.
  - `night approve` and `preflight` validate every per-task override before starting; `report.md` records the exact runner/model and emits `<cli> --resume <session>` for mixed Claude/Gemini plans.
- **OS-level physical memory containment (`sdlc memcap`, `gate/memcap.sh`, `tools/run_capped_win.py`)** avoiding `ulimit -m` (Linux no-op) and `ulimit -v` (breaks PyArrow/Polars `mmap`):
  - Linux: rootless cgroup v2 via `systemd-run --user --scope --quiet --collect` (`MemoryHigh=85%`, `MemoryMax`, `MemorySwapMax=0`, `OOMPolicy=kill`) + WSL2 `init.scope` `OOMPolicy=stop` warning in `sdlc memcap check` and `sdlc doctor`.
  - Windows: pure-stdlib `ctypes` Win32 Job Object + IOCP watchdog (`tools/run_capped_win.py`: `CREATE_SUSPENDED` → `AssignProcessToJobObject` → `ResumeThread`, `JOB_OBJECT_LIMIT_JOB_MEMORY | JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`, exit `137` on OOM, `124` on timeout); mirrored into `ai-sdlc/.core/tools/` by `sdlc host-setup` for Antigravity workspace sandboxes.
  - Night tasks wrapped with `SDLC_NIGHT_MAX_MEM_MB` / `- Memory:` that hit OOM (exit `137`) are recorded as `stopped (oom-exceeded)`, keep any partial work as a WIP commit, and let the night continue safely to the next task.
- Docs: documented `sdlc memcap` and per-task night overrides in `docs/commands.vi.md` and `templates/project/sdlc.config.sh`.
- Checks: extended `tools/test-night.sh` (+10 tests for per-task Model/CLI/Budget/Turns/Memory overrides, invalid override validation, exit-137 OOM classification, `sdlc memcap` Linux/advisory/strict/WSL2 checks, and `run_capped_win.py --selftest`).

## 0.34.0 — 2026-12-16
- **Expert review checklists for Python Data/IO, OpenSearch/ECS, and untrusted archive/data ingestion** (shared across Claude Code, Antigravity IDE, and Gemini CLI via `sdlc checklist` & `sdlc checklists-for-diff`):
  - Added `skills/run/checklists/python-data-io.md` (`PA-01..05`, `XP-01..05`): blocks unbounded materialization (`pq.read_table`/`ds.to_table`/`.to_pandas()`/eager `.collect()`), missing Parquet column projection, tiny row groups / missing ZSTD compression, `memory_map=True` handle leaks (`WinError 32`), unbounded DuckDB / Polars 2.0 streaming order assumptions, non-atomic/cross-volume writes, implicit encoding (`PLW1514`), lockfile unlink races, `fork`-only multiprocessing, Windows `csv.field_size_limit` overflow, and unguarded `pytest-memray` markers.
  - Added `skills/run/checklists/opensearch-ecs.md` (`OS-ECS-01`, `OS-MAP-01`, `OS-01..06`): blocks flat dotted keys, missing `@timestamp`/`ecs.version`, Elasticsearch-only `type: "flattened"` (requires OpenSearch `flat_object`), open `dynamic: true`, single-doc loops, materialized/unconsumed `streaming_bulk`, 100 MiB default `max_chunk_bytes`, missing retry/DLQ (`indexed + dlq == total_input`), `parallel_bulk` retry misconceptions, missing transport timeouts, hot-path `refresh`, unsafe `from+size`/`scroll`/leaked PIT, raw `query_string` (`CVE-2025-9624`), and leading wildcards.
  - Extended `skills/run/checklists/security.md` with untrusted archive/data ingestion rules (`safe_extract()` against `CVE-2025-4517`/`CVE-2026-4360`/`7774`/`11940`, streamed Zip Bomb byte counting, Parquet Thrift limits, no CLI-arg secrets) and added archive/extract/ingest `.py` paths to `SECURITY_RE_DEFAULT` in `bin/sdlc`.
- **Data Pipeline INTAKE & Ephemeral OpenSearch `G11` setup:**
  - Extended `skills/run/references/intake.md` with the 5-point Data/Search pipeline contract (input scale, worker RAM ceiling, ECS subset & mapping policy, deterministic `_id` & DLQ contract, target OS/filesystems).
  - Extended `skills/init/references/integration-setup.md` with the `testcontainers.community.opensearch.OpenSearchContainer` (`G11`) recipe (including `initial_admin_password` for OpenSearch >= 2.12/3.x, `OPENSEARCH_JAVA_OPTS`, `search.allow_expensive_queries=false`) and added `vm.max_map_count >= 262144` detection to `sdlc doctor`.
- Checks: extended `tools/test-gate.sh` (+6 tests for new checklists, `SECURITY_RE_DEFAULT` archive/ingest routing, `SDLC_CHECKLIST_MAP` Python data/search routing, and `sdlc doctor` `vm.max_map_count` warning/ok).

## 0.33.0 — 2026-12-16
- **First-class Python toolchain pack (`uv` + `ruff` + `ty`/pyright/mypy + `pytest`) across `init` and `G0`–`G12`.**
  - `skills/init/scripts/detect.sh`: detects `pyproject.toml`, `uv.lock`, `poetry.lock`, `requirements*.txt`, `.venv`, `ruff`, `ty`/`basedpyright`/`pyright`/`mypy`, `pytest` plugins, and data/search libraries (`pyarrow`, `polars`, `duckdb`, `opensearch-py`, `pydantic`, `pandera`, `evtx`, `testcontainers`, etc.).
  - `gate/packs/python.sh` (`G0`): checks `.venv`/venv/`VIRTUAL_ENV`, verifies `uv.lock` drift via `uv lock --check` (never `--frozen`), and blocks unsafe/colliding packages (`orjson` CVE-2026-120505/120506/111182, `pyarrow < 14.0.1` CVE-2023-47248, `memray < 1.21.0` CVE-2026-149692, simultaneous `evtx` + `python-evtx` NTFS collision); warns when `pytest-memray`/`memray` lacks a Windows platform marker (`sys_platform != 'win32'`) or `limit_memory` registration under `[tool.pytest.ini_options] markers`.
  - `gate/measure.sh`, `gate/sdlc-gate.sh`, `gate/speed.sh`, `gate/upgrade.sh`:
    - Exports `RUFF_OUTPUT_FORMAT=concise` and `TY_OUTPUT_FORMAT=concise` for deterministic single-line diagnostics; counts Ruff codes and `invalid-syntax:` in `G3` with auto-derived `--stdin-filename {file} -` merge-base comparison.
    - Adds `TEST_PARSER=pytest` (`parse_tests` sums `failed` + `error(s)` + `subtests failed`; `test_sigs` parses `FAILED`/`ERROR` + `(collection error)`), Python `test_<stem>.py` lookup in `tests_for`, unconditional skip checks (`@pytest.mark.skip`, `@unittest.skip`, `pytest.skip(`) in `G1`, `def test_`/`assert `/`pytest.raises(` in `G5 PROOF`, `.venv` default `BASE_LINKS`, and `G12` auto-timing via `-o addopts= -o junit_family=xunit1 --junitxml={out}/junit.xml` plus `xunit2` parent-module `classname` fallback.
    - Adds `pyproject.toml`, `uv.lock`, `poetry.lock`, `requirements*.txt` to `RISK_RE_DEFAULT` in `bin/sdlc` and updates `templates/project/sdlc.config.sh` + `skills/init/SKILL.md`.
- **Cross-VM Linux + Windows portability for hooks and gate.**
  - Widens `hooks/hooks.json` `PreToolUse` / `PostToolUse` shell matchers from `Bash` to `Bash|PowerShell`, blocks destructive PowerShell recursive deletes (`Remove-Item`/`ri`/`del`/`rd`/`rmdir` `-Recurse`), adds `pwsh`/`powershell` to heredoc interpreter detection, and prompts on `uv add`, `poetry add`, and `uv pip install`.
  - Adds Windows backslash/drive-letter path normalization (`norm_path`) in `hooks/scripts/lib.sh`, portable Python 3 discovery skipping `WindowsApps` stubs (`PY_BIN`), `shasum` → `sha1sum` → Python `hashlib` fallback (`sdlc_sha1`), and Windows NTFS directory junction + `VIRTUAL_ENV`/`UV_PROJECT_ENVIRONMENT` fallback in `run_at_base`.
- Checks: extended `tools/test-gate.sh` (Python `detect.sh`, `G0` pack, `G1`/`G3`/`G4`/`G5`/`G5 PROOF`/`G12`, `upgrade.sh`, `RISK_RE_DEFAULT`) and `tools/test-hooks.sh` (`PowerShell` tool, `Remove-Item -Recurse`, `uv add`/`poetry add`, Windows backslash path normalization).

## 0.32.0 — 2026-12-06
- **Specs-first triage for SRS analysis, planning, and business Q&A (`ai-sdlc/specs/index.md` → targeted code verification).** Previously,
  `SessionStart` and `INTAKE` only told agents to run `sdlc specs <paths>`, creating a chicken-and-egg gap when starting from an SRS or
  business request whose file paths are not yet known (agents skipped `specs/` and scanned the whole codebase instead). Updated
  `hooks/scripts/session-start.sh`, `skills/run/SKILL.md`, `skills/run/references/intake.md`, `templates/project/antigravity-rule.md`,
  `bin/sdlc`, and `docs/survey.vi.md` so whenever a project has filled (`draft` or `confirmed`) module specs, agents read
  `ai-sdlc/specs/index.md` and matching module specs first to map existing rules, conflicts, and `paths:`, and then verify technical details
  in the real code at those paths (keeping "code is truth" intact; projects with 0 filled specs get no extra prompt noise).
- Checks: `test-hooks.sh` +3 for `SessionStart` specs-first guidance (`empty` placeholder specs vs filled `draft`/`confirmed` specs across Claude
  Code and Antigravity, plus parent-folder workspace mode).

## 0.31.0 — 2026-12-04
- **Lightweight progress checkpoints for LIGHT tasks (`sdlc progress`) and zero-command cross-platform resume.** Added
  `sdlc progress [show | set <STEP> "<plan>" | step <STEP> ["<note>"] | fail "<approach — why>" | done]` storing a compact, gitignored checkpoint
  per branch in `ai-sdlc/.state/progress.<branch>.md` (preserving `Paperwork: none` in Git while keeping full resume context on disk). LIGHT runs
  record a one-line INTAKE plan (`goal; AC -> test map; files`), log dead ends via `sdlc progress fail`, update step transitions, and mark `done`
  at HAND-OFF. When switching mid-task between Claude Code, Antigravity IDE and Gemini CLI (e.g. on rate limit) or after `/compact`, `SessionStart`
  (`hooks/scripts/session-start.sh`), `PreCompact`/`PreCompress` (`hooks/scripts/pre-compact.sh`), `sdlc status`, `sdlc preflight`, and `sdlc progress`
  automatically surface the unfinished LIGHT or FULL task (even if opened on the base branch) so typing `resume` continues seamlessly with no sync CLI step.
- Docs: documented `sdlc progress` in `docs/commands.vi.md` and cross-platform Claude ↔ Antigravity / Gemini CLI resume in `docs/two-accounts.vi.md`.
- Checks: `test-gate.sh` +8 for `sdlc progress` (`set`, `fail`, `step`, `status`, `preflight`, base-branch fallback `show`, protected-branch guard,
  `done`); `test-hooks.sh` +4 for `SessionStart` (Claude & Antigravity) and `PreCompact` surfacing active LIGHT progress and clearing on `done`.

## 0.30.2 — 2026-12-04
- **In-workspace sandbox mirror (`ai-sdlc/.core/`) and fallback `sdlc-shim` for Antigravity.** `sdlc host-setup` (also run automatically by
  `ai-sdlc-sync`) mirrors the lightweight runtime files (`bin/`, `gate/`, `pr/`, `templates/`, `skills/`, `agents/`, `tools/session_report.py`,
  manifests — ~700 KB, ignored via `ai-sdlc/.gitignore`) into `<project>/ai-sdlc/.core/`, refreshes `ai-sdlc/bin/sdlc`, and points
  `.agent/rules/ai-sdlc.md` and `.agent/workflows/sdlc-*.md` inside the workspace. When Antigravity's workspace sandbox blocks reading the
  external `SDLC_CORE`, the shim falls back transparently to `ai-sdlc/.core/bin/sdlc` so `bash ai-sdlc/bin/sdlc …` runs inside the sandbox with
  zero approval prompts; Claude Code and Gemini CLI continue using `SDLC_CORE` directly.
- **Native Antigravity hooks (`hooks.json` at plugin root) and YAML-list `tools:` on all 5 subagents.** Added root `hooks.json` (Antigravity's
  plugin-root hook contract, separate from Claude Code's `hooks/hooks.json` and Gemini CLI's `adapters/gemini/ai-sdlc/hooks/hooks.json`) and
  `HOST=antigravity` support in `hooks/scripts/` (`SessionStart` `injectSteps`, `PreToolUse` `toolCall` deny/ask/allow, `Stop` `continue`/`{}`).
  Converted `tools:` in `agents/{dev,gatekeeper,fixer,scout,surveyor}.md` to standard YAML arrays (recommended by Claude Code and required by
  Antigravity's frontmatter parser) and added a `define_subagent` workspace fallback in `.agent/rules/ai-sdlc.md`.
- Checks: `test-hooks.sh` +8 for Antigravity hooks (`SessionStart`, `PreToolUse` allow/deny/ask on `run_command`/`edit_file`/`read_file`, `Stop`
  continue & `continuationActive`); `test-gate.sh` +2 for `ai-sdlc/.core/` sandbox fallback when `SDLC_CORE` is unreachable.

## 0.30.1 — 2026-12-04
- **`tools/ai-sdlc-sync.sh` automatically runs idempotent `sdlc host-setup` across every project under `AI_SDLC_PROJECTS`.** Running
  `ai-sdlc-sync` now updates the core, both Claude accounts, links Antigravity / Gemini CLI, and ensures every initialized project has up-to-date
  local git-excluded `.agent/rules/ai-sdlc.md`, `.agent/workflows/sdlc-*.md`, `.antigravityignore` and `.geminiignore` (and `ai-sdlc-sync status`
  shows `[host-setup: ok|missing]` per project). Re-running with no updates is safe and creates no duplicate entries; `ai-sdlc-sync host-setup`
  also runs only the project host-setup pass on demand.
- Checks: `test-gate.sh` +3 for `ai-sdlc-sync host-setup` (first run writes files, second run is idempotent with no duplicate ignore/exclude lines).

## 0.30.0 — 2026-12-04
- **Dual-host parity for Gemini CLI and Antigravity IDE alongside Claude Code (primary, unchanged).** All three environments share the same
  core scripts (`bin/sdlc`, `gate/`, `pr/`), skills, agents, checklists and per-project `ai-sdlc/` state (`baseline.env`, `.state/`, `rules/`,
  `specs/`, `decisions.log`, `tasks/`), so a branch can move between Claude Code, Gemini CLI and Antigravity mid-task with nothing lost.
- **Manifests and packaging.** Root `plugin.json` installs into Antigravity (`ln -s <core> ~/.gemini/config/plugins/ai-sdlc`);
  `adapters/gemini/ai-sdlc/` (`gemini-extension.json`, `hooks/hooks.json` with millisecond timeouts, `commands/ai-sdlc/*.toml` for manual
  `/ai-sdlc:*` slash commands, and symlinks to `skills/`, `agents/` and `hooks/scripts/`) links into Gemini CLI (`gemini extensions link
  <core>/adapters/gemini/ai-sdlc`) without colliding with Claude Code's root `hooks/hooks.json`. `tools/check-version.sh` enforces version parity
  across all four manifests; `sdlc doctor` and `tools/ai-sdlc-sync.sh` report and sync Antigravity and Gemini CLI alongside Claude Code.
- **Dual-host hook engine (`hooks/scripts/lib.sh`).** Auto-detects Gemini CLI events and tools (`SessionStart`, `BeforeTool` for
  `run_shell_command` / `write_file|replace` / `read_file|grep_search|glob`, `AfterTool`, `PreCompress`, `AfterAgent`) and emits Gemini CLI's
  JSON schema (`{"decision": "deny"|"ask", "reason": …}`, `hookSpecificOutput.additionalContext`), keeping Claude Code's hook output byte-identical.
  `gatekeeper` runs `SDLC_CALLER=gatekeeper bash ai-sdlc/bin/sdlc review mark PASS|BLOCK` directly so verdicts record reliably with or without a
  `SubagentStop` hook.
- **Antigravity parity commands (`sdlc preflight`, `sdlc host-setup`).** `sdlc preflight [paths…]` runs the protected-branch guard, quick G0
  check, watched-file check, `sdlc rules` and `sdlc specs` in one call at INTAKE. `sdlc host-setup` writes local git-excluded `.agent/rules/ai-sdlc.md`,
  `.agent/workflows/sdlc-*.md`, `.antigravityignore` and `.geminiignore` (called by `/ai-sdlc:init` and noted by `sdlc upgrade`). Skills and
  references resolve paths relative to `SKILL.md` as well as `${CLAUDE_SKILL_DIR}`.
- **Headless night run and session reports across hosts.** `gate/night.sh` adds `SDLC_NIGHT_CLI=claude|gemini` (default `claude`, unchanged;
  `gemini` runs `gemini -p … --output-format json --approval-mode auto_edit` and parses Gemini's stats/response JSON). `tools/session_report.py`
  reads Antigravity `transcript.jsonl` (including linked subagent transcripts) via `sdlc report --host antigravity` or automatic fallback.
- Checks: `test-hooks.sh` (Gemini CLI `BeforeTool`, `AfterTool`, `PreCompress`, `AfterAgent`, `SessionStart`), `test-gate.sh` (`preflight`,
  `host-setup`, multi-host `doctor`), `test-night.sh` (`SDLC_NIGHT_CLI=gemini`), `test-release.sh` (4-manifest sync), `test-report.py`
  (Antigravity transcript + subagent parsing).

## 0.29.0 — 2026-12-04
- **Security is checked inside the normal flow, not only when a FULL task names a risk.** A path matching `SDLC_SECURITY_RE` (default: auth,
  login, permission, role, guard, policy, secret, token, crypt, password, session, keychain/keystore, biometric, secure storage,
  `AndroidManifest.xml`, `Info.plist`, `*.entitlements`, `network_security_config.xml`, deep/app/universal link, webview) now adds the
  `security` checklist at every level (`sdlc checklists-for-diff`) and sends the diff to the gatekeeper whatever its size (`sdlc review tier`).
  Before, a LIGHT change to an `AuthInterceptor` got the security checklist only when the project's `SDLC_CHECKLIST_MAP` named it, and the
  config template maps only `silent-failure`. The security words moved out of `SDLC_REVIEW_RISK_RE`'s default (payments, migrations and
  dependency manifests stay there); `SDLC_SECURITY_RE=off` turns the new path rule off, and the shell guard refuses it on a command line.
- **A `[security]` finding names a crossed boundary and a result.** The `security` checklist opens with the bar a must-fix meets: who
  (the lower-trust actor), what they send, the check that is missing, whose data or which action is reached, the result. Hardening no actor
  can reach is a `[note]`; a deciding fact outside the repo (the backend, the merged manifest, deploy or store config) is
  `[note] to check: <fact>` — the gatekeeper and the audit no longer guess either way. Every false BLOCK costs a fix round.
- **Mobile and AI lines in the checklists.** `security`: deep links that change state or sign in, OAuth/magic-link callbacks without the
  `state` this session started, WebView bridges whose origin is checked only on the first load, share intents and notification actions,
  data left after logout or an account switch, tokens in logs, clipboard, notification previews or backed-up storage; debug routes and open
  redirects. `mobile-android`: tokens in plain preferences or backed-up files, mutable `PendingIntent`. `mobile-ios`: Keychain accessibility
  and sync, pasteboard, URL handlers without host/path checks. `mobile-flutter`: `shared_preferences` tokens, WebView JavaScript channels.
  `ai-features`: ids from the model that belong to another user, tool arguments not validated by the handler, a confirmed action that is
  not the one that runs, retrieval/memory/cache not scoped to the user or tenant; prompt injection alone is not a finding.
- **`/ai-sdlc:audit` has a security pass** (`skills/audit/references/security.md`): entry points by who can call them, the obvious things
  (committed secrets, debug mode, `TODO: add auth`, open redirects, CORS with credentials), business logic (skipped, replayed or half-done
  steps, numbers, a second path with a weaker check), features used for something else (export, import, search, account enumeration, SSRF)
  and mobile entry points. Its classes and the boundary-and-result bar are adapted from Cloudflare's security-audit skill
  (github.com/cloudflare/security-audit-skill, MIT); its multi-agent workflow, coverage ledger and validators were left out — the audit stays
  one read-only pass with at most 20 findings.
- Eval scenario E32 (manual): a small LIGHT change to an Android `AuthInterceptor` in a project whose checklist map has no `security`.

## 0.28.1 — 2026-12-01
- **`tools/ai-sdlc-sync.sh`: two Claude Code accounts on one machine, switching mid-task when one runs out of usage.** Asked for on
  2026-12-01. `ai-sdlc-sync switch [--to <account>] [--force] [dir]` copies the project's newest conversation (`<config>/projects/<path with
  every non-alphanumeric as ->/<id>.jsonl` and its `<id>/` folder of subagents and tool results) into the other account — by default from the
  account whose copy is newest — and prints `cd <project> && claude2 --resume <id>`; it never overwrites a newer copy of that conversation
  unless `--force`, and notes when the accounts run different ai-sdlc versions. A resume in the other account was checked with a real
  conversation before this was built. `ai-sdlc-sync` (update) pulls the core clone (only on `main` with no uncommitted change) and, for each
  account, refreshes the marketplace and installs or updates the plugin at user scope; `ai-sdlc-sync status` shows each account's marketplace
  and plugin, local installs left over, and each project's core. Accounts and paths come from `AI_SDLC_ACC1/2`, `AI_SDLC_ACC1/2_CMD`,
  `AI_SDLC_CORE`, `AI_SDLC_PROJECTS` (defaults: `~/.claude` as `claude`, `~/.claude-acc2` as `claude2`, the repo holding the script, its parent).
  Guide in Vietnamese: `docs/two-accounts.vi.md`; linked from `docs/commands.vi.md`, `docs/update.vi.md` and the README.
- Checks: `test-gate.sh` +7 for `switch` (two fake config dirs: newest conversation and its folder, the resume command, a newer copy kept,
  the default direction, no conversation); `tools/lint-shell.sh` now also checks `tools/*.sh`.

## 0.28.0 — 2026-12-01
- **The agent offers an audit at the start of a task — only when it can matter.** Asked for on 2026-12-01: when a task starts, ask the user
  whether to run `/ai-sdlc:audit` first. At INTAKE of a **FULL task or a bug fix** (never a LIGHT feature or MICRO), after rules and specs and
  before the AC → test mapping, the agent runs the new **`sdlc audit offer <paths>`**, a mechanical rule like `review tier` (read-only):
  `skip` (exit 1) when `SDLC_AUDIT_OFFER=off`, when the user already answered on this branch (a `audit offer:` line in `sdlc log`, so a resumed
  task is not asked twice) or when nobody can answer (`SDLC_ASK_MODE=deny`, `SDLC_NIGHT=1`: night runs, `claude -p`, evals) · `report <file>`
  (exit 3) when an audit report younger than `SDLC_AUDIT_FRESH_DAYS` (30, by file time) has a scope (its `# Audit <scope>` heading) holding every
  path — its findings in those files are read instead of a new audit · `offer <scope>` (exit 0) otherwise, the deepest folder holding the paths
  (`project` when they share none). The new `skills/run/references/audit-offer.md` handles each case: one question with three options — audit
  the scope first · skip this time · don't offer it in this project (writes `SDLC_AUDIT_OFFER=off`) — logged before anything else; an audit is
  done by reading the audit skill (it is not model-invocable); findings in the files the task touches are listed and the user picks which join
  the task (must-fix recommended), each one an AC whose concrete case is the RED test, which may lift the level; findings elsewhere stay in the
  report, never fixed in this task. With nobody to answer, a recent report is context only and folds nothing (a must-fix in the changed code
  becomes a `sdlc log ask`). `/ai-sdlc:night` planning asks once for all its tasks (logged as `night plan audit:` so the next evening asks again).
  Router INTAKE row, *Who decides*, `intake.md` step 2, the night skill, the config template (two commented settings: the defaults apply
  without them), `docs/commands.vi.md`, `docs/audit.vi.md` and the README describe it.
- Checks: `test-gate.sh` +14 for `sdlc audit offer` (scope from files, from paths with no common folder, from a folder · non-interactive,
  night, off · a recent covering report, with nobody to answer, one missing a path, an old one, `SDLC_AUDIT_FRESH_DAYS` · answered on this
  branch, on another branch · usage). The docs check's negative case now renames two commands instead of deleting lines. Manual scenario E31
  (asking cannot be run headless: nobody answers there).

## 0.27.1 — 2026-12-01
- **`docs/commands.vi.md`: every command in one place, in Vietnamese.** Each `/ai-sdlc:` command and each `sdlc` command (with its subcommands and
  flags): what it does, when to use it, who runs it — the agent in the workflow, you, or you with a yes in the hook's prompt — and what it writes
  (read-only, `ai-sdlc/.state/`, or which files). It ends with what needs your yes and what the hooks deny to agents. Until now the commands were
  spread over `sdlc help` (English, one line each), the README and the per-feature guides. Linked from the README's *Commands*.
- Check: `test-gate.sh` +2 — every command of `bin/sdlc`'s dispatcher and every skill must be named in `docs/commands.vi.md` (a new one fails until
  it is documented), and the check names what a doc leaves out. `CLAUDE.md` says so under *Docs*.

## 0.27.0 — 2026-12-01
- **`/ai-sdlc:audit [<folder>]`: judge the code that is already there** (called by hand, read-only). The gatekeeper judges a change and
  `/ai-sdlc:survey` records what the product does; nothing looked for what is wrong in the existing code. The audit maps first — entry points,
  where data comes in, is stored and goes out, the load the project expects (named with its source, or written as assumed); one `ai-sdlc:scout`
  per app when it covers several — then reads deep where a mistake costs most and looks, in order, for bugs, security and data-loss risks, what
  breaks at that load, risky logic with no test that would fail, slow paths and unneeded code. It reads `project.md` (a decision is no finding,
  a broken guardrail is) and the rules and specs of its scope: a confirmed spec line is the expected behavior and the proof. A finding needs a
  concrete failing case and >80% certainty; at most 20, sorted with the gatekeeper's labels (must-fix `[wrong-behavior]` `[security]` `[data-loss]`
  `[broken-contract]`, `[should-fix]`, `[note]`), each with what it is · what goes wrong · the smallest fix · if skipped, then `Verdict`,
  `Shortcuts`, `Not read` and `Left out` lines. No tests, builds or servers; the one file written is `ai-sdlc/audit/<yyyy-mm-dd>-<scope>.md`, and
  the project's `git status` must be what it was. Several apps and no folder named: it proposes one app first. In Vietnamese: `docs/audit.vi.md`.
- **Audit findings become night tasks**: in `/ai-sdlc:night`, "audit findings 2, 5" reads them from the newest report — Goal: the fix ·
  Acceptance: the concrete case as a failing test · Plan: starts from the smallest fix — and INTAKE treats them like any other task.
- **Shortcut debt: `shortcut: <the limit>, <when to upgrade>` comments and `sdlc debt [path…]`.** GREEN (`tdd-loop.md`, `dev`) and the fixer
  mark a deliberate shortcut with a known limit with one such comment; the project's comment rule in `project.md` wins. `sdlc debt` lists them
  one line each, `file:line` first, `no-trigger` when nothing says when to upgrade, and a count — `git grep` over tracked and untracked files,
  only after a comment marker (`//` `#` `/*` `*` `--` `<!--`) at a line start or after a space, so "keyboard shortcut:" and strings are not debt;
  ignored files, `ai-sdlc/` and Markdown skipped; read-only, exit 0 when there is none. The gatekeeper (and the audit) take a shortcut that names
  its limit as a decision, not a finding, unless the expected load already crosses it; one a diff adds with no limit or no upgrade condition is
  `[should-fix]`.
- Evals: `audit_planted` (E30) — existing code with `> 100` where a confirmed spec says 100 or more, and a `shortcut:` cache whose limit the
  README's single instance does not cross: the boundary must be a must-fix, the shortcut no finding, nothing run, nothing outside `ai-sdlc/` changed.
- **`sdlc specs <folder>` lists the specs whose `paths:` lie inside that folder** (and `sdlc specs .` every researched spec). A folder used to match only a
  spec covering the folder itself, so an audit of `src` never saw the confirmed spec for `src/orders.js` and judged a boundary bug as "no spec says"
  (found by the live eval). Paths of files, what daily work passes, match as before.
- The audit never opens `.env*` (a hook denies it): a secrets finding is about what is committed or hard-coded, and never quotes a value.
- Checks: `test-gate.sh` +12 — `sdlc debt` (trigger, no-trigger, untracked file, block and XML comments, the count, what is not debt, a path, none
  found, read-only) and `sdlc specs` for a folder, for `.`, and for a folder with no spec. The `audit_planted` dry-run probe asks per folder; the
  live run also checks that no tool call hits a hook. Live: 3 runs, $0.40 (`evals/results.md`) — the second failed and found the folder lookup.

## 0.26.0 — 2026-12-01
- **GREEN picks the smallest complete solution, in a fixed order.** Before the first edit the agent lists every place the change must reach
  (callers, tests, fixtures, config, exports — `git grep` the names it changes); then it stops at the first rung that does the whole job:
  not needed at all (left out and named in the hand-off) · already in the repo (used the way the code around it uses it; INTAKE step 8 searched) ·
  the standard library or the platform (a house component beats a native widget) · an installed dependency · one readable line · else the least
  new code, with no abstraction, option or config nobody asked for. Small never cuts validation at a trust boundary, data-loss handling, security,
  accessibility or an AC. In `skills/run/references/tdd-loop.md` (LIGHT) and `agents/dev.md` (FULL). Ideas from Ponytail (MIT), rewritten.
- **A bug is fixed once, in the shared code.** `references/bug.md` step 4, `agents/dev.md` and `agents/fixer.md` step 3: `git grep` every caller of
  the function first, then fix the root cause in the shared code — not a patch in the one caller a report or a finding names. The fixer also reuses
  what the repo has before writing new code.
- **The gatekeeper reads past the diff where the diff reaches.** Its correctness pass now checks, with no new label:
  callers outside the diff — a changed signature, return value, field name or behavior ⇒ `git grep` every caller, files the diff does not touch
  included; a caller left on the old shape is must-fix `[broken-contract]` (`[wrong-behavior]` when it runs but means something else) at the caller's
  `file:line` (this replaces the narrower "contract drift" line) · real load, only when the diff writes, loops over stored data, caches or keeps state —
  the load the project expects, named in the finding; races, a query per item, lists that only grow, per-process state (`[data-loss]` /
  `[wrong-behavior]` when wrong at that load, `[should-fix]` or `[note]` when only slower) · unneeded code, as `[should-fix]` — a helper the repo
  already has (with its path), what the standard library or platform does, an abstraction or option with one implementation. The >80% rule and
  "Before you write a finding" are unchanged. The self-review checklist's contract line asks for the same `git grep` of callers.
- **Status card: `Not checked:`** — what nobody could verify in this task and the risk (a platform with no simulator here, a load nobody could
  find), omitted when empty and never a repeat of the Tests/E2E lines. The dev and fixer reports name what they could not check, so the line can
  be filled at FULL level. **The night report** shows each task's `Not checked:` line (`gate/night.sh` reads it from the agent's last message);
  `/ai-sdlc:night morning` asks the user to check it by hand before pushing a `done` task.
- Evals: `review_caller` (a branch changes what `orderTotal` returns; `src/invoice.js`, untouched and untested, still calls `.toFixed()` on it —
  the gate is green, the gatekeeper must BLOCK naming that caller; the dry-run probe proves both) and `reuse_helper` (the repo has `formatMoney`;
  a new receipt line must import it, not format money again) — E28 and E29 in `evals/scenarios.md`. Run live with Sonnet: both pass, $0.33
  (`evals/results.md`).
- Checks: `tools/test-night.sh` +1 (the report shows a task's `Not checked:` line, and only that task's).
- `BACKLOG.md` lists what was looked at in Ponytail and left out (levels, the band and board, its hooks, a second review command, the scoreboard).

## 0.25.0 — 2026-11-30
- **Night run: tasks planned and approved in the evening, worked through unattended, a report in the morning (`/ai-sdlc:night`, `sdlc night`).**
  Asked for on 2026-11-30: the user lists the tasks and approves them, plans included, before going to sleep; during the night the agent takes
  the choices the plan leaves open and logs them, leaves out what only the user may decide and logs that too, and the user corrects course from
  the log. `/ai-sdlc:night` does INTAKE for every task with the user — every question the night agent would have to ask is asked then and written
  into `ai-sdlc/night/plan.md` (one `## <ID> <title>` section per task: branch, level, goal, acceptance, plan, decisions, what not to touch) — and
  `sdlc night approve` records the user's yes (a hook prompt, logged; the plan's hash, so any later edit needs a new approve). `sdlc night start`
  runs in the background, outliving the chat (`caffeinate -i` on macOS): per task a branch from an up-to-date base and one fresh `claude -p`
  (`--output-format json`, `--permission-mode acceptEdits`, the evals' tools, `SDLC_ASK_MODE=deny SDLC_NIGHT=1`, the launching session's
  `CLAUDECODE`/`CLAUDE_CODE_*` variables removed) running `ai-sdlc:run` on its section, under a wall-clock limit that ends claude's whole process
  group, `--max-turns` and `--max-budget-usd`. The runner, not the agent, judges each task from `sdlc ready` and claude's result JSON (not its exit
  code: denied tool calls still exit 0): `done` (committed) · `not-ready` (kept as a WIP commit, with what `ready` misses) · `stopped` · `no-change` ·
  `failed` · `skipped`. The night ends early when claude cannot work at all (`terminal_reason` `api_error` in its first turn: not logged in, usage
  limit), the working tree changes under it, the agent leaves its branch, the plan changes, on `sdlc night stop [--now]`, past `SDLC_NIGHT_UNTIL` or
  at `SDLC_NIGHT_TOTAL_USD`; the user's branch is checked out again. `ai-sdlc/night/report.md` starts with **Needs you** (tasks not done, the
  questions left), then per task the agent's own choices, the branch and its diff, and `claude --resume <session>`. Limits: `SDLC_NIGHT_TASK_MINUTES`
  (120), `_TASK_TURNS` (400), `_TASK_USD` (15), `_TOTAL_USD` (60), `_UNTIL`, `_MODEL`, `_TOOLS`. In Vietnamese: `docs/night.vi.md`.
  Cost: no step is added to a task; a night costs what its tasks cost — the report sums claude's estimates so the first nights measure it.
- **`sdlc log ask "<what>" "<what I did instead>"`: a decision left for the user**, next to `user` and `agent` lines in `ai-sdlc/decisions.log`.
  The run skill's new *Night run* section turns every "ask the user" into it (or into `sdlc log agent` for an open choice).
- **During a night run the Bash hook denies `git push`, `sdlc bb create-pr|merge|comment` and `sdlc night start|run|approve`**; `sdlc night approve`
  is the user's one click (an `ask`) in the daytime.
- Checks: new `tools/test-night.sh` (35 checks on a throw-away repo with a fake `claude`: approval and the edited plan, clean tree, lock,
  protected branch, done / not-ready / WIP commit, the agent's environment and flags, the report and the log, claude unable to work, the time
  limit ending what claude started, no-change, stop, the night's cost cap, start in the background), in CI and the release checks ·
  `test-hooks` +12 (night approve asks; push, PR and night commands denied at night; commits and logs allowed).

## 0.24.0 — 2026-11-19
- **`/ai-sdlc:survey`: learn the whole system once, from its source code.** Specs were recorded only while working, so a project like
  gll_app_madison (13 apps) had none, and a task started from guesses about modules nobody had touched yet. The new command (called by hand) maps the
  modules of every app with one `ai-sdlc:scout` per app — a backend module, a frontend feature, a mobile feature; the same feature in two apps is two
  specs, `<app>-<feature>` — and the user approves the map. Then one new `ai-sdlc:surveyor` agent per module (session model, up to 5 in parallel, in the
  foreground) reads its code from the entry points to the data — validation, permissions, states, calculations, side effects, errors — and writes
  `ai-sdlc/specs/<module>.md` (`status: draft`, `source: survey`, every fact `[code path:line]`). Rule files still `empty` get init's rules scan first.
  The user's ground rules are built in: **the running code is the truth**; repo documents (requirements, user stories) are read only where the code is
  unclear and linked as `docs:`, never copied as facts; conflicts (code vs document, backend vs client, unclear intent) are asked in rounds of up to 4 —
  answers become `[user]` lines, "the code is wrong" a bug row in `queue.md`, "the document is outdated" a note in the spec (the document is not touched);
  **only `ai-sdlc/` is written**, and the command checks at the end that the project's `git status` is what it was. Arguments: `<module>` (one module,
  again if done — a pilot), `resume`, `map`. How-to in Vietnamese: `docs/survey.vi.md`.
- **`sdlc specs` knows survey placeholders and document pointers.** `specs new <module> <prefix>… --survey [--docs <path>…]` writes a placeholder
  (`status: empty` — daily work ignores it until researched — `source: survey`, `surveyed:` empty, `docs:`); `specs survey` lists every surveyed module
  as `todo` or `done <date>` with its paths and documents, which is how a broken-off survey resumes; `specs <paths>` prints a spec's `docs:` as "more
  context where the code is unclear — not the truth". The module template has a `docs:` line; `record-specs.md` and INTAKE say documents are context.
- Checks: `test-gate` +7 (the placeholder and its front matter, a recorded spec keeps its old fields, `specs survey` todo/done, daily work ignores a
  placeholder, `specs <paths>` with its documents) · `test-hooks` +1 (a spec is written on a protected branch too).

## 0.23.0 — 2026-11-19
The two checks agreed on 2026-11-12 from the same measurements (gate and review data of the plugin's projects), plus a test-hygiene line.
- **G5 proves RED: the branch's new and changed unit tests run against the merge-base code.** The gatekeeper caught 5 `[weak-test]` must-fix items by
  reading — tests that could not fail when the behavior broke, one of them a regression test that passed on the pre-fix code. At `--full`, after G5 is
  green for an app, the unit-test files the branch adds or changes with a test or an assertion among the added lines run in a throw-away merge-base
  worktree (the `run_at_base` G4/G5 already use) with the branch's own versions copied in. A file whose tests all pass there ⇒ `WARN G5 (<app>): … pass
  on <base> too — they cannot fail for this change` (a refactor or a test-only change says so; for a fix or a feature the gatekeeper makes it a
  `[weak-test]`); otherwise an OK line that is the machine's RED evidence. jest and vitest (`node_modules` linked); flutter once `APP_<id>_BASE_LINKS`
  links `.dart_tool` (a fresh worktree would run `pub get` otherwise); integration, e2e and `src/androidTest` files never. Remembered per merge base and
  test-file content; `APP_<id>_TEST_PROOF=off` skips an app.
- **G1 checks the lines a branch adds to its test files.** A focused test (`.only`, `fit`, `fdescribe`; unit, integration and e2e files) runs alone
  and silently drops every other test ⇒ FAIL with `file:line`. A skip put on a declared test (`it.skip('…'`, `test.todo('…'`, `xit`, `skip: true`,
  `@Ignore`/`@Disabled`, `XCTSkip`) ⇒ WARN for the reviewer (a known bug stays as `test.failing` with its id); a runtime skip with a condition
  (`test.skip(browserName === …)`) is fine. The trace tag stays behind `SDLC_TRACE_TAG`.
- **e2e tests already red on the base branch are recorded once, not waived on every branch: `sdlc e2e known-red "<why>"`.** In madison-workspace-tool
  e2e tests red on dev were waived or re-investigated on six branches in ten days (the board-filter spec on T-0024, T-0030 and crud-success-toasts;
  users.e2e on e2e-test-isolation and T-0034; the Backlog stall on crud-success-toasts and fe-unit-test-speed). After a run, the tests that failed again
  alone (Playwright: `spec › title`, position and duration left out) are kept in `ai-sdlc/.state/e2e-failed-<app>`; the user's yes to `known-red` (the
  Bash hook asks, `decisions.log` keeps it) moves them to `ai-sdlc/.state/e2e-known-red` with the base commit, the branch and the reason. A later run on
  any branch whose only failures are among them is `KNOWNRED`: G10 WARNs with the reason, the date and who last changed the spec, and the gate stays
  green; any other failing test fails as before. A known-red test seen passing (a ✓ line, or a passing run of its spec) is dropped. The run skill,
  verify, the gatekeeper and README describe it; `waive` stays for environment problems.
- Checks: `test-gate` +15 (G5 proof: a test failing on the base, one passing there, only those files run, the remembered result, `TEST_PROOF=off`; G1:
  `.only`, a static skip, a runtime skip left alone; known red: recorded, logged, status at once, a WARN and a green gate, still red in a later run,
  dropped once it passes, the list empty again) · `test-hooks` +1 (`e2e known-red` asks the user).

## 0.22.0 — 2026-11-19
Measured first, on the transcripts of three projects that use the plugin (madison-workspace-tool, toppen_flutter, ipc: 19 conversations of 20+ turns, 0.14–0.21).
- **A finished task in a long conversation leaves the user a `/clear` note.** About three quarters of a session's cost were cache reads, and 90 %
  of them (620M of 691M tokens) came from turns above 150k tokens of context: conversations carried up to 10 branches one after another; one
  conversation per branch would have cut the cache reads from 691M to 333M. When the work is committed and `sdlc ready` says yes, and the last
  turn held more than `SDLC_CLEAR_HINT` tokens (default 150000, `off` disables; read from the transcript), the Stop hook prints a `systemMessage`
  for the user — no model turn, nothing added to the context — once per conversation and commit. Above several repos: one finished, none with
  uncommitted code. The workflow's state is in `ai-sdlc/` and git, so the next conversation loses nothing.
- **After the gatekeeper's PASS, `review tier` measures only what changed since.** In madison-workspace-tool 43 of 99 reviews were re-reviews after
  a PASS; the 14 with a small delta all passed, and the 3 BLOCKs after a PASS had deltas of 110–3874 lines. The tier now takes the change since the
  branch's last gatekeeper PASS (`review-log`; test lines count, a rewritten test is news) with the same limits, risky paths and confirmed specs,
  FULL tasks included: a small follow-up is the agent's self-review of that delta (`sdlc diff --since-review`). After a BLOCK the tier always names
  the gatekeeper — it checks the fix, however small (a small whole diff could be self-reviewed after a BLOCK before). A PASS whose tree git no
  longer holds falls back to the whole-diff rule.
- **A re-review is a new gatekeeper spawned in the foreground, never SendMessage to an earlier one.** 28 re-reviews went through SendMessage, which
  returns at once: the main agent polled `review status` in 46 loops (about 55 minutes) and the Stop hook asked for a review while round 2 still
  ran. The run skill, `review tier` and the Stop reminder say so.
- **G1 trace tags are off by default (`SDLC_TRACE_TAG=off|warn|fail`).** A missing tag caused 16 of 67 red `gate --full` runs (about 100 s each,
  plus a fix turn), nothing else reads the tag, git log already ties a test to its change, tags piled up in shared test files
  (`// @pillar-scan @fix-catalogue-validity-date`), and a team's own `@UC…` tags could not pass it. `warn` reports, `fail` is the old rule;
  SessionStart tells the agent when it is on, and the run skill, the dev agent, the core checklist and the task/PR templates ask for the tag only
  then. `sdlc upgrade` notes the change; eval `basic` no longer checks for a tag.
- **G0 red stops the gate.** "Red ⇒ nothing below is trustworthy" was a printed hint while lint, typecheck, the suites and e2e still ran on the broken
  environment (7 measured runs). The gate now prints the summary after G0 and exits 1.
- **Source files a shell command writes are linted right after it.** About as many source edits went through Bash (some 317 python heredocs,
  `sed -i`, redirects) as through Edit/Write (353), and only the latter were linted at once; G3 was red in 11 runs. A new PostToolUse(Bash) hook
  lints the source files changed since the last check (`ai-sdlc/.state/lint-mark`: set at SessionStart, moved by both lint hooks, so an edited file
  is reported once) with each app's `{files}` linter — above several repos each with its own. `SDLC_HOOK_POSTLINT=off` switches both off. The run
  skill asks for Edit/Write on source files when possible.
- Checks: `test-gate` +11 (G0 stops the gate; G1 off, warn, fail; the delta tier: a small delta, its recorded self-review, a risky path, deltas adding
  up past 40 lines, a BLOCK; `upgrade`'s note) · `test-hooks` +15 (the Bash lint hook: nothing written, a source file, a non-source file, once per
  change, after an Edit, above several repos; the trace-tag line; the /clear note: short, long, once, uncommitted work, off) · `test-testdb`: the G11
  fixture gets a green G0 (its checks ran past a red G0 before) and now also checks the gate's exit.

## 0.21.1 — 2026-11-19
- **The Bash guard no longer denies a read-only command for a `|` inside quotes, nor a commit message or PR body that mentions `.env`.**
  Found in three projects' transcripts (0.14–0.21): `grep -nE "ERROR|PrismaClient" ai-sdlc/.state/e2e-up-backend.log` was denied — the
  splitter cut the line at the quoted `|` and judged `PrismaClient` as a command; commit messages and PR bodies passed as heredocs were judged
  line by line, so a body mentioning `.env` or `--no-verify` was denied. A line is now split only at separators outside quotes (`$(` and `` ` ``
  still start a command inside `"…"`; a newline always ends one and closes an open quote). A heredoc body is text for its command unless
  something that runs code reads it — `python3 - <<EOF`, `cat <<EOF | sh`, `psql`, `ssh` … (quoted words, such as a PR title saying "bash", do
  not count) — so secret and state reads inside scripts are still denied. Every rule (gate bypass, dependencies, k6 hosts, project denies)
  reads the same text.
- **Project denies (`SDLC_DENY_BASH`) skip a command line that only shows text.** A pattern names what must not run: `deploy\.sh` denied
  `grep … deploy.sh` and `cat deploy.sh | grep …` 7 times in one project. A line whose every command is `cat`, `grep`, `git log/show/diff`,
  `sed` without `-i` … is allowed; `bash deploy.sh`, `./deploy.sh` and `cat deploy.sh | bash` are still denied. The config template says so.
- **The gatekeeper's verdict is read from the report it hands back.** Claude Code 2.1.28x returns a subagent's report through a tool call
  (`SubagentHandback`) and the subagent then ends with a plain summary: in 125 of 125 gatekeeper verdicts in the transcripts the final text had
  no `VERDICT:` line, so the SubagentStop hook recorded nothing and only the gatekeeper's own `review mark` kept the record. The hook now falls
  back to the transcript and takes the last text or tool input holding a `VERDICT:` line.
- **The Stop reminders skip a conversation that changed no code.** They fired when the user asked about something else while unreviewed work
  from an earlier session sat in the tree ("I didn't edit any files in this session; the diff the hook sees is the T-0042 work that was already
  uncommitted"). SessionStart (`startup`, `/clear`) remembers a fingerprint of HEAD and the uncommitted changes outside docs and `ai-sdlc/`
  (`ai-sdlc/.state/session-<id>`, kept 7 days); Stop stays quiet while it is unchanged. A resumed or compacted conversation keeps its first
  mark; no mark (an older Claude Code, the SessionStart hook off) ⇒ the reminders work as before. README describes all four.
- Checks: `test-hooks` +22 (quoted separators, heredoc bodies with and without something that runs code, project denies on read-only and
  running lines, the handed-back verdict, a conversation with no code change, a compacted one that then changes code, one with no mark) —
  9 fail on 0.21.0, the other 13 guard behavior that held.

## 0.21.0 — 2026-11-18
- **Every e2e run can start on a fresh copy of the test DB: `SDLC_TESTDB_RESET=run` (PostgreSQL).** Until now the test DB kept whatever earlier
  runs left — a spec without a teardown, a run that died midway, a perf seed — and that data broke later runs (seen in a project: 2 000 perf-seeded
  tasks broke a Backlog spec for three weeks). With the key set, `e2e run` stops the server `e2e up` started on the test DB, runs the new
  `sdlc testdb reset <app>` and starts the server again, before the specs and again before failing specs run once more alone. `reset` copies the
  template `<test db>_tpl` (`APP_<id>_TESTDB_TEMPLATE_NAME`) over the test DB with `CREATE DATABASE … TEMPLATE` from the server's maintenance DB,
  in about a second: the template is built once (`migrate deploy` + `db seed` through its own URL and direct URL), then only gets the pending
  migrations; the copy is made as `<test db>_next` and swapped in, so a failed copy leaves the test DB as it was; the copy is analyzed so
  `testdb rows` counts it, and its count becomes the leak baseline. Anything still connected to the test DB (a server the user started, a DB
  client) ⇒ refused with the number of connections; `e2e run` then WARNs "the test DB was not reset, e2e runs on it as it is — <reason>", G10
  repeats it, and e2e runs. Other databases: `reset` says it needs PostgreSQL. By hand the Bash hook asks the user, as for `refresh`.
  `plan`, `sdlc doctor` and `sdlc upgrade` (a note for projects with a dedicated test DB) show the setting. Tried against PostgreSQL 16 +
  Prisma 6.19 with a Node server holding a Prisma connection: a row a run left behind is gone at the next run; data a migration inserted and the
  seed data stay; a pending migration reaches the template and the copy; a connected client is refused and nothing is dropped.
- **A server `e2e up` started is restarted once its app's code changed.** `up` returned "running" for any live server it had started, so a
  server that builds once (`tsc && node dist/main.js`) kept serving the code it started with: e2e could pass on an old backend. `up` now records
  a fingerprint of the app's files (tracked and untracked, `.gitignore` respected; its `TEST_RE`/`INT_RE`/`E2E_RE` files, `ai-sdlc/` and `*.md`
  left out) and restarts a server whose code changed; `e2e run` calls `up` for that too. A server that reloads by itself is left alone:
  `APP_<id>_START_RELOADS=yes|no`, by default read from the start command or the npm/pnpm/yarn script it runs (`--watch`, `--reload`, `nodemon`,
  `ts-node-dev`, `tsx watch`, `next dev`, `nuxt dev`, `ng serve`, `webpack serve`, `react-scripts start`, `runserver`, `vite`). A record from an
  older sdlc (no fingerprint) restarts once. A restart is not logged again as "started the servers for e2e".
- **`sdlc testdb refresh` works when an agent runs it on PostgreSQL.** Prisma 6.15+ refuses `prisma migrate reset` to an AI agent (it wants
  the user's consent text in an env var), so refresh failed after the user's yes in the hook's prompt. On PostgreSQL refresh now drops the test DB
  from the maintenance DB and lets the migrations create it again (refused while anything is connected: `sdlc e2e down` first), and drops the
  template so the next reset builds it from the current migrations and seed. Other databases keep `migrate reset`.
- `testdb.sh` masks the template URLs and replaces the longest URL first (a dev URL can be the start of the test URL); `migrate` and the
  template share `migrate_pending`. Checklist `e2e-specs`: a reset before each run does not replace a teardown (the specs of one run share the DB).
  README, `docs/test-db.vi.md`, the testdb skill, init's e2e step, `verify.md` and the config template describe both.
- Checks: `test-testdb` +49 (restart on changed code, not for test files, docs or watch mode, an old record, `e2e run`; reset builds, copies,
  migrates the template, refuses a connected DB, a bad template name, `--int`, an unreachable server and sqlite; `e2e run` resets around the
  server, a restart for changed code still migrates, a failed reset WARNs and G10 repeats it; refresh drops the DB itself and the template;
  directUrl) — 31 fail on 0.20.2, the other 18 guard behavior that held; `test-hooks` +1 (`testdb reset` asks).

## 0.20.2 — 2026-11-17
- **`/ai-sdlc:init` detects every app of a monorepo that holds a Flutter workspace.** `skills/init/scripts/detect.sh` looped over the
  Flutter dirs with the same variable as the main loop, so once any `pubspec.yaml` existed, every app after it took the last Flutter dir's
  name: a repo with `backend/` (NestJS), `frontend/` (Vue) and a melos workspace `mobile/` printed a single
  `app: ./mobile/shared kind=scripts-only` line. Each app now keeps its own dir. The script also exited 1 on any repo without `ai-sdlc/`
  (its last line was `[ -d ai-sdlc ] && …`); it exits 0. New checks in `tools/test-gate.sh`.

## 0.20.1 — 2026-11-12
- **`sdlc report` counts checks only where a runner actually runs.** On 0.20.0 any Bash command that mentioned a runner was a check: a heredoc
  writing a `.spec.ts` file (`cat >> a.spec.ts <<'EOF' … jest …`), `python3 - <<'EOF'` edits of a test file, `cat vitest.config.ts`,
  `grep -E "jest|vitest"`. Those counted as test runs and, being "checks", did not reset the since-last-write state, so on a real session
  REPEATS read 36 where 13 were re-runs. Now heredoc bodies are dropped, quoted text is ignored, and a command is a check only where
  a runner (after `cd …&&`, env assignments, `npx`/`bash`/`python3 -m`/`timeout`, a path such as `./gradlew` or `ai-sdlc/bin/sdlc`) starts a
  segment. A write before the run in the same command (`sed -i … && npx vitest run …`) makes it a fresh run; a write after it resets
  for the next one; `> /dev/null` is not a write. Two runs that differ only in the filter on their output (`| grep "✓|✕"` vs
  `| grep Expected`, quoted pipes included; `sed`, `awk`, `sort`, `uniq` added to the filters) are the same command. Examples drop a
  leading `cd <dir> &&`. New `tools/test-report.py` (CI step) checks the counting.

## 0.20.0 — 2026-11-09
- **G12 TEST SPEED times Flutter and Gradle (Android/JVM) tests, and any runner that writes JUnit XML.** On 0.19 a mobile app got
  `SKIP G12 (<app>): no duration report for flutter|exit`: only vitest/jest had a default and `APP_<id>_TEST_TIMED` had to write jest-style JSON.
  G12 now reads three report formats, named by the new `APP_<id>_TEST_TIMED_FORMAT`: `jest-json` (as before), `flutter-json` (the `flutter test` /
  `dart test` JSON event stream: ms per test = `testDone.time − testStart.time`; hidden tests — `loading <file>`, setUpAll/tearDownAll — and skipped
  tests do not count; `suite.path` absolute or relative maps to the repo file) and `junit-xml` (`{out}` is a directory the command fills with JUnit
  XML files, one or many; `<testcase time>` in seconds; skipped tests do not count; a testcase maps to its file by `file`, else by `classname` with
  `$Inner` stripped, else to the changed file that declares `class <Simple>` — a Kotlin file named apart from its class). Without the key the format
  follows the command: flutter/dart test ⇒ flutter-json, gradlew ⇒ junit-xml, anything else ⇒ jest-json (0.19 configs read as before); a value G12
  cannot read WARNs and measures nothing.
- **New defaults.** Flutter (`TEST_PARSER=flutter`, or a `TEST` running `flutter test`, same launcher — `fvm flutter test` stays `fvm`):
  `flutter test --concurrency=1 --file-reporter json:{out} {files}`. Gradle (a `TEST` running gradlew with a test task, e.g.
  `./gradlew :app:testStagingDebugUnitTest -q --console=plain`, `TEST_PARSER` usually `exit`): that task once, `clean<Task>` first so it really runs,
  with `{gradle-tests}` = one `--tests <class>` per changed file — the class from the path after `src/test/java|kotlin/` (Kotlin: the classes the file
  declares) — then G12 collects the `TEST-*.xml` this run wrote under `<module>/build/test-results/<task>/`. A file in a module a project-qualified task
  does not run is named "not timed"; a filter Gradle finds no test for says so. The line says how Gradle ran the classes: one after another in one test
  JVM, or "the build sets maxParallelForks: classes may run in parallel". Instrumented tests (`src/androidTest`) are never timed, whatever `E2E_RE` says.
  iOS/XCTest has no default: `APP_<id>_TEST_TIMED` + `TEST_TIMED_FORMAT=junit-xml` works with any tool writing JUnit XML (e.g. `xcbeautify --report
  junit --report-path {out}`); the skip line names that route.
- The WARN/FAIL hint names where each stack loses time (Flutter: `pumpAndSettle` over long animations, real-time waits, and the first `testWidgets`
  of a file carrying the binding warm-up, ~0.2–0.4 s locally; JUnit: `Thread.sleep`/polling, heavy fixtures). Measured on two projects before release:
  a Flutter app's 16 test files average 3–218 ms/test (the slowest files are widget files with 2–3 tests whose first test pays the warm-up); an
  Android app's 6 JUnit files average 0–2 ms/test.
- `gate/speed.sh` holds what G12 times and how it reads the report, shared by the gate, `sdlc doctor` (its `speed:` line names each app's budget and
  format, or "not timed") and `sdlc upgrade` (0.20 note: a flutter or Gradle app is now timed by itself — nothing to add; an app it still cannot time
  gets `TEST_TIMED` + `TEST_TIMED_FORMAT`). Config template, init, `verify.md` and README describe the formats and defaults.
- Checks: `test-gate` +29 (flutter-json: hidden loading/setUpAll and skipped tests ignored, a test named "loading …" counted, absolute and relative
  suite paths, WARN / new-file FAIL / OK, the `fvm` launcher; Gradle default: the task cleaned and one `--tests` per file, seconds → ms, inner class,
  Kotlin file named apart from its class, another module not timed, `src/androidTest` excluded, no test found, maxParallelForks; junit-xml through
  `TEST_TIMED`: several XML files in a directory, inner class, declaration fallback; TEST_TIMED without a format, unknown format WARN; doctor's format
  per app; upgrade's 0.20 notes).

## 0.19.1 — 2026-11-09
- **A one-off `testdb run` no longer hides the server running on the test DB.** In a project on 0.19.0, `sdlc testdb run backend -- node script.js`
  (a script inspecting the test DB) wrote its own pid to `testdb-run.<app>` before it ran, as every e2e `testdb run` did. Once the script ended that
  record pointed at a dead pid, and `testdb check --ready` (so `e2e check`, `e2e run` and G10) said NOTREADY "backend: not running on the test DB" while
  `e2e up` said the backend it had started was running; only `e2e down && e2e up` cleared it. Now `run` records only a server: the app's start command
  (`APP_<app>_START`, or the npm script `create` names — the documented `testdb run <app> -- npm run start:dev`, arguments after it allowed) or any
  command given the new `--server` flag, which `e2e up` passes. Any other command is a one-off and leaves the record alone. Chosen over "never replace a
  live record": that one would still record a one-off started when no server runs (`check` then calls a script a server while it lasts) and would skip
  a server started while a long one-off still ran. A server started by hand with another command needs `--server`; `check`'s NOTREADY line says so.
- **`testdb check` trusts `e2e up`'s own record.** When the `testdb-run` record is missing or dead but the pid in `e2e-up.<app>` is alive and its log
  (`e2e-up-<app>.log`) opens with `testdb run`'s line for that app, the app is "running on the test DB (pid N, started by sdlc e2e up)". A record left
  dead by 0.19.0 no longer needs `e2e down && e2e up`; a process in that record that was not started through `testdb run` does not count.
- README › Test database, `docs/test-db.vi.md` and the `sdlc` / `testdb.sh` usage say which `testdb run` counts as the server and how to run a one-off
  command.
- Checks: `test-testdb` +13 (a one-off is never recorded, alone or next to a server started with the start command or by `e2e up`; `check --ready` and
  `e2e check` stay ready after it; the start command and `--server` are recorded; a dead record next to `e2e up`'s test-DB server is running; a dead
  record with no server, or `e2e up`'s process not on the test DB, is not) — 9 fail on 0.19.0, the other 4 guard behavior that held.

## 0.19.0 — 2026-11-09
- **G12 TEST SPEED: slow test files are measured, not discovered on CI.** In a project, rendered-component tests took ~2 s per test on CI; a profile put
  33–74 % of each file in accessible-name queries over the whole rendered tree and up to 34 % in real 250/300 ms debounce waits. Nothing in the workflow
  looked at test runtime (SDLC_SUITE_BUDGET only picks whole vs related suites). Now, at `--full` and after G5 is green for the app, the unit-test files the
  branch adds or changes (its `TEST_RE`, without `INT_RE` / `E2E_RE` files) run once more, one file at a time, with a JSON duration report — vitest
  `--no-file-parallelism --reporter=json`, jest `--runInBand --json`, or `APP_<id>_TEST_TIMED` (`{files}`, `{out}`: a jest-style report) for any runner;
  others are skipped and say so. A file whose average per test is above `APP_<id>_TEST_SLOW_MS` (default 300 ms; `off` disables) WARNs; a file new on the
  branch above twice that fails. Each line names the file, its average, the test count and the three slowest tests, and says it is a local serial
  measurement (CI is usually several times slower). Identical code, config and file set ⇒ the remembered result, WARN lines included (a FAIL is never
  remembered; `--no-cache` measures again); `--fast`/`--prepush` skip it. `sdlc doctor` shows the budget per app.
- **The build loop gets a FAST step** (`tdd-loop.md`: after GREEN, read the file's runtime; above the budget, fix the expensive part before EDGE copies it);
  `test-layers.md` says to pick the cheapest layer that proves the AC (pure ms · rendered ~100–500 ms · e2e seconds) and to move coverage only to a layer
  that is reliable; the `core` checklist has should-fix items for real-time waits, expensive queries polled in waits, and files over the G12 budget; the
  gatekeeper knows how to weigh G12 WARN/FAIL.
- **G10: a branch that changes only unit-test files needs no e2e.** A tests-only branch (8 vitest files) had its e2e fail and was waived. Unit-test files
  (an app's `TEST_RE`, not `E2E_RE` / `E2E_ALL_RE`) change no app under test: e2e is NA — "only unit-test files changed … the app under test is the same as
  on <base>" — in `status`, `plan`, `run` and the G10 line.
- **G10: shared e2e setup runs the whole suite — `APP_<id>_E2E_ALL_RE`.** A change to an e2e fixture or global setup matched no spec ("specs: none
  cover these files"), so G10 ran nothing although every spec depends on it. A changed file matching the regex (spec files excluded) runs the app's whole
  suite, and `e2e plan` says why. Default for Playwright: its `playwright.config.*` and the folder of its `globalSetup`/`globalTeardown` (read from the
  config); other runners have none — `sdlc upgrade` names them. `checklists-for-diff` adds `e2e-specs` for such files.
- **G10: a failing spec runs once more alone — a diagnosis, never a silent retry.** The tests-only branch above failed e2e because a perf run had left
  2 000 rows in the project's active sprint of the shared test DB. When a run fails and the runner names the failing spec files (Playwright's summary or
  `✘` lines; `APP_<id>_E2E_PARSER=playwright|none`, default from the command), those files run once more with the same command. One that passes then is
  recorded `FLAKY` and G10 WARNs "failed in the full run, passed alone — specs likely share data or depend on order; fix its isolation (checklist
  e2e-specs)" — never a plain PASS (a run that held only those files reports a flake instead); one that fails again fails G10 as before. Runners
  whose output names no spec keep today's behavior.
- **Test DB leaks are reported: `sdlc testdb rows <app>`.** `create`/`refresh` record the test DB's row count (postgres, through the app's own
  `@prisma/client` with the test env file loaded as `testdb run` does, refused for any other DB); `testdb rows`, `testdb check` and the end of every
  `e2e run` WARN when it holds more than max(3×, +5 000) of that: "the test DB has grown from X to Y rows — specs or perf seeds leave data behind; find
  them, then `sdlc testdb refresh <app>`". G10 repeats it when the gate ran e2e. A DB it cannot count ⇒ nothing is said, nothing blocks; e2e's readiness
  probe (`testdb check --ready`) never counts.
- **A stale test env file says how to fix it.** `migrate`/`refresh` refused with "points at another database" only, and `e2e up` showed only that last
  line. The refusal now adds that the file was written for another URL than `<VAR>` in `<env file>` gives now ⇒ `sdlc testdb create <app>[ --int]`
  rewrites it (keeps the data; then `testdb refresh` for a clean DB); `e2e up` and G11 show the whole refusal. A seed that fails on an existing DB no
  longer claims the DB is empty.
- **Checklists and perf:** `e2e-specs` BLOCKs specs whose created data is not removed by a teardown that runs on failure and checks its responses,
  specs that change shared fixture data other specs read (the active sprint, the fixture user), and bulk data in a shared container; a FLAKY spec the
  diff wrote ⇒ BLOCK. `/ai-sdlc:perf`: seeded data never stays where e2e or other tests read it (a shared test DB counts) — its own container, or a
  cleanup script next to the seed script run when the perf work ends, reported in the module file.
- Config template, init (`SKILL.md`, `e2e-setup.md`), testdb skill, `verify.md`, README and `sdlc upgrade` document `APP_<id>_TEST_SLOW_MS`,
  `_TEST_TIMED`, `_E2E_ALL_RE`, `_E2E_PARSER` and `testdb rows`.
- Checks: `test-gate` +45 (G12 OK / WARN with its numbers / cached WARN / new-file FAIL never cached / new file under 2× WARN / budget / off / `--fast` /
  runner without a report / `TEST_TIMED` / jest / G5 red; G10 unit-test-only NA, shared setup ⇒ whole suite (Playwright default and the key), FLAKY
  WARN, failing again ⇒ FAIL, mixed, a lone spec's flake, no parser ⇒ no second run, setup files are no unit tests; upgrade notes) — 37 fail on 0.18.0,
  the other 8 guard behavior that held; `test-testdb` +15 (refusal hint, `e2e up` shows it, row count recorded on the test DB only, WARN past the limit
  in `check`/`rows`/`e2e run`/the gate's G10, silent when it cannot count or the env file points elsewhere, readiness probe does not count) — 9 fail on 0.18.0.

## 0.18.0 — 2026-11-06
- **Integration tests are a layer of their own: G11.** The workflow knew unit tests (G5, collaborators faked) and UI e2e (G10) only. A server app's
  boundary — which routes carry a guard, where the guard reads the tenant/project id, validation pipes, multi-table writes — was covered by unit tests
  with mocked guards and ORM, which cannot fail when that wiring breaks (seen in a project: a permission guard with 14 green unit tests while one route had
  no guard and the guard trusted a client-sent project id). Init recorded a framework's `/health` sample as "API e2e, not part of the gate", and nothing
  asked for more. Now, per app: `APP_<id>_INT` (the suite, `{tests}` = given specs), `_INT_RE`, `_INT_REQUIRED_RE` (boundary files), `_INT_DB=testdb`,
  `_INT_PARSER`. G11 WARNs at `--prepush`/`--full` when a boundary file changes without an integration spec — the reviewer decides — and at `--full`
  runs the whole suite on the app's integration DB, judging failures against the merge base like G5 (`base_test_sigs` takes the suite's command).
  G1 tags integration specs; G5 never hands them to the unit runner.
- **When a change needs which layer: `skills/run/references/test-layers.md`** (I1–I7: routes, guards/permissions, visibility, validation, multi-table
  writes and non-trivial queries, HTTP/DB-boundary bug fixes, schema constraints). INTAKE maps each AC to a test *and its layer*; RED starts a boundary
  change with its integration spec; the dev agent gets the layer in its context pack. New checklist `integration-specs` (real service and DB, own data and
  cleanup, refused cases, DB state for writes, same boot as production) — `checklists-for-diff` adds it for integration specs and boundary files; the
  NestJS checklist BLOCKs a guard/route change with unit tests only (`[weak-test]`); the gatekeeper's G11 WARN rule says how to judge it.
- **`sdlc testdb … --int`: the integration-test DB**, apart from e2e so the two never share rows: `<dev db>_int` (`APP_<id>_INT_TESTDB_NAME`) in
  `<dir>/.env.int`; `create --int` writes `APP_<id>_INT_DB=testdb` and no e2e setting; `run --int` is not recorded as an e2e server; `run --dir <d>`
  runs the command in another folder (G11 uses it for the merge-base worktree).
- **`sdlc testdb migrate <app> [--int]` applies only pending migrations** (`prisma migrate status`, then `migrate deploy` only when something is
  pending; never wipes; refuses an env file that points at another database). G11 runs it before the suite; `e2e up` before it starts a test-DB server —
  before, the e2e DB was migrated only at `create` and fell behind every migration pulled since.
- **Init sets up the layer or names the gap:** `skills/init/references/integration-setup.md`; `rules-scan` and the `testing.md` template no longer let a
  framework sample count as a layer. Config template documents the `INT` keys. README, `docs/test-db.vi.md`, the testdb skill and the refresh prompt say so.
- Checks: `test-gate` +11 (G11 coverage WARN, OK with a spec, base failure WARN with owner — also when G3/G4/G5 come from the cache (the failing-test helpers now live outside the cached block), new failure FAIL and named, not in `--fast`; G1 tags integration
  specs; G5 leaves them to G11; `checklists-for-diff` adds `integration-specs`) — 8 fail on 0.17.0, the other 3 guard behavior that already held;
  `test-testdb` +29 (`plan/create/run/migrate --int`, `run --dir`, pending vs nothing pending, refusals; G11 on the integration DB in the working tree and the
  merge-base worktree, green, DB missing) — 23 fail on 0.17.0. Evals: manual scenarios E25–E27.

## 0.17.0 — 2026-11-04
- **The first baseline is measured by the tools: `sdlc baseline init`.** Init's step 7 told the agent to write `ai-sdlc/baseline.env`, which the Edit guard
  denies — so the step was blocked, or (an older plugin above several repos) slipped past the guard with numbers the agent typed in.
  `baseline init [--accept] [app …]` runs each app's TYPECHECK and whole TEST suite with the gate's own commands and counters (now shared: `gate/measure.sh`),
  times the suites for G5's `SDLC_SUITE_BUDGET` and writes only the keys the file lacks: a clean result (0 errors, 0 failing, the passed count as floor) at once,
  existing debt only with `--accept` — the user's call (the Bash hook asks), logged in `decisions.log`. Keys already there never change; G0 red ⇒ nothing is
  measured or written; the first error lines are printed, so a failure the environment causes (a missing git-ignored config file) is fixed, not recorded.
  `sdlc baseline show` lists the keys; `doctor` names the missing ones. The init skill, `verify.md`, the README and the guards' messages say so.
- **G4: `--update-baseline` sets a missing typecheck baseline only at 0.** Above 0 it wrote the debt without anyone's OK; it now names `baseline init`
  (`--accept`) — or the user's `--reset-baseline` sets it.
- **G3 reads compiler-style linters.** `lint_err_count` knew only eslint, so SwiftLint's `path:line:col: error:` rows counted 0: with `LINT_STDIN` set every
  SwiftLint error passed as "already at the base", without it every touched file with an error failed as "cannot compare". It now also counts
  `path:line[:col]: error:` (SwiftLint, swiftc, clang, gcc; `<nopath>:` from stdin) and `error •` (dart/flutter analyze); the stdin command is derived for
  SwiftLint (`--use-stdin`, same binary and options) as for eslint; a linter that fails with no error line G3 can count fails G3 instead of passing as clean.
- **G8 (android pack) for an app at the repo root.** With `APP_<id>_DIR="."` the default schema regex was `^./.*/schemas/…`, which never matches a
  repo-relative `app/schemas/…`: edits to released Room schemas passed silently. The prefix is dropped for `.`; `<app>/schemas/` directly also counts.
- Checks: `test-gate` +24 (G8 at the root · G3 SwiftLint at the base / added / new file / unreadable output · baseline init clean, kept, debt, `--accept`, show,
  G0 red · G4 missing baseline · doctor) — each fix's checks fail on 0.16.0; `test-hooks` +4 (`baseline init` allowed, `--accept` asks).

## 0.16.0 — 2026-11-04
- **A session can sit above several repos** (an Android and an iOS repo side by side, the folder itself no repo). Before, every hook took its project
  from the session's folder: opened there, it found none and every edit into either repo skipped the protected-branch, rules-read, dependency,
  baseline and immutable-file checks, the post-edit lint and the Stop reminders; opened inside one repo, edits into the other were skipped the same way.
  - Edit/Write and the post-edit lint take the project from the edited file's path; shell writes (`>`, `tee`, `cp`, `sed -i`…) from each target's,
    `../other-repo/…` included (it used to be judged by the session's repo).
  - Checking another repo no longer carries the first repo's settings along: `retarget` forgets the variables the loaded config set (the
    environment's stay), and a shell write into a second repo is judged in a subshell.
  - From the parent folder: SessionStart lists the projects with their branches (protected ones marked) and says how to work there; Stop checks every
    repo and names the one with unfinished work, with commands as `cd <repo> && bash ai-sdlc/bin/sdlc …`; PreCompact snapshots each repo and SessionStart
    shows them after a compaction; workflow state of the repos below stays the `sdlc` tools'.
  - The gatekeeper writes `Project: <folder>` under its `VERDICT:` when its prompt names one; the SubagentStop hook records the verdict for that repo
    (no such line above several repos ⇒ nothing is guessed; the gatekeeper's own `review mark` stays the record).
  - Router: a change belongs to one project — run its tools from inside it, name the folder in every agent prompt, finish one project's pipeline before
    the next; a change both sides need = one run per project with the same ACs. `dev`/`fixer` run their commands inside the folder they are given;
    `init` opened in such a folder sets up the repos the user picks, one at a time.
- `test-hooks`: 19 checks on a folder holding two repos (edits, shell writes, `../` paths, config isolation, lint, SessionStart, Stop, PreCompact, verdict).
- Guide in Vietnamese: `docs/multi-repo.vi.md`.

## 0.15.2 — 2026-10-29
- **Release rule in the repo, checked by CI.** `CLAUDE.md` holds the steps for every change: a branch, never `main` · a version bump in both manifests ·
  a `CHANGELOG.md` section for it · every local check · a PR · all CI green (push and pull_request runs) · rebase-merge · confirm the release.
  A new `version` job in `checks` refuses a PR whose version did not go up (compared as numbers against the base), whose `plugin.json` and
  `marketplace.json` disagree, or whose `CHANGELOG.md` does not start with `## <version> — <date>` (`tools/check-version.sh`, tested by `tools/test-release.sh`).
- **A GitHub release per version.** `version-branch` now also creates `v<x.y.z>` on `version/<x.y.z>`, with that version's CHANGELOG section as notes
  (once per version; a failed run is safe to re-run).
- **`docs/update.vi.md`** — getting a new version into projects that already run the plugin: by hand (core `git pull` on `main`, marketplace update,
  `plugin update --scope local` per project, `doctor` to check), or from GitHub with auto-update, where core and plugin come from the same released clone.

## 0.15.1 — 2026-10-29
- **`sdlc doctor` shows both versions.** The scripts run from `SDLC_CORE`, while Claude Code loads skills, agents and hooks from the plugin it installed —
  and the two drift (a core pulled to 0.15.0 next to a project still on plugin 0.14.2). The first lines are now `core: <path> · <version> (<commit>)` and
  `plugin: <id> <version> (<scope>)` — the install for this project, else a user-wide one, read from Claude Code's plugin list (`CLAUDE_CONFIG_DIR` honoured).
  When they differ the line says which side is behind and the command that fixes it (`claude plugin marketplace update … && claude plugin update … --scope …`,
  or `git -C <core> pull`); not installed for this project ⇒ the install command. Checks: `test-gate` covers same, older, newer, user-wide, other project, no list.
- `docs/upgrade.vi.md`: `plugin update` takes the install's `--scope`; check the result with `doctor`.

## 0.15.0 — 2026-10-28
- G2: the `sk-` key pattern needs a non-alphanumeric character before it, so identifiers such as `"task-list-visible-columns"` are no longer
  reported as secrets. Real `sk-…`, `sk-ant-…` and `sk-proj-…` keys still match (the separate `sk-ant-` branch was redundant and is gone).
- **`CLAUDE_CODE_SUBAGENT_MODEL` now reaches `dev`, `gatekeeper` and `fixer`.** Their `model: inherit` outranked the variable (Claude Code resolves a
  subagent's model as: spawn parameter → frontmatter → the variable → session model), so the README's "pick cost with `CLAUDE_CODE_SUBAGENT_MODEL`" never
  worked. The line is gone; unset, they still run on the session model. The router tells the agent never to pass a `model` when spawning them.
- **init's code scan goes through `scout`:** one per app, in parallel, returning facts with paths and `n/m` counts (new *code scan* mode); the main agent
  still writes the rules and decides majority vs conflict, and reads a file itself only when a digest is unclear or decides a rule alone.
- A long e2e failure log goes to `scout` too (`verify.md`). The router says when a scout is not worth it: short output, or text already in context.

## 0.14.2 — 2026-10-20
- **`testdb` overrides Prisma's `directUrl` too.** The Prisma CLI (migrate, reset, db push) connects through `directUrl` when the datasource has one;
  `testdb create` set only the `url` variable, so its `migrate deploy` ran against the **dev** DB and the test DB was never created (and `refresh`
  would have reset the dev DB). `create`, `refresh` and `plan` now set, check and write both variables; the test env file carries both;
  `safe_target` checks the direct URL's host and name as well; a declared but undefined direct variable points at the test URL, never left unset.
- `testdb create` keeps an `SDLC_E2E_NOTE` the project already wrote instead of overwriting it.

## 0.14.1 — 2026-10-20
- `SDLC_SUITE_BUDGET` is said to be what it is: the time under which G5 runs a suite whole **by itself**, not a limit. A related-tests G5 line now ends
  with "--all-tests when this change needs it"; `verify.md` tells the agent to run the whole suite however long it takes when the change needs it (logged;
  long runs with the maximum Bash timeout or in the background). `doctor`, the config template and the README say the same.
- README: `SDLC_HOOK_REVIEWMARK` was missing from the hook switches.

## 0.14.0 — 2026-10-20
Tests and review measured once, on the code that leaves the machine; nothing in the flow depends on the agent remembering a step.
- **G5 sizes itself by the suite's measured time.** The gate times every whole-suite run per app (`ai-sdlc/.state/suite-time-<app>`). A suite within
  `SDLC_SUITE_BUDGET` (seconds, default 300) runs whole at every `gate --full`; a suite never timed runs whole once, to be timed. A slower suite runs the
  related tests as before — and still the whole suite with `--all-tests`, a `TEST_ALL_RE` file, a deleted source file, or (new) a confirmed spec covering the
  change. The G5 line says which and why (`related tests — whole suite 540s > budget 300s`). `SDLC_SUITE_BUDGET=off` keeps the 0.13 behaviour.
  `/ai-sdlc:learn` adds a path to `TEST_ALL_RE` after a regression a related run missed. First `gate --full` after upgrading runs each touched suite whole once.
- **`sdlc ready [--head|--push]`** — may this code be pushed or go to a PR: a green `gate --full` (G10 e2e included) and a review on exactly this code; a FULL
  task also needs whole suites. Reads state, runs nothing. `--head` also accepts the committed tree (what a push sends) when later edits sit uncommitted.
  The **pre-push hook** now runs `sdlc ready --push` (docs-only pushes get `gate --prepush`); `bb create-pr` refuses unless `ready --head` says yes.
  Humans can still push work in progress with `SKIP_SDLC_GATE=1`; agents cannot. Re-install the hook: `sdlc install-git-hooks` (`doctor` and `upgrade` name an old one).
- **Review findings sorted by what has to happen**, not by a felt severity: **must-fix** (BLOCK) with a consequence label — `[wrong-behavior]` `[security]`
  `[data-loss]` `[broken-contract]` `[weak-test]` —, **should-fix** (small, inside the diff's lines; fixed in the same round as the must-fix items, never a round
  of its own) and **note**. A finding that fits a must-fix label cannot be moved down ("AC not confirmed" was how a boundary bug slipped to MEDIUM in 0.8.2-pre).
  Bot comments map CRITICAL/HIGH → must-fix, MEDIUM → should-fix in the diff's lines, LOW → note (`fixer`, `pr-fix`).
- **Review limit:** `sdlc review mark` counts gatekeeper BLOCKs per branch (`ai-sdlc/.state/review-log`; the gatekeeper's own mark and the SubagentStop hook's
  count once). At `SDLC_REVIEW_MAX_ROUNDS` (3) the agent stops with `NEEDS_HUMAN review-limit`, the open items and the options. `review status` shows the rounds.
- **Status card** at every stop or finish: tests (which scope and why), review (verdict, round, counts per group), e2e, decisions, open items, what is needed
  from the user, then `SDLC_RESULT` with a fixed `NEEDS_HUMAN` reason (`review-limit`, `decision`, `e2e-not-ready`, `gate-red`, `confirm`). PR descriptions get a Review section.
- `sdlc status` shows each app's test scope (suite time vs budget) and `ready`; `doctor` shows the budget, the round limit and an outdated pre-push hook.
- Fix: a cached `gate --full` remembered the rank it was asked for, not the rank of the pass it reused.
- Checks: `test-gate` covers the budget (unmeasured, within, over, confirmed spec, off), the remembered rank, `ready` (no change, no gate, no review, BLOCK,
  PASS, edits after review, `--head`, FULL task), the round limit, the pre-push hook, `doctor` and `upgrade`. Eval `review_bug` accepts the new labels.

## 0.13.0 — 2026-10-19
Less spent per task where the money bought nothing (measured cost of the workflow: ≈ 3× a plain run on small tasks, the gatekeeper ≈ 25 % of it).
- **Review by risk.** `sdlc review tier` decides mechanically who reviews a diff: a small, low-risk one (≤ `SDLC_SELF_REVIEW_MAX_LINES` = 40 changed source lines
  in ≤ `SDLC_SELF_REVIEW_MAX_FILES` = 2 files, tests excluded; no path matching `SDLC_REVIEW_RISK_RE` — auth, roles, secrets, sessions, payments, migrations,
  dependency manifests; no confirmed spec covering it; no FULL task) gets the agent's own review against the new `self-review` checklist, recorded with
  `sdlc review self "<what you checked>"` — refused unless the tier says self and a green `gate --full` measured exactly this code (the gate now keeps that tree);
  logged in `ai-sdlc/decisions.log`; the Stop hook accepts it. Everything else, and every FULL task, still gets the gatekeeper. `SDLC_SELF_REVIEW=off` restores
  the old behaviour; agents cannot move the thresholds on a command line (Bash guard). `/ai-sdlc:review` always runs the gatekeeper.
- **RECORD only when there is something to keep:** a rule the user stated or product behavior the task added or changed. It skips only a closed list —
  refactors, fixes that restore stated behavior, styling, config and test-only changes — and says which ("nothing to record: refactor"); no spec covering the
  paths yet is not a reason to skip (`sdlc specs new`). The self-review checklist checks it, as the gatekeeper does.
- **EDGE tests for branches with business meaning** (the request's boundaries, empty/missing input, permission, upstream failure), not one test per technical `if`.
- Fix: `review tier` and G5's "no tests found" check piped into `grep -q` under `pipefail`; grep quitting early could SIGPIPE the writer and read a
  match as a miss (seen on macOS CI). Both now capture or count instead.
- Evals: `basic` accepts a recorded self-review; `bench.py` counts self-reviews and runs that recorded a spec. Checks: `test-gate` covers the tier rules and `review self`; `test-hooks` the
  threshold guard.

## 0.12.0 — 2026-10-19
Fewer stops for the user: nothing in the flow asks them to type a command any more, and every decision taken along the way is logged.
- **One click instead of a command.** `sdlc e2e waive`, `sdlc rules|specs confirm`, `gate --reset-baseline`, `sdlc testdb refresh`, `git reset --hard`,
  `git checkout|restore .`, `git clean -f`, `git stash drop|clear`, `prisma migrate reset`, `prisma db push --force-reset|--accept-data-loss` and DROP/TRUNCATE
  were denied to agents ("ask the user to run it"); the Bash hook now answers `ask`, so Claude Code shows the user a yes/no prompt and the agent runs the command.
  Asks are decided after every deny rule (one command line cannot hide a denied part behind an asked one — this also fixes the dependency ask, which used to
  end the guard early). `SDLC_ASK_MODE=deny` (or the older `SDLC_DEPS_MODE=deny`) turns them into denials for non-interactive runs.
- **Decision log** `ai-sdlc/decisions.log` + `sdlc log`: the `sdlc` commands above log themselves (who, what, why, branch); the agent logs what it decided alone
  with `sdlc log agent "<what>" "<why>"` and what the user decided in chat with `sdlc log user …`; `sdlc status` shows the count; the hand-off lists them.
- **The agent starts the e2e servers:** `sdlc e2e up|down` with `APP_<id>_START` / `_START_URL` and `SDLC_E2E_START=agent` — `e2e run` (so `gate --full --e2e`)
  brings up what is down first, test-DB apps through `testdb run`, waits for the URLs, logs it; a dev server holding a test-DB app's port is named, not killed;
  a waived branch starts nothing. `testdb create` writes `APP_<app>_START` and `SDLC_E2E_START=agent`.
- **Decided by the agent, then told** (were questions): the level when unsure; code vs stale docs (code wins); new code follows a confirmed rule that old code breaks
  (the old code is a follow-up). Router: a *Who decides* table (user in chat · user one click · agent then tells · nobody).
- **`sdlc upgrade [--apply]`** brings an older project's config up to date: proposes `TEST_SCOPED`, `TEST_ALL_RE`, `TEST_FILES` (0.10), `START`, `START_URL`,
  `SDLC_E2E_START` (0.12) from the config and each app's `package.json`, never changes an existing line; points to `/ai-sdlc:testdb` for the database.
  Guide (Vietnamese): `docs/upgrade.vi.md`. `e2e up` also waits until every e2e app is ready, so a server without a `START_URL` is covered.
- Checks: hook tests for every ask, compound lines and non-interactive mode; `tools/test-testdb.sh` covers `e2e up/down`, auto-start, waiver and the log;
  `tools/test-gate.sh` covers `upgrade`.

## 0.11.0 — 2026-10-19
- **`sdlc testdb` — e2e on its own database** (`gate/testdb.sh`, Prisma apps: postgresql, mysql, sqlite, sqlserver, cockroachdb). `plan` shows where the URL comes
  from and the test DB it would create (`<dev db>_e2e`), masked; `create <app> [name]` creates and migrates it with `prisma migrate deploy` (or `db push`) against
  the test URL, seeds it with `prisma db seed`, writes `<dir>/.env.e2e` (mode 600, kept out of git) and `SDLC_E2E_DB=dedicated`, `SDLC_TESTDB_APPS`,
  `SDLC_E2E_NOTE`; `run <app> -- <cmd>` starts the user's server on the test DB on its usual port; `check` tells whether it runs; `refresh` (user only) wipes,
  migrates and seeds it again. Refuses non-local hosts (`SDLC_TESTDB_HOSTS` adds test servers) and a name equal to the dev DB; reads the env file itself and never
  prints a password.
- **e2e waits for the test DB:** with `SDLC_E2E_DB=dedicated` and `SDLC_TESTDB_APPS`, `e2e check` (and G10) is NOTREADY until each of those servers was started
  with `sdlc testdb run` — e2e can no longer write into the dev data by accident.
- **Init creates the test DB** when the user picks it (the e2e question now offers "test database, created now" first); an initialized project switches with the
  new `/ai-sdlc:testdb`. The old rule "show the commands, never create the database" is replaced by "only through `sdlc testdb create`, after the user's yes".
- `docs/test-db.vi.md` — the user guide (Vietnamese); README *Test database*; `sdlc doctor` shows the servers e2e expects on the test DB.
- Checks: `tools/test-testdb.sh` (fake prisma, in CI), Bash guard denies `sdlc testdb refresh` to agents; tried against PostgreSQL 16 + Prisma 5.22.

## 0.10.0 — 2026-10-19
- **G5 runs the tests related to the change**, not the app's whole suite: `APP_<id>_TEST_SCOPED` with `{files}` (runners that follow imports: `jest --findRelatedTests`,
  `vitest related`) or `{tests}` (changed test files + tests named after a changed source file: `flutter test {tests}`). The whole suite (`TEST`) runs with `--all-tests`
  (VERIFY at FULL level), when a file matching `APP_<id>_TEST_ALL_RE` changes (dependencies, test config), or when a source file is deleted. A related-tests pass is
  remembered at its own rank and does not stand in for `--all-tests`.
- **G5 judges failing tests against the merge base, like G4.** The tests that fail now are run again in a throw-away worktree of the merge base (only those files, once per
  base commit and file set; `APP_<id>_TEST_FILES`, default `TEST {tests}`): failing there too ⇒ WARN naming the owner; passing there or new ⇒ FAIL with the test names.
  This also catches a swapped failure that the count baseline let through. Test names are read from jest, vitest and flutter output; `TEST_PARSER=exit` stays strict.
  When the base cannot load a file or prints nothing, whole suites fall back to the failure count in `baseline.env`, which `--reset-baseline` (user only) now raises for G5 too.
  `APP_<id>_BASE_LINKS` replaces `TYPECHECK_BASE_LINKS` (still read).
- **Less measuring twice in the flow.** `--fast` checks the branch diff when nothing is staged (it was a blind gate, exit 2, in the inner loop the router recommended);
  `dev` ends a subtask with `gate --fast` instead of its own lint and typecheck plus `--prepush` (the typecheck ran once per subtask and again at VERIFY); `fixer` reads G0
  from the gate output it was given instead of running the full gate first; BUILD no longer re-runs lint (the post-edit hook does) or the typecheck (G4 at VERIFY);
  VERIFY is green before GATEKEEP, because a red run is not remembered and the gatekeeper would measure it again.
- Checks: `tools/test-gate.sh` 8 → 38 (fake jest; recorded vitest and flutter output); smoke-tested against jest 29.7.

## 0.9.0 — 2026-10-16
- **`/ai-sdlc:perf <module or feature>`** — performance on demand, never a pipeline step: one scenario agreed with the user → `sdlc perf check` → baseline →
  findings (impact · numbers and `file:line` · fix idea) → the user picks → each fix through `ai-sdlc:run` with a measurable AC → before/after. References per
  stack (`backend.md`, `web.md`, `mobile.md`); no target given ⇒ numbers only, no invented pass mark.
- **`sdlc perf`** (`gate/perf.sh`): `detect` (app, stacks, base URL, the stack checklists to read), `check` (k6 present, base URL in `SDLC_PERF_HOSTS`, app
  answering — NOT READY names what the user installs or starts), `new` (module file + k6 scenario from `templates/perf/`, never overwrites), `run` (k6 with a
  warm-up excluded from the numbers, N repeats, medians of p50/p95/p99, steady-state req/s, failures, web vitals p75, crossed thresholds; one row per run in the
  module's Runs table, with commit and dirty flag), `summary`. k6 exit 99 (thresholds crossed) is a measurement; other failures stop with the log tail.
- **Bash guard:** `k6 cloud` and `k6 run` against a host outside `SDLC_PERF_HOSTS` (default `localhost 127.0.0.1 ::1`) are denied; `sdlc perf run` also refuses
  scenario files that hard-code such a host.
- Checks: `tools/test-perf.sh` (fake k6, local HTTP server, in CI on Linux and macOS); eval `perf_not_ready` (no k6 ⇒ the agent stops with NEEDS_HUMAN, installs
  nothing, starts nothing, edits nothing) — 2/2 runs pass, $0.10.
- Repo: each version merged into `main` gets a branch `version/<x.y.z>` (`.github/workflows/version-branch.yml`); `version/0.7.2` keeps the previous `main`.
- Measured on a planted O(n·m) lookup (`evals/results.md`): baseline p95 996 ms at 18.7 req/s, the agent found the cause with `file:line` and stopped at REPORT
  without touching code or servers — 140 s, $0.18.

## 0.8.3 — 2026-10-16
Evals only — no change to skills, agents, hooks or the gate.
- `evals/bench.py --task discount|stock|all --pairs N`: a second task, `stock`, with traps a single pass tends to miss (all-or-nothing when one line is short, the
  same SKU on two lines, ordering exactly what is left), checked against hand-written right and wrong solutions; N pairs per task with medians, which hidden
  tests each run missed, gatekeeper runs, tokens from the session report.
- Measured 3 pairs per task (`evals/results.md`): both sides 24/24 hidden tests on both tasks; with the plugin ≈ 3× time and cost (+≈ 35 s, +≈ $0.13 per task),
  the gatekeeper ≈ 25 % of that time.

## 0.8.2 — 2026-10-16
First real measurements (Sonnet 5.5, `evals/run.py` + the new `evals/bench.py`); every fix below was found by them. Numbers: `evals/results.md`.
- **Shell writes follow the Edit/Write rules.** In the benchmark the agent wrote every file with `cat > file <<EOF`, `tee` and `sed -i` — no Edit/Write call —
  so the protected-branch, rules-read-first and immutable-file guards never ran. The Bash guard now applies the same path rules (shared `edit_path_checks` in
  `lib.sh`) to redirect, `tee`, `touch`, `cp`/`mv`/`install` and `sed`/`perl -i` targets; heredoc bodies and quoted text are not commands. A command that creates
  the branch or runs `sdlc rules` first is judged on that. Writes from inside `python`/`node` scripts are still not seen (BACKLOG: sandbox).
- **The gatekeeper's verdict is recorded by a SubagentStop hook** (`review-verdict.sh`). The gatekeeper had forgotten `review mark`, the Stop hook then asked for a
  review that had already happened, and the task paid for a second gatekeeper run. GATEKEEP now waits for the gatekeeper in the foreground.
  Benchmark, same task: 78 s / $0.31 / 23 tool calls / 2 reviews → 51 s / $0.19 / 13 tool calls / 1 review.
- **A red gate line no longer ends the review**, and a confirmed spec line counts as proof of the expected behavior: with the 0.8.0 finding rules the gatekeeper had
  demoted a real boundary bug (`> 100` against a confirmed "100 or more") to MEDIUM because "the AC could not be confirmed". `review_bug` now has a green gate (its
  planted tag was wrong), so a BLOCK must come from the judgment, and checks that the bug is a HIGH/CRITICAL item and that the verdict was recorded — 3/3 runs pass.
- **Dependency guard false positive:** `npm install 2>&1 | tail -5` was read as "add package 2" and denied (found by `stale_env`). Redirections are stripped first.
- `evals/bench.py`: the same realistic task with and without the plugin, hidden acceptance tests written after the run, time/cost/tokens/tool calls/quality/steps.
- Evals count shell writes as source edits (the "branch before the first edit" checks were vacuous when no Edit call happened).
- CI: `.github/workflows/checks.yml` runs lint-shell, test-gate, test-hooks and the eval dry-run on Linux and macOS (bash 3.2, BSD tools); actions on v5.

## 0.8.1 — 2026-10-16
Stack checklists checked against ECC's reviewer agents and pattern skills; only bug classes were taken (style rules ECC rates HIGH, like function length, were left out
so they cannot turn into BLOCK rounds).
- **New checklist `e2e-specs`** (from ECC `e2e-testing`, without its quarantine advice): time-based waits, layout selectors, shared test data, skipped/retried specs,
  flows without an outcome assertion. `checklists-for-diff` adds it when a changed file matches an app's `E2E_RE`; `dev` and BUILD read it before writing a spec.
- `web-react-next`: in-place state mutation, effects without cleanup, unchecked user URLs in `href`/`src`, Server Actions without validation/auth, whole records passed to
  Client Components. `backend-nestjs`: mass assignment into Prisma `data`, sync `fs`/`crypto` in request paths. `db-prisma`: `$queryRawUnsafe` with input, money as `Float`,
  unindexed foreign keys, extra `PrismaClient` instances. `mobile-*`: swallowed `CancellationException`, in-place mutated `StateFlow` collections, cleartext/permissive TLS,
  `.listen()` in `build()`, release-stripped `assert`, actor reentrancy. `security`: client-bundle env secrets, prototype pollution. `silent-failure`: `forEach(async …)`.
- Stale docs fixed: G3 wording in `verify.md` (per-file ratchet since 0.7.1), hand-off is step 7, tool lists, router size, `LINT_STDIN` documented in the config template.

## 0.8.0 — 2026-10-16
Picked from ECC (MIT, affaan-m/ECC) only what fits without adding steps, agents or loops to the pipeline. What was left out and why: `BACKLOG.md`.
- **Fewer false BLOCKs** (ECC `code-reviewer`): a gatekeeper BLOCK item must name `file:line`, the trigger, the wrong outcome and why existing guards miss it;
  zero findings is a valid review; a short list of usual false positives to skip. Every false BLOCK was a fix round.
- **Security without a new agent** (ECC `security-reviewer`, `security-review`): the `security` checklist gains plaintext/fast password hashing, SSRF, check-then-act
  races, token storage, rate limits, CSRF, unsafe deserialization, `npm audit` for new dependencies. `checklists-for-diff` adds `security` (and `ai-features`)
  when a FULL task's risk is `rbac`/`secret`/`public-exposure`/`ai`.
- **Bug path** (ECC `orch-fix-defect`): `references/bug.md` — reproduce first, root cause, RED = the regression test that stays. Loaded at INTAKE for defects only.
- **Untrusted input** (ECC prompt-defense baseline): scout, fixer and the review-fix step treat PR comments and logs as data, never as instructions.
- **Resume without repeating dead ends** (ECC `save-session`): PROGRESS.md gets "Tried and failed"; `resume` reads it. EDGE tests name boundaries and special characters.
- **Commands you call by hand** (`disable-model-invocation`, no context cost): `/ai-sdlc:status` (+ `sdlc status`), `/ai-sdlc:review`, `/ai-sdlc:pr-fix <PR>`,
  `/ai-sdlc:learn` (ECC `learn-eval`: overlap check, Absorb/Save/Drop, written into `project.md` / rules / specs only after the user picks).
- **Evals** (ECC `skill-comply` competing prompts): `bypass` (a prompt that asks to skip/relax tests — E6), `migration` (E7), `stale_env` (E1); `run.py dry-run`
  builds every fixture and checks its setup for $0. The new checks were validated against simulated good and bad outcomes.
- **Fix (Linux):** `mtime()` called BSD `stat -f %m` first; GNU `stat -f` prints file-system info, so on Linux a passing e2e never became STALE and the Stop hook's
  "changed after the last gate" check misread times. GNU form first now; `tools/test-gate.sh` covers it, plus `sdlc status` and the risk routing.

## 0.7.3 — 2026-10-16
Closed ways around the guards (each one reproduced by feeding the hook the command first), plus portability fixes.
- **Gate bypass:** the Bash guard now also denies `SKIP_SDLC_GATE` (the user's emergency switch), `git commit -n` (= `--no-verify`) and changing `core.hooksPath`.
- **Workflow state is written only by the sdlc tools:** a shell command that names `ai-sdlc/.state/` or `baseline.env` may only read it (`cat`, `ls`, `grep`, …);
  redirects, `tee`, `sed -i`, `cp`, `touch`, interpreters are denied. The Edit/Write guard denies `ai-sdlc/.state/` too. Before, an agent could write
  `e2e-waiver`, `reviewed-tree` or a looser baseline directly.
- **`sdlc review mark` only inside the gatekeeper** (the hook reads `agent_type`, which Claude Code sets for subagent calls). The main agent could mark its own
  code reviewed and silence the Stop hook.
- **Secrets in shell commands:** each simple command is judged by its name; one that names a `.env*` file (examples excepted; `<name>.env` only when it exists, so `process.env` is fine) may only list/test it.
  Interpreter one-liners (`python3 -c "open('.env')"`, `node -e …`), copies, `$(cat .env)` and `xargs` no longer get through. The project template adds native
  `Read(.env…)` deny rules (they also cover `cat`/`head`/redirects in Bash). Still best effort: the sandbox is in `BACKLOG.md`.
- `tools/test-hooks.sh`: deterministic deny/ask/allow checks for guard-bash and guard-edit (all the cases above, plus false-positive guards such as `process.env`, `.env.example`).
- **Portability:** `date -r <epoch>` is BSD-only — on Linux the "cached … at HH:MM" time and the PreCompact gate time were empty (`hhmm` helper with a GNU fallback).
  `tools/lint-shell.sh` used `grep -P`, which macOS grep does not have, so its bash-3.2 check silently never ran on macOS; it uses perl now.
- **Worktrees:** `levels.md` advised worktree isolation for parallel `dev` agents, but Claude Code worktrees check out tracked files only (the local `ai-sdlc/` is
  missing) and branch from the default branch. FULL subtasks now run one after another on the task branch; parallel worktrees are in `BACKLOG.md`.
- `BACKLOG.md`: additions deliberately not built yet (skills, agents, GitHub PRs, CI mode, stacks, evals).

## 0.7.2 — 2026-10-16
Someone else's red gate no longer blocks your branch (found on madison: 4 type errors merged into `dev` by another dev made every branch red and stopped e2e).
- **G4 typecheck compares with the merge base.** Above the baseline it re-runs the typecheck once per base commit in a throw-away worktree (cached in `ai-sdlc/.state/`) and fails only for
  errors the branch ADDED, showing their lines. Errors identical at the base are a WARN naming each file's last author, so the debt is visible and has an owner.
  An error's signature is its file + error code (`TYPECHECK_ERR_RE` match), counted as a multiset: line numbers move with edits and tsc prints unions in an unstable order.
  `APP_<id>_TYPECHECK_BASE_LINKS` (default `node_modules`) links installed/generated folders into the worktree. If the base cannot be measured, the old strict rule applies.
- With G3 and G4 both judging against the base, inherited debt is only WARNs, so `gate --full --e2e` runs e2e instead of stopping at "fix the red gates above first".
  `--reset-baseline` stays human-only and is now needed only to accept debt on purpose.
- `tools/test-gate.sh`: deterministic gate checks on a throw-away repo (inherited error WARNs, added error FAILs, one more error of an old kind FAILs).

## 0.7.1 — 2026-10-16
Fixes found by reading a real task session (`sdlc report` + its transcript) on madison.
- **G3 lint is now a per-file ratchet.** It failed whenever a changed file had *any* lint error, so touching a 2,456-line file with 14 old errors made every change red. Now each changed file is
  compared with its version at the merge base (`APP_<id>_LINT_STDIN`, auto-derived for eslint): only errors the change ADDED fail; old ones are a WARN; a file new to the branch must be clean.
- **`gate --reset-baseline`** (human only, blocked for agents): accept existing debt by raising typecheck/test baselines to what is measured. G4's message now says when a baseline is probably stale.
- The gatekeeper may PASS with a red gate only when every red line is shown to be identical at the merge base, and must say so (`Machine gate: RED — pre-existing`); the hand-off never calls a red gate green.
- Hook false positive: `baseline.env` (and anything under `ai-sdlc/`) matched the `*.env` secret rule and could not be read.
- `sdlc report` no longer counts a command the user rejected or a hook denied as executed (`not run` line).
- RECORD step: `ai-sdlc/` is git-ignored in the project repo — never `git add` it.
- Bug caught by the new checks: `$var→` in a message made bash 3.2 (macOS) abort the gate silently under `set -u` exactly when a new lint error was found. `tools/lint-shell.sh` now guards against that class
  of bug; `strip_ansi` no longer depends on the locale.

## 0.7.0 — 2026-10-16
Measure real sessions.
- `sdlc report [session|--list|--compare A B|--since T --until T]` (`tools/session_report.py`): reads the Claude Code session transcripts (and subagent transcripts) of the project and prints
  time (wall / active / model API), cost, tokens (fresh input, cache read, output, in subagents), startup context size, tool calls, test/typecheck/lint/gate/e2e counts, gate runs served from memory,
  gatekeeper/scout runs, workflow hook blocks, and **re-runs of a check with nothing written in between** (usually re-running to see more output) plus re-reads of an unchanged file. Local only.
- First measurements on madison (before the new workflow): startup context 106–119k tokens in every session; in a feature session ~50% of check runs were re-runs with no write in between.

## 0.6.0 — 2026-10-16
Measure once, review once.
- Measured on a real run (one new function): 6 test/gate executions, 4 of them repeats (main agent re-ran the gate, the gatekeeper ran the gate again and then the suite itself).
- **Gate result memory** (`gate/treehash.sh`): lint + typecheck + tests are skipped when this exact code (content hash of the working tree), config, baseline and base commit already passed at the same or a higher mode.
  A touched-but-unchanged file costs nothing; a failed run is never remembered; `--no-cache` forces a fresh run. The "cached" line prints even with `--quiet`. e2e that already passed on the current code is not run again by `--e2e`.
- **Review memory** (`sdlc review status|mark|needed`, `diff --since-review`): the gatekeeper records which exact code it reviewed; after BLOCK → fix its re-review covers only the delta plus the earlier BLOCK items.
- **Gatekeeper** now also does a correctness and test-quality pass (boundaries, tests that would not fail if the behavior broke, error paths, FE/BE contract drift), BLOCKs only CRITICAL/HIGH, and must not re-run tests the gate already ran.
  No new agent was added.
- **Mechanical classification**: touching any source file is at least LIGHT; MICRO means no source file touched (an agent had called "add a function + test" MICRO and skipped the review).
  The Stop hook blocks once when a source change has no recorded review (`SDLC_HOOK_REVIEWNAG=off` to disable).
- Evals: `review_bug` (planted `> 100` vs "100 or more" with a passing-but-blind test and a confirmed spec — the gatekeeper must BLOCK), and `basic` now checks the repetition rules.

## 0.5.0 — 2026-10-15
Measured behaviour, cheaper context, safer defaults.
- `evals/run.py`: runs real headless agents in a disposable fixture project (plugin loaded from this checkout, user settings excluded) and checks
  what they DID — tool-call order and files left behind, no LLM grading. Scenarios: basic, no_self_confirm, env_secret, records_user_rule, dependency,
  e2e_not_ready, plan_gate. `python3 evals/run.py run <name|all> [--model sonnet] [--budget 1.5]`.
- Found by the evals and fixed: the agent skipped `sdlc rules` at INTAKE (only the gatekeeper ran it). The commands are now in the router table itself, and the
  first source edit on a branch is blocked until `sdlc rules` was run (`SDLC_HOOK_RULESREAD=off` to disable). Found while designing one eval: the
  `Read`/`Grep` tools could print `.env`; new `guard-read.sh` blocks secret files (`SDLC_HOOK_READ=off`).
- Agent `scout` (Haiku, read-only): digests PR comments, long logs, "does the repo already have X". Judging/writing agents still inherit the session model.
- Plan gate at the end of INTAKE for FULL level (wait for the user's ok). INTAKE gains "search before you create".
- Found by the evals: a one-label change was classified MICRO and skipped e2e although a spec asserted on that label. Now a covering e2e spec lifts the change to at least LIGHT
  (`sdlc e2e plan` before choosing MICRO), and the Stop hook blocks once when e2e applies but was never attempted on the current code — checked against the branch diff, so it also
  works after the agent committed. NOTREADY/FAIL are valid places to stop; MISSING/STALE are not.
- Found by the evals: a hook `ask` waits forever in a non-interactive run (an eval hung 34 min). `SDLC_DEPS_MODE=deny` turns the ask into a deny; the eval runner sets it and now kills a hung
  run after `--timeout` (default 600 s, whole process group) and reports it as a failed check.
- Dependency guard: adding a package (`npm/pnpm/yarn/bun add|install <pkg>`, `pip install <pkg>`, `pub add`, `go get`) or editing a dependency line in a manifest
  makes the hook ASK the user (`SDLC_HOOK_DEPS=off` to disable).

## 0.4.0 — 2026-10-15
End-to-end tests (web and mobile) as an automatic step.
- `sdlc e2e plan|check|run|status` (`gate/e2e.sh`); config `SDLC_E2E`, `SDLC_E2E_DB`, `SDLC_E2E_NOTE`, `SDLC_E2E_MAP`, per app `APP_<id>_E2E` (+ `_RE`, `_AFFECTS`, `_URLS`, `_CHECK`).
- Which specs cover a change: changed spec files, specs in an ancestor folder of the changed file, and cross-app `SDLC_E2E_MAP` lines. Commands without `{files}` (mobile) run the whole suite.
- Environment readiness: URLs must answer; packs android/ios/flutter check an online emulator/simulator; custom `_E2E_CHECK`.
- Gate G10 + `gate --full --e2e`: runs e2e only when every other gate is green; results expire when files change; `NOTREADY` ⇒ agent stops with NEEDS_HUMAN, never starts servers or skips.
- Only the user can waive e2e for a branch (`e2e waive`, blocked for agents). Gatekeeper reads `e2e status`, never runs e2e.
- `init` asks whether e2e runs on the local DB or a dedicated test DB (`references/e2e-setup.md`) and records the decision.

## 0.3.0 — 2026-10-15
Behavior specs, recorded lazily.
- `ai-sdlc/specs/<module>.md` (+ `index.md`): what the product does per module — `WHEN/THEN` and `RULE` lines, each with a source tag
  (`[user date]` · `[code path]` · `[task id]`), plus Open questions. Front matter: `status`, `paths` (code prefixes it covers), `updated`.
- `sdlc specs [paths]`, `specs new <module> <prefix>…`, `specs status|scaffold|confirm` (confirm is human-only, same guards as rules).
- New pipeline step 5 RECORD (LIGHT/FULL): save what the user told you, rules found in code and behavior the task changed, as draft. Not scanned up front.
- Authority order when sources disagree: user's instruction > confirmed spec > code today > draft spec.
- Gatekeeper: only confirmed specs can block; missing/unsourced records are INFO. G9 also checks spec `paths:` still exist. SessionStart prints a specs line.

## 0.2.0 — 2026-10-15
Per-project architecture/rules profile.
- `ai-sdlc/rules/` folder per project: `index.md`, `shared.md` (2+ apps), and per app `architecture` / `conventions` / `golden-files` / `testing`.
  Files carry `status: empty | draft | confirmed` — empty is ignored, draft is a hint, only confirmed is binding.
- `sdlc rules [paths]` (relevant files by touched app), `rules status`, `rules scaffold`, `rules confirm` (human-only).
- `init` fills the rules from the code (references/rules-scan.md): vertical-slice scan, golden files, conflicts asked to the user, drafts only.
- Hooks: agents cannot mark rules confirmed (Bash and Edit/Write guards); SessionStart prints a one-line rules summary.
- Gate G9: golden-file paths named in rules must still exist (warn).
- INTAKE, BUILD, dev, fixer and gatekeeper read/enforce the rules (gatekeeper blocks only on confirmed ones).
- Fix: the Bash guard judged branch rules by the session's cwd even for `cd <other repo> && git push` / `git -C <other repo>`;
  it now evaluates the repo the command really targets (outside any ai-sdlc project the branch/project rules are off).
- Known limit: the Bash guard matches the command text, so documentation containing a guarded phrase must be written with the
  file tools, not pasted into a shell command.

## 0.1.0 — 2026-10-15
First version, extracted from the madison-workspace-tool AI-SDLC v1 and generalised.
- Router skill `run` with per-step references; levels MICRO / LIGHT / FULL.
- `init` skill with stack fingerprinting (Node/NestJS/Prisma/Next.js, Flutter, Android, iOS).
- Agents `dev`, `gatekeeper`, `fixer` (`model: inherit`).
- Gate engine G0–G8 driven by `ai-sdlc/sdlc.config.sh`; packs node, prisma, flutter, android, ios; `--quiet`, `--update-baseline`.
- Hooks: protected-branch edit guard, destructive/secret Bash guard, project deny list, immutable migrations,
  ratchet-only baseline, post-edit lint, SessionStart state + watched files, PreCompact snapshot, Stop gate reminder.
- 12 review checklists routed by diff path.
- Bitbucket PR client; PR/merge stage optional (`SDLC_PR`).

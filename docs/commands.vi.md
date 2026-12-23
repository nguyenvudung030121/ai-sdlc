# Các lệnh của ai-sdlc

ai-sdlc có hai loại lệnh:
- **Lệnh `/ai-sdlc:…`**: gõ trong Claude Code hoặc Gemini CLI (trên Antigravity IDE tương ứng là workflow `/sdlc-<tên>`). Mỗi lệnh là một quy trình (skill) do agent thực hiện.
- **Lệnh `sdlc …`**: chạy trong terminal, ở thư mục project: `bash ai-sdlc/bin/sdlc <lệnh>`. Phần lớn do agent tự chạy trong quy trình. Bạn chạy khi muốn xem hoặc kiểm tra.

Danh sách ngắn gọn bằng tiếng Anh, luôn khớp với code: `bash ai-sdlc/bin/sdlc help`.

**Cột "Ai chạy":**
- **Agent**: agent tự chạy trong quy trình, bạn không cần gõ.
- **Bạn**: bạn tự gõ khi cần.
- **Bạn bấm yes**: agent đưa ra lệnh, hook hiện hộp thoại yes/no cho bạn, và lựa chọn của bạn được ghi vào `ai-sdlc/decisions.log`.

**Cột "Ghi gì":**
- *chỉ đọc*: không đổi file nào.
- *state*: chỉ ghi `ai-sdlc/.state/` (trạng thái máy: kết quả gate, review, e2e).
- Các trường hợp còn lại ghi rõ file nào.

## 1. Lệnh `/ai-sdlc:…` (gõ trong Claude Code)

Chỉ `run` được agent tự dùng. Các lệnh còn lại chỉ chạy khi bạn gõ, nên không tốn context và không thêm bước nào vào task.

| Lệnh | Làm gì | Khi nào dùng | Ghi gì |
|---|---|---|---|
| `/ai-sdlc:run` | Quy trình của mọi thay đổi code: chọn level (MICRO/LIGHT/FULL), tạo nhánh, INTAKE, test trước (RED → GREEN → EDGE), gate, review, giao. Task FULL hoặc sửa bug: có thể hỏi bạn có muốn audit vùng code đó trước không | Agent tự dùng khi bạn nhờ sửa code. Bạn gõ `/ai-sdlc:run resume` để làm tiếp task dở | Code, test, specs, commit trên nhánh feature |
| `/ai-sdlc:init` | Cài workflow vào một project: nhận diện stack, tạo `ai-sdlc/` (config, rules, shim), đo baseline | Một lần cho mỗi project. `re-init` để cấu hình lại | `ai-sdlc/`, `CLAUDE.local.md` |
| `/ai-sdlc:status` | Nhánh đang ở đâu: task, gate gần nhất, review, e2e, rules/specs, và bước tiếp theo | Khi muốn biết nhanh tình trạng | chỉ đọc |
| `/ai-sdlc:review [trọng tâm]` | Chỉ chạy gatekeeper trên nhánh hiện tại và báo verdict | Với code viết ngoài quy trình, hoặc muốn kiểm tra trước khi giao | state (verdict) |
| `/ai-sdlc:pr-fix <PR>` | Một vòng xử lý comment review của PR: tóm tắt, fixer sửa, review lại phần thay đổi, trả lời | Khi PR có comment của bot hoặc của người | Code trên nhánh của PR |
| `/ai-sdlc:learn [trọng tâm]` | Giữ lại bài học của phiên: Known traps, sửa rules, dữ kiện spec. Kiểm tra trùng trước khi ghi | Sau một task có điều đáng nhớ | `project.md`, rules, specs, chỉ ghi khi bạn đồng ý |
| `/ai-sdlc:survey [module \| resume \| map]` | Đọc toàn bộ code, viết specs cho mọi module | Một lần đầu tiên, hoặc khi cần làm mới một module ([survey.vi.md](survey.vi.md)) | Chỉ trong `ai-sdlc/` |
| `/ai-sdlc:audit [thư mục]` | Tìm cái sai trong code hiện có: tối đa 20 finding, mỗi finding có cách sửa nhỏ nhất | Trước khi làm module lạ, trước khi lập night plan, định kỳ ([audit.vi.md](audit.vi.md)) | `ai-sdlc/audit/<ngày>-<phạm vi>.md` |
| `/ai-sdlc:testdb [app]` | Tạo database riêng cho e2e (đã migrate và seed) và trỏ e2e vào đó | Khi e2e đang chạy trên DB dev ([test-db.vi.md](test-db.vi.md)) | Database test, `<app>/.env.e2e`, config |
| `/ai-sdlc:perf <module> [kịch bản] [--check]` | Đo hiệu năng một module (k6 HTTP/browser hoặc Python Data/IO `kind=io` kèm `--ladder` kiểm chứng bộ nhớ `O(1)`): baseline → finding → sửa → đo lại | Khi cần số liệu tốc độ/I/O/RAM, không bao giờ tự chạy | `ai-sdlc/perf/` |
| `/ai-sdlc:night [plan \| start \| status \| stop \| morning]` | Lập plan nhiều task với bạn, chạy chúng ban đêm, đọc báo cáo buổi sáng | Giao việc trước khi đi ngủ ([night.vi.md](night.vi.md)) | `ai-sdlc/night/`, mỗi task một nhánh |

## 2. Lệnh `sdlc …` (terminal)

### Đo và quyết định "xong chưa"

**`sdlc gate`**: đo code bằng máy (các bước G0–G12). Kết quả xanh được nhớ cho đúng bản code đó, nên lần gọi sau với code y hệt không phải đo lại.

| Cách gọi | Làm gì | Ai chạy | Ghi gì |
|---|---|---|---|
| `gate --fast` | Môi trường, secrets, lint của diff. Chạy trong vài giây | Agent (lúc đang viết), git hook pre-commit | state |
| `gate --full --e2e` | Thêm typecheck, test, tốc độ test, rồi e2e khi mọi bước khác đã xanh. Đây là bước VERIFY của task LIGHT | Agent | state |
| `gate --full --e2e --all-tests` | Như trên nhưng chạy toàn bộ test suite. Dùng cho task FULL | Agent | state |
| `gate --no-cache` | Đo lại dù code không đổi, ví dụ sau khi đổi dependency | Agent hoặc Bạn | state |
| `gate --update-baseline` | Siết baseline theo số đo tốt hơn. Không bao giờ nới | Agent | `baseline.env` |
| `gate --reset-baseline` | Chấp nhận nợ hiện có (lỗi type, test đỏ) làm baseline mới | **Bạn bấm yes** | `baseline.env` |

**`sdlc ready [--head|--push]`**: code hiện tại đã có một lần `gate --full` xanh **và** một lần review trên đúng bản code này chưa. Lệnh chỉ đọc state, không chạy gì. Agent hỏi lệnh này trước khi commit. Git hook pre-push và lệnh tạo PR cũng hỏi nó.

**`sdlc baseline show | init [--accept]`**: các con số mà gate so sánh (lỗi type, test đỏ, số test pass tối thiểu).
- `show` chỉ đọc.
- `init` tự đo và ghi những key còn thiếu. Nếu có nợ cũ thì phải thêm `--accept`, và bước này **bạn bấm yes**.

### Review

| Lệnh | Làm gì | Ai chạy | Ghi gì |
|---|---|---|---|
| `review tier` | Ai review diff này: `self` (diff nhỏ, ít rủi ro) hay `gatekeeper` | Agent | chỉ đọc |
| `review self "<đã kiểm tra gì>"` | Ghi lại việc agent tự review theo checklist. Bị từ chối nếu tier không phải `self` hoặc gate chưa xanh | Agent | state, `decisions.log` |
| `review mark PASS\|BLOCK` | Ghi verdict. Hook chặn mọi agent khác ngoài gatekeeper | Chỉ gatekeeper | state |
| `review status` | Lần review gần nhất, phần đã đổi từ đó, số vòng BLOCK | Agent hoặc Bạn | chỉ đọc |
| `review needed` | Có code đổi mà chưa được review không (hook Stop dùng nó để nhắc review, qua exit code) | Hook | chỉ đọc |
| `diff [tham số git]` | Diff của nhánh so với base, ví dụ `diff --stat` | Agent hoặc Bạn | chỉ đọc |
| `diff --since-review` | Chỉ phần đã đổi kể từ lần review gần nhất | Agent (khi review lại) | chỉ đọc |
| `checklist <tên>` / `checklists` | In một checklist review / liệt kê tên các checklist | Agent | chỉ đọc |
| `checklists-for-diff` | Các checklist áp dụng cho diff hiện tại: theo `SDLC_CHECKLIST_MAP`, theo risk của task FULL, và `security` khi diff chạm đường dẫn security (`SDLC_SECURITY_RE`: auth, token, session, `AndroidManifest.xml`, `Info.plist`, deep link, webview…) ở mọi level. Tự thêm `cloud-aws`, `cloud-gcp`, `cloud-k8s` khi file đã đổi có dùng AWS, Google Cloud hay là manifest Kubernetes ([cloud.vi.md](cloud.vi.md)) | Gatekeeper | chỉ đọc |

### Kiến thức của project: rules và specs

| Lệnh | Làm gì | Ai chạy | Ghi gì |
|---|---|---|---|
| `rules [đường dẫn…]` | File rules (code được viết theo kiểu nào) áp cho các đường dẫn, kèm trạng thái | Agent (INTAKE, bắt buộc trước khi sửa code) | state |
| `preflight [đường dẫn…]` | Kiểm tra nhanh một lần đầu task: chặn nhánh protected, kiểm tra nhanh G0 env, file watch, đồng thời chạy luôn `rules` và `specs` (giúp Antigravity có cùng chốt chặn với hook SessionStart/PreToolUse) | Agent (INTAKE) hoặc Bạn | state |
| `rules status` / `rules scaffold` | Trạng thái mọi file rules / tạo khuôn rules cho mỗi app | Agent (`init`) | `ai-sdlc/rules/` |
| `rules confirm <file\|app\|all>` | Đánh dấu rules là confirmed (ràng buộc agent và gatekeeper) | **Bạn bấm yes** | `ai-sdlc/rules/` |
| `specs [đường dẫn…]` | Specs (sản phẩm làm gì) áp cho các đường dẫn. Truyền thư mục thì liệt kê cả spec bên trong; `.` là cả project | Agent | chỉ đọc |
| `specs new <module> <prefix…> [--survey] [--docs <path>]` | Tạo spec draft cho một module | Agent | `ai-sdlc/specs/` |
| `specs status` / `specs survey` / `specs scaffold` | Trạng thái specs / tiến độ survey / tạo khuôn | Agent hoặc Bạn | chỉ đọc (scaffold: `ai-sdlc/specs/`) |
| `specs confirm <file\|module\|all>` | Đánh dấu spec là confirmed | **Bạn bấm yes** | `ai-sdlc/specs/` |

### Môi trường test

**`sdlc e2e`**: test end-to-end (web, mobile).

| Cách gọi | Làm gì | Ai chạy |
|---|---|---|
| `e2e plan [đường dẫn…]` | App nào phải chạy e2e cho thay đổi này, spec nào phủ nó | Agent (INTAKE) |
| `e2e check` | Môi trường đã sẵn sàng chưa (server trả lời, có máy ảo) | Agent |
| `e2e run` / `e2e status` | Chạy e2e / kết quả gần nhất của từng app (PASS, FAIL, STALE, FLAKY…) | Agent (thường do `gate --e2e` gọi) |
| `e2e up` / `e2e down` | Bật / tắt dev server cho e2e | Agent (khi `SDLC_E2E_START=agent`) |
| `e2e waive "<lý do>"` | Miễn e2e cho nhánh này | **Bạn bấm yes** |
| `e2e known-red "<lý do>"` | Ghi nhận các test e2e đang đỏ cả trên nhánh base, để chúng thành cảnh báo thay vì lỗi | **Bạn bấm yes** |

**`sdlc testdb`**: database riêng cho test (app Prisma). Xem [test-db.vi.md](test-db.vi.md).
- `plan`, `check`, `rows <app>`: chỉ đọc.
- `create <app>`, `migrate <app>`, `run <app> -- <lệnh>`: agent chạy qua `/ai-sdlc:testdb` và e2e.
- `refresh <app>` (xoá và tạo lại) và `reset <app>` khi gõ tay: **bạn bấm yes**.
- Thêm `--int` để thao tác trên database của integration test.

**`sdlc perf detect | check | new | run | summary`**: đo hiệu năng theo yêu cầu (k6 HTTP/browser, hoặc Python Data/IO `kind=io` với `--ladder`, `--cold-cache`, `--memcap` không cần k6), do `/ai-sdlc:perf` điều khiển. k6 chỉ được bắn vào `SDLC_PERF_HOSTS` (mặc định là localhost). Lệnh này không bao giờ thuộc gate.

### Theo dõi

| Lệnh | Làm gì | Ai chạy | Ghi gì |
|---|---|---|---|
| `status` | Nhánh đang ở đâu (lệnh `/ai-sdlc:status` gọi lệnh này) | Bạn | chỉ đọc |
| `progress [show \| set <STEP> "<plan>" \| step <STEP> \| fail "<lý do>" \| done]` | Lưu / xem tiến độ gọn nhẹ cho task LIGHT trong `ai-sdlc/.state/progress.<nhánh>.md` (không làm bẩn Git) để đổi qua lại Claude ↔ Antigravity/Gemini CLI hoặc sau khi compact vẫn `resume` liền mạch | Agent (LIGHT) hoặc Bạn (`show`) | `show`: chỉ đọc · còn lại: state |
| `log` / `log --all` | Các quyết định trên nhánh này / trên mọi nhánh: bạn đã duyệt gì, agent tự quyết gì, gì để lại cho bạn | Bạn | chỉ đọc |
| `log user\|agent\|ask "<gì>" "<vì sao>"` | Ghi một quyết định | Agent | `decisions.log` |
| `audit offer <đường dẫn…>` | Có nên hỏi bạn về audit trước task này không. Trả về `offer <phạm vi>` (hỏi bạn), `report <file>` (đã có báo cáo mới phủ vùng này, dùng luôn), hoặc `skip` (đã tắt, đã trả lời trên nhánh này, hoặc không có ai để hỏi) ([audit.vi.md](audit.vi.md)) | Agent (INTAKE, task FULL hoặc sửa bug) | chỉ đọc |
| `debt [đường dẫn…]` | Liệt kê các comment `shortcut: <giới hạn>, <khi nào nâng cấp>`, đánh dấu `no-trigger` cái không ghi khi nào nâng cấp ([audit.vi.md](audit.vi.md)) | Bạn, hoặc audit | chỉ đọc |
| `doctor` | Kiểm tra config, lệnh, hooks, version của core và plugin (Claude Code, Antigravity, Gemini CLI) | Bạn (sau khi cài hoặc cập nhật) | chỉ đọc |
| `report [--host antigravity] [--list \| --compare A B]` | Đo một phiên làm việc thật (Claude Code hoặc Antigravity): thời gian, token, số lần chạy lại thừa | Bạn | chỉ đọc |
| `upgrade [--apply]` | Các setting mà bản mới thêm và config của project còn thiếu. `--apply` để ghi vào | Bạn (sau khi cập nhật, [upgrade.vi.md](upgrade.vi.md)) | `--apply`: `sdlc.config.sh` |
| `host-setup [--check]` | Sinh các file adapter local (git-excluded) cho Antigravity IDE và Gemini CLI: `.agent/rules/ai-sdlc.md`, `.agent/workflows/sdlc-*.md`, `.antigravityignore`, `.geminiignore` (`--check`: chỉ kiểm tra) | Agent (`init`) hoặc Bạn | `.agent/`, `.*ignore`, `.git/info/exclude` |

### PR và git

| Lệnh | Làm gì | Ai chạy |
|---|---|---|
| `bb check \| get <PR> \| comments <PR>` | Bitbucket: kiểm tra token, xem PR, đọc comment | Agent |
| `bb create-pr …` | Tạo PR. Bị từ chối nếu `sdlc ready` nói chưa | Agent (khi `SDLC_PR=bitbucket` hoặc bạn yêu cầu) |
| `bb comment <PR> <file>` | Trả lời trên PR | Agent |
| `bb merge <PR>` | Merge. Chỉ chạy được khi `SDLC_PR=bitbucket` | Agent |
| `install-git-hooks` | Cài git hook pre-commit (`gate --fast`) và pre-push (`ready --push`) | Agent (`init`), hoặc Bạn |

### Night run

**`sdlc night`**: xem [night.vi.md](night.vi.md).

| Cách gọi | Làm gì | Ai chạy |
|---|---|---|
| `night new` | Tạo `ai-sdlc/night/plan.md` từ khuôn | Agent (`/ai-sdlc:night`) |
| `night approve` | Duyệt plan đúng như hiện tại. Sửa plan sau đó thì phải duyệt lại | **Bạn bấm yes** |
| `night start` | Kiểm tra rồi chạy nền. Vẫn chạy sau khi đóng chat | Bạn, hoặc Agent khi bạn bảo |
| `night run` | Chính lượt chạy, ở foreground (lệnh `start` gọi lệnh này) | — |
| `night status` / `night stop [--now]` | Đang chạy task nào / dừng sau task hiện tại (`--now`: dừng luôn) | Bạn |
| `night report` | Báo cáo của lần chạy gần nhất (gồm cả model/CLI đã chạy từng task, trạng thái `oom-exceeded`, `audit.jsonl` nếu có, và mọi `SDLC_CHECKPOINTS` cần chạy tay trước khi merge) | Bạn, hoặc `/ai-sdlc:night morning` |
| `memcap check \| <MB> [--timeout <s\>] [--strict] -- <lệnh>` | Bọc lệnh trong giới hạn RAM vật lý cấp hệ điều hành (Linux cgroup v2 `systemd-run --user --scope`, Windows Win32 Job Objects + IOCP `tools/run_capped_win.py`, macOS advisory); `check` báo backend và cảnh báo WSL2 `OOMPolicy=stop` | Agent (`night`), Bạn |

### Checkpoints ngoài & chung sống với workspace khác (vd. Valhuntir / `vhir`)

| Cách gọi | Làm gì | Ai chạy |
|---|---|---|
| `checkpoints [--stage INTAKE\|VERIFY\|HANDOFF] [--brief] [--check] [<paths...>]` | So khớp diff hiện tại với `SDLC_CHECKPOINTS` trong `ai-sdlc/sdlc.config.sh`; in runbook hướng dẫn rõ lúc nào cần kích hoạt tool ngoài (vd. `vhir` trên SIFT VM, thiết bị thật), làm những bước nào và làm xong báo gì để tiếp tục | Agent (`INTAKE`/`VERIFY`/`HAND-OFF`, tự nhắc ở `gate --full`, `sdlc ready` và `night report`), Bạn |
| `checkpoints new <name>` | Tạo runbook mẫu `ai-sdlc/checkpoints/<name>.md` từ khuôn và in dòng cấu hình mẫu cho `SDLC_CHECKPOINTS` | Bạn hoặc Agent |

- **Tự rút lui trong workspace ngoại lai (`vhir` / DFIR):** Khi `SDLC_ACTIVE=0` và thư mục làm việc thuộc workspace DFIR/Valhuntir (`CASE.yaml`, `evidence.json`, `FORENSIC_DISCIPLINE.md`, `.claude/hooks/forensic-audit.sh`), toàn bộ hook `ai-sdlc` tự đứng sang một bên (`allow`/`done_empty`) để không bao giờ chặn việc đọc evidence.
- **Cảnh báo xung đột global settings (SIFT VM):** Khi code trong repo có `ai-sdlc`, `SessionStart`, `sdlc preflight` và `sdlc doctor` tự kiểm tra xem `~/.claude/settings.json` có hook/sandbox toàn cục của `vhir` hay không; nếu có sẽ nhắc tách phiên dev bằng `CLAUDE_CONFIG_DIR=~/.claude-dev claude` mà không đụng tới `vhir`.

## 3. Công cụ ngoài sdlc: `ai-sdlc-sync` (hai tài khoản Claude)

`tools/ai-sdlc-sync.sh`, cài thành lệnh `ai-sdlc-sync` ([two-accounts.vi.md](two-accounts.vi.md)). Bạn chạy trong Terminal, ngoài Claude Code.

| Lệnh | Làm gì | Ghi gì |
|---|---|---|
| `ai-sdlc-sync switch` | Trong thư mục project: copy hội thoại mới nhất sang tài khoản kia, in lệnh `--resume`. Dùng khi hết token giữa task | Hội thoại trong thư mục của tài khoản đích |
| `ai-sdlc-sync switch --to claude2` | Như trên, chọn hẳn tài khoản đích | như trên |
| `ai-sdlc-sync` | Cập nhật core, marketplace và plugin của cả hai tài khoản | Plugin của hai tài khoản, `git pull` core |
| `ai-sdlc-sync status` | Version của từng tài khoản và từng project | chỉ đọc |

## 4. Việc bạn phải bấm yes, và việc không ai làm được

**Bạn bấm yes** (hook hỏi, rồi ghi vào `decisions.log` nếu là lệnh `sdlc`):
- `gate --reset-baseline`, `baseline init --accept`;
- `rules confirm`, `specs confirm`;
- `e2e waive`, `e2e known-red`;
- `testdb refresh`, `testdb reset`;
- `night approve`;
- thêm dependency mới;
- các thao tác xoá dữ liệu hoặc code chưa lưu: `git reset --hard`, `git checkout .`, `git clean -f`, `git stash drop`, `prisma migrate reset`, `DROP`, `TRUNCATE`.

**Hook chặn hẳn với agent:**
- đọc `.env*`;
- `--no-verify`, `SKIP_SDLC_GATE`, đổi `core.hooksPath`;
- push hoặc merge vào nhánh protected;
- `git push -f` / `--force` (chỉ `--force-with-lease` trên nhánh feature của chính nó, khi bạn yêu cầu);
- sửa tay `ai-sdlc/.state/` hoặc `baseline.env`;
- `review mark` từ agent không phải gatekeeper;
- k6 bắn vào host ngoài `SDLC_PERF_HOSTS`;
- trong night run: push, tạo PR, merge, khởi động night khác.

`SKIP_SDLC_GATE=1 git push` là công tắc khẩn cấp của **bạn**: bạn có thể dùng, agent thì không.

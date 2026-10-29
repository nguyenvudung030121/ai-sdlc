# Nâng cấp project đã init bằng bản cũ (≤ 0.9) lên 0.12

Project đã init vẫn chạy được với bản mới mà không phải đổi gì: setting nào thiếu thì tính năng đó giữ cách cũ (ví dụ thiếu `TEST_SCOPED` thì G5 chạy cả suite).
Các bước dưới đây để bật các tính năng mới.

## 1. Cập nhật plugin và core (một lần cho mỗi máy)

Cách nhận mọi bản mới, kể cả tự update từ GitHub: [update.vi.md](update.vi.md).

```bash
# core — thư mục SDLC_CORE trong ai-sdlc/sdlc.config.sh (bản clone repo ai-sdlc của bạn)
cd <SDLC_CORE> && git checkout main && git pull

# plugin (skills, agents, hooks) — Claude Code chạy plugin từ cache theo version
claude plugin marketplace update ai-sdlc-custom
claude plugin update ai-sdlc@ai-sdlc-custom --scope local   # scope bạn đã dùng khi install
```

Khởi động lại Claude Code trong project. Hai dòng đầu của `bash ai-sdlc/bin/sdlc doctor` (từ 0.15.1) cho biết version của core (script) và của plugin
Claude Code đã cài cho project (skills, agents, hooks). Hai bản lệch nhau thì dòng `plugin:` ghi lệnh cần chạy.

## 2. Thêm các setting mới vào config: `sdlc upgrade`

Tại thư mục project:

```bash
bash ai-sdlc/bin/sdlc upgrade           # chỉ xem đề xuất, chưa ghi gì
bash ai-sdlc/bin/sdlc upgrade --apply   # ghi các dòng đó vào cuối ai-sdlc/sdlc.config.sh
```

Lệnh đọc config và `package.json` của từng app, rồi đề xuất những dòng còn thiếu. Nó không bao giờ sửa dòng đã có, và chạy lại lần nữa thì báo `config is up to date`.

| Setting | Bản | Tác dụng |
|---|---|---|
| `APP_<app>_TEST_SCOPED` | 0.10 | G5 chỉ chạy test liên quan tới file đã sửa (jest `--findRelatedTests`, vitest `related`, flutter `{tests}`) |
| `APP_<app>_TEST_ALL_RE` | 0.10 | Đổi dependency, config test, `schema.prisma`… thì chạy cả suite |
| `APP_<app>_TEST_FILES` | 0.10 | Chỉ khi `TEST` là npm script: cách chạy vài file test (dùng để so lỗi với base) |
| `APP_<app>_START`, `_START_URL` | 0.12 | Lệnh bật dev server của app, và URL trả lời khi server đã lên |
| `SDLC_E2E_START="agent"` | 0.12 | Lúc VERIFY, agent tự bật server còn tắt (`sdlc e2e up`) thay vì dừng chờ bạn |

Sau khi `--apply`, mở `ai-sdlc/sdlc.config.sh` và kiểm tra hai thứ:
- **Port trong `_START_URL`:** sửa lại nếu khác thực tế. Phần *notes* sẽ nhắc app nào chưa có URL, thường là backend; thêm vào để `e2e up` chờ đúng server đó.
- **Lệnh `_START`:** phải là lệnh bạn vẫn dùng để chạy dev, ví dụ `npm run start:dev`.

Rồi chạy `bash ai-sdlc/bin/sdlc doctor` để xem lại.

Bạn cũng có thể nhờ agent làm bước này: *"chạy sdlc upgrade, cho tôi xem rồi apply"*.

## 3. (Tuỳ chọn) DB test riêng cho e2e — 0.11

Nếu `doctor` ghi `db=local` và bạn muốn e2e không ghi vào DB dev, gõ trong Claude Code:

```
/ai-sdlc:testdb
```

Agent cho bạn xem kế hoạch, hỏi rồi mới tạo DB. Lệnh này cũng ghi `APP_<backend>_START` và `SDLC_E2E_START` nếu chưa có. Chi tiết: `docs/test-db.vi.md`.

## 4. Những gì tự có, không cần config

- **Bấm Yes thay vì gõ lệnh:** waive e2e, confirm rules/specs, `--reset-baseline`, làm sạch DB test, các lệnh xoá dữ liệu. Agent chạy lệnh, Claude Code hiện hộp Yes/No.
- **Decision log** `ai-sdlc/decisions.log`: xem bằng `bash ai-sdlc/bin/sdlc log`. `sdlc status` cũng hiện số quyết định trên branch.
- **G5 so test fail với merge base:** test đã fail sẵn trên `dev`/`main` chỉ WARN, kèm tên người sửa file cuối.
- **`gate --fast` khi chưa stage gì** kiểm tra diff của branch thay vì báo "blind gate".

## 4b. Lên 0.14: test theo thời gian suite, review 3 nhóm, `sdlc ready`

- **Không cần thêm setting.** `SDLC_SUITE_BUDGET` mặc định 300 giây. Lần `gate --full` đầu tiên của mỗi app sẽ chạy cả suite một lần để đo thời gian.
  Suite nhanh hơn ngân sách thì lần nào cũng chạy cả suite. Chậm hơn thì chạy test liên quan, trừ khi có tín hiệu cần chạy hết.
  Muốn đổi ngân sách: thêm `SDLC_SUITE_BUDGET=<giây>` vào `ai-sdlc/sdlc.config.sh` (`off` = giữ cách cũ).
- **Cài lại git hook** để `git push` kiểm tra `sdlc ready` (code đã qua gate `--full` và đã review):
  `bash ai-sdlc/bin/sdlc install-git-hooks`. `sdlc doctor` và `sdlc upgrade` báo nếu hook còn là bản cũ.
  Đẩy code đang làm dở lên: `SKIP_SDLC_GATE=1 git push` (chỉ người dùng, agent không làm được).
- Review dừng sau 3 vòng BLOCK (`SDLC_REVIEW_MAX_ROUNDS`) và hỏi bạn.

## 5. Cho CI hoặc agent chạy theo lịch

Nơi không có ai bấm Yes: đặt `SDLC_ASK_MODE=deny` trong env. Mọi câu hỏi Yes/No khi đó thành từ chối, nên agent không bị treo.

## Kiểm tra nhanh sau khi nâng cấp

```bash
bash ai-sdlc/bin/sdlc doctor    # version core / plugin, TEST_SCOPED / START của từng app, "servers started by: agent", SDLC_SUITE_BUDGET, git hook pre-push
bash ai-sdlc/bin/sdlc status    # tests: cách G5 sẽ chạy từng app · ready: branch đã sẵn sàng push chưa
bash ai-sdlc/bin/sdlc e2e up    # bật server cho e2e (agent sẽ tự làm lúc VERIFY)
bash ai-sdlc/bin/sdlc e2e check # ready (frontend)
bash ai-sdlc/bin/sdlc e2e down  # tắt những gì e2e up đã bật
```

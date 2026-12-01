# Audit: tìm cái sai trong code đang có, và nợ kỹ thuật đã ghi lại

`/ai-sdlc:audit` đọc code hiện có và nói cái gì sai, cái gì rủi ro, nên sửa cái nào trước. Lệnh này không sửa gì và không chặn gì.

## Khác gì các lệnh khác

| Lệnh | Câu hỏi nó trả lời | Kết quả |
|---|---|---|
| gatekeeper | **Thay đổi này** đã sẵn sàng chưa? | PASS hoặc BLOCK cho diff của nhánh |
| `/ai-sdlc:survey` | Sản phẩm đang **làm gì**? | Specs (draft), mỗi dòng kèm `file:line` |
| `/ai-sdlc:audit` | Code **đang có** sai hoặc rủi ro ở đâu, sửa gì trước? | Tối đa 20 finding xếp hạng, mỗi finding kèm cách sửa nhỏ nhất |

Survey tạo ra thước đo, audit dùng thước đo đó. Spec bạn đã **confirm** là bằng chứng mạnh nhất: code trái với một dòng spec confirmed là `[wrong-behavior]`, và dòng spec đó là bằng chứng.
Project nào đã survey và đã confirm spec thì audit chính xác hơn.

## Nguyên tắc
- **Chỉ đọc.** Không chạy test, build, server, migration hay cài đặt gì. File duy nhất được ghi là báo cáo `ai-sdlc/audit/<ngày>-<phạm vi>.md`
  (cục bộ, không vào git). Cuối lượt, lệnh tự kiểm `git status` phải giống hệt lúc bắt đầu.
- **Map trước, tìm sau.** Trước tiên lệnh tìm entry point, đường đi của dữ liệu (vào, lưu, ra) và tải dự kiến (README, config deploy, cron, queue).
  Không tìm thấy tải thì lệnh ghi rõ là giả định.
- **Thứ tự tìm:** bug → rủi ro (security, mất dữ liệu) → tải → test thiếu → tốc độ → code thừa.
- **Mỗi finding phải có trường hợp cụ thể** ("input này cho ra kết quả sai này"), và lệnh phải chắc trên 80% mới ghi. Không góp ý style, không "nên cân nhắc".
- **Dùng nhãn của gatekeeper:** must-fix (`[wrong-behavior]` `[security]` `[data-loss]` `[broken-contract]`), `[should-fix]`, `[note]`.
  Mỗi finding có bốn phần: đây là gì · sai thế nào · sửa nhỏ nhất · bỏ qua thì sao.

## Cách chạy
Mở Claude Code trong thư mục project, rồi gõ:

| Lệnh | Làm gì |
|---|---|
| `/ai-sdlc:audit backend` | Audit một thư mục (một app hoặc một module). Nên bắt đầu bằng cách này. |
| `/ai-sdlc:audit` | Cả project. Project có nhiều app thì lệnh đề xuất làm một app trước (app mà sai thì tốn kém nhất), các app còn lại để lượt sau. |

Cuối báo cáo có các dòng:
- `Verdict:` ổn, hay nên sửa finding nào trước.
- `Shortcuts:` số `shortcut:` đã ghi, bao nhiêu cái đã vượt giới hạn, bao nhiêu cái không ghi khi nào nâng cấp.
- `Not read:` phần chưa đọc tới.
- `Left out:` số finding nhỏ bị bỏ ra ngoài danh sách 20.

## Biến finding thành việc
- **Từng cái một, ban ngày:** nói với agent "fix finding 2 of `ai-sdlc/audit/<file>`". Trường hợp cụ thể của finding trở thành test RED, rồi agent chạy workflow như mọi task.
- **Nhiều cái, ban đêm:** gõ `/ai-sdlc:night`, rồi nói "audit findings 2, 5". Night lấy các finding đó từ báo cáo mới nhất và nháp mỗi finding thành một task.
  Goal là cách sửa, Acceptance là trường hợp cụ thể viết thành test. Các câu hỏi INTAKE vẫn được hỏi bạn trước khi đi ngủ, như mọi task khác.

## Nợ kỹ thuật: comment `shortcut:` và `sdlc debt`
Khi agent cố ý làm tắt và biết rõ giới hạn (map trong bộ nhớ thay cho store dùng chung, page size cố định, chỉ chạy một instance), nó ghi một comment:

```js
// shortcut: in-memory map, move to Redis when a second instance runs
```

Dạng chuẩn: `shortcut: <giới hạn>, <khi nào nâng cấp>`. Nếu `ai-sdlc/project.md` có quy tắc comment riêng (mục Conventions → Comments) thì quy tắc đó thắng.

Xem toàn bộ danh sách:

```bash
bash ai-sdlc/bin/sdlc debt            # cả project
bash ai-sdlc/bin/sdlc debt backend    # một thư mục
```

Mỗi marker một dòng, `file:dòng` đứng đầu. Marker không ghi điều kiện nâng cấp (không có phần sau dấu phẩy) bị đánh dấu `no-trigger`.
Đây là những cái dễ nằm đó mãi vì không ai nhớ. Lệnh chỉ đọc. Nó bỏ qua file trong `.gitignore`, thư mục `ai-sdlc/` và file Markdown,
nhưng vẫn quét file chưa commit.

Gatekeeper và audit coi một `shortcut:` có ghi giới hạn là **quyết định đã chủ ý**, không phải lỗi, trừ khi tải dự kiến đã vượt giới hạn đó.
Một `shortcut:` mới thêm mà không ghi giới hạn hoặc điều kiện nâng cấp thì gatekeeper báo `[should-fix]`.

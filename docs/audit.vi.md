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
- **Phần security** theo `skills/audit/references/security.md`: entry point nào ai gọi được, các lỗi hiển nhiên (secret commit, debug mode, open redirect…),
  logic nghiệp vụ (bỏ bước, chạy lại, lỗi giữa chừng), tính năng bị dùng sai mục đích (export, import, search), entry point mobile.
  Một finding `[security]` phải nêu đủ: ai, gửi gì, thiếu kiểm tra nào, dữ liệu hoặc hành động của ai, hậu quả. Thiếu thì chỉ là `[note]`;
  điều quyết định nằm ngoài repo (backend, manifest sau merge, deploy) thì là `[note] cần kiểm tra: …`.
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

## Agent tự hỏi trước task (từ 0.28.0)
Khi bắt đầu một task **FULL** hoặc **sửa bug**, agent chạy `sdlc audit offer <các file sẽ chạm>` ở bước INTAKE. Lệnh này quyết định bằng luật cố định:

| Lệnh trả về | Khi nào | Agent làm gì |
|---|---|---|
| `skip` | Bạn đã tắt (`SDLC_AUDIT_OFFER=off`), đã trả lời trên nhánh này, hoặc không có ai để hỏi (night run, `claude -p`) | Không hỏi, làm tiếp |
| `report <file>` | Đã có báo cáo audit dưới 30 ngày (`SDLC_AUDIT_FRESH_DAYS`) phủ các file này | Không audit lại. Đọc các finding nằm trong file task sẽ chạm |
| `offer <thư mục>` | Các trường hợp còn lại | Hỏi bạn một câu |

Câu hỏi có ba lựa chọn: **audit thư mục đó trước** (chỉ đọc, vài phút) · **bỏ qua lần này** · **không hỏi nữa trong project này**
(agent ghi `SDLC_AUDIT_OFFER=off` vào config). Câu trả lời được ghi vào `sdlc log`, nên khi làm tiếp task bạn không bị hỏi lại.

Sau khi audit (hoặc khi đã có báo cáo mới):
- Finding nằm **trong file task sẽ chạm**: agent liệt kê và hỏi bạn gộp cái nào vào task. Agent khuyên gộp mọi must-fix, vì task đang xây trên đúng đoạn code đó.
  Mỗi finding được gộp thành một tiêu chí (AC), và trường hợp lỗi cụ thể của nó thành test RED. Gộp vào có thể nâng level của task.
- Finding **ở chỗ khác**: giữ trong báo cáo, không sửa trong task này. Dùng sau cho night run hoặc task khác.
- Task LIGHT thêm tính năng và MICRO: không hỏi. Bạn vẫn tự gọi `/ai-sdlc:audit` được bất cứ lúc nào.
- Night run: lúc lập plan buổi tối, agent hỏi **một lần cho cả plan**. Trong đêm không hỏi; báo cáo mới (nếu có) chỉ là thông tin tham khảo, agent không tự gộp finding.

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

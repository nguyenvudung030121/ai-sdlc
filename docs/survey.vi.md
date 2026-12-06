# Survey: cho SDLC học toàn bộ hệ thống

Bình thường, specs (sản phẩm làm gì) được ghi dần trong lúc làm task. `/ai-sdlc:survey` thì đọc toàn bộ source một lần, viết specs cho mọi module,
để task sau bắt đầu từ dữ kiện có sẵn — đặc biệt khi **phân tích SRS, lập plan hay hỏi nghiệp vụ**, agent sẽ đọc `ai-sdlc/specs/index.md` và các spec module liên quan trước để đối chiếu nghiệp vụ & khoanh vùng `paths:`, rồi mới kiểm chứng chi tiết trong codebase ở đúng các `paths:` đó thay vì quét mù cả repo.

## Nguyên tắc
- **Code đang chạy là chuẩn.** Tài liệu trong repo (vd. `backend/documents/`, `.kiro/specs/`) chỉ được đọc khi code không rõ, và được ghi lại ở dòng
  `docs:` của spec để lần sau tra thêm. Không chép tài liệu thành dữ kiện.
- **Chỉ ghi trong `ai-sdlc/`** (cục bộ, không vào git của team). Không sửa code, test, tài liệu hay config. Cuối lượt chạy, lệnh tự kiểm `git status`
  phải y như lúc bắt đầu.
- **Có conflict thì hỏi bạn**, mỗi lượt tối đa 4 câu. Conflict gồm: code lệch tài liệu, backend và client validate khác nhau, ý đồ nghiệp vụ không rõ.
  Câu trả lời của bạn thành dòng `[user <ngày>]` trong spec. "Code sai" thì thành bug trong `ai-sdlc/queue.md` (chưa sửa gì).
  "Tài liệu cũ" thì được ghi vào *Open questions* của spec (tài liệu không bị đụng tới).
- Mọi spec là **draft** cho tới khi bạn confirm. Draft chỉ là gợi ý; spec đã confirm thì ràng buộc agent và gatekeeper.

## Cách chạy
Mở Claude Code trong thư mục project, rồi gõ:

| Lệnh | Làm gì |
|---|---|
| `/ai-sdlc:survey map` | Chỉ lập bản đồ module (mỗi app một scout, chạy song song) và hỏi bạn duyệt. Chưa nghiên cứu module nào. |
| `/ai-sdlc:survey <module>` | Nghiên cứu một module, vd. `backend-facility`. Module đã làm rồi thì làm lại. Dùng để chạy thử trước. |
| `/ai-sdlc:survey resume` | Làm tiếp các module còn `todo` (sau khi bị ngắt, hết lượt, hay mở session mới). |
| `/ai-sdlc:survey` | Cả hệ thống: lập bản đồ, bổ sung rules còn trống, rồi nghiên cứu từng module (mỗi lượt tối đa 5 surveyor song song). |

Xem tiến độ: `bash ai-sdlc/bin/sdlc specs survey` (`todo` / `done <ngày>` cho từng module).
Xem một spec áp vào đường dẫn nào: `bash ai-sdlc/bin/sdlc specs <đường dẫn>`.

## Tên module
Mỗi feature trên mỗi app là một spec riêng, tên `<app>-<feature>`, vd. `backend-facility`, `frontend-facility`, `mobile_app-facility`.
Các spec cùng feature nhắc tới nhau. Thư mục kỹ thuật dùng chung (utils, config, code sinh ra) không phải module: rules đã mô tả chúng.

## Sau khi chạy xong
1. Đọc các spec trong `ai-sdlc/specs/`, nhất là mục *Open questions*.
2. Confirm những module bạn đã đọc: agent chạy `bash ai-sdlc/bin/sdlc specs confirm <module>`, bạn bấm đồng ý trong hộp thoại.
3. Xem `ai-sdlc/queue.md` để biết các bug survey phát hiện, khi nào muốn sửa thì giao như một task bình thường.

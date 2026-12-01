# Night run: giao việc buổi tối, đọc báo cáo buổi sáng

Night run chạy một danh sách task khi bạn không ngồi máy. Mọi câu hỏi được hỏi trước khi bạn đi ngủ. Trong đêm, agent tự chọn những gì plan còn để ngỏ; việc thuộc quyền của bạn thì agent bỏ phần đó và ghi lại. Sáng ra bạn đọc báo cáo, quyết các mục còn chờ, rồi tự push.

## 1. Buổi tối: lập plan và duyệt

1. Gõ `/ai-sdlc:night` và kể các task theo thứ tự muốn chạy. Task có thể lấy từ báo cáo audit: nói "audit findings 2, 5", agent sẽ đọc các finding đó trong `ai-sdlc/audit/` và nháp mỗi finding thành một task ([audit.vi.md](audit.vi.md)).
2. Với từng task, agent làm INTAKE ngay lúc này: đọc rules, specs và code, chọn level, gắn mỗi tiêu chí xong với một test, viết plan. Plan được ghi vào `ai-sdlc/night/plan.md`, mỗi task một mục `## <ID> <tiêu đề>`.
3. Agent hỏi bạn **mọi câu mà ban đêm nó sẽ phải hỏi**: quy tắc nghiệp vụ còn mơ hồ, lựa chọn không có phương án tốt rõ ràng. Câu trả lời ghi vào "Decided before the night".
4. Agent nói rõ phần nào **không làm được ban đêm**, vì hook sẽ chặn khi không có ai bấm yes: thêm dependency, nới baseline, bỏ e2e, xoá database, confirm rules hay specs. Bạn làm phần đó luôn bây giờ, hoặc chấp nhận để task bỏ phần đó và ghi lại. Nếu e2e cần server mà agent không tự bật được, bạn bật trước khi đi ngủ.
5. Bạn đọc toàn bộ plan rồi bấm yes ở `sdlc night approve`. Sửa plan sau đó thì phải duyệt lại.

## 2. Bắt đầu

Bảo agent "start night run" (hoặc `/ai-sdlc:night start`). Lệnh `sdlc night start` kiểm tra plan đã được duyệt đúng như hiện tại, working tree sạch, rồi chạy nền. Đóng chat thì nó vẫn chạy.

Trước khi đi ngủ:
- Cắm sạc và mở nắp máy. `caffeinate` chỉ ngăn máy ngủ vì để lâu không dùng, không ngăn được khi gập nắp.
- Kiểm tra login còn hạn qua đêm: `claude auth status`.

Xem tiến độ bằng `sdlc night status`. Dừng bằng `sdlc night stop`: task đang chạy làm nốt, không mở task mới. Dùng `--now` để dừng cả task đang chạy; phần đã làm được giữ trong một commit WIP.

## 3. Trong đêm

- Mỗi task có một branch riêng, tách từ base vừa được pull, và chạy trong một phiên `claude -p` mới theo workflow `ai-sdlc:run`.
- Plan còn để ngỏ một lựa chọn (cách làm, đặt tên, chi tiết phạm vi): agent chọn phương án nó khuyên dùng và ghi `sdlc log agent`.
- Việc thuộc quyền của bạn: agent bỏ phần đó, ghi `sdlc log ask "<bạn cần quyết gì>" "<tôi đã làm gì thay>"`, rồi làm nốt phần còn lại.
- Không push, không tạo PR, không merge. Hook chặn những việc này suốt đêm.
- Runner, chứ không phải agent, chấm kết quả từng task:

| Kết quả | Nghĩa |
|---|---|
| `done` | `sdlc ready` báo yes: gate xanh và đã được review, đã commit |
| `not-ready` | Code đã có nhưng gate chưa xanh hoặc chưa được review. Phần đã làm nằm trong một commit WIP |
| `stopped` | Chạm giới hạn thời gian, số turn hoặc tiền của task |
| `no-change` | Agent không thay đổi gì |
| `failed` | claude báo lỗi, hoặc agent rời khỏi branch của task |
| `skipped` | Đêm đã kết thúc trước khi đến task này |

Đêm kết thúc sớm khi: claude không chạy được (hết login, hết hạn mức), có người sửa working tree, plan bị đổi, bạn gõ `night stop`, quá giờ `SDLC_NIGHT_UNTIL`, hoặc chi phí ước tính chạm `SDLC_NIGHT_TOTAL_USD`.

## 4. Buổi sáng

Gõ `/ai-sdlc:night morning`, hoặc tự đọc `ai-sdlc/night/report.md`.
- **Needs you** đứng đầu: các task chưa `done` kèm lý do, và các câu hỏi agent để lại cho bạn.
- Mỗi task có: kết quả, những gì agent tự quyết, branch kèm số dòng thay đổi, và lệnh `claude --resume <session>` để mở lại đúng cuộc hội thoại đêm qua.
- Dòng **Not checked** (nếu có) là những gì agent không kiểm tra được và rủi ro đi kèm, lấy từ status card của nó. Ví dụ: `iOS build (no simulator here) — the prompt may not show`.
  Task `done` mà có dòng này thì bạn tự kiểm tra phần đó trước khi push.
- Muốn sửa một task: checkout branch của nó rồi làm tiếp như bình thường. Task `done` thì bạn push và tạo PR.

## Giới hạn (trong `ai-sdlc/sdlc.config.sh`, không ghi thì dùng mặc định)

| Biến | Mặc định | Nghĩa |
|---|---|---|
| `SDLC_NIGHT_TASK_MINUTES` | 120 | Thời gian tối đa cho mỗi task |
| `SDLC_NIGHT_TASK_TURNS` | 400 | `--max-turns` cho mỗi task |
| `SDLC_NIGHT_TASK_USD` | 15 | `--max-budget-usd` cho mỗi task (claude tự ước tính theo giá list) |
| `SDLC_NIGHT_TOTAL_USD` | 60 | Không mở task mới khi tổng chi phí ước tính của đêm chạm mức này (`off`: không giới hạn) |
| `SDLC_NIGHT_UNTIL` | không có | Không mở task mới sau giờ này (HH:MM) |
| `SDLC_NIGHT_MODEL` | model mặc định của Claude Code | `--model` |

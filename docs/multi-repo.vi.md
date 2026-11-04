# Nhiều repo trong một folder (ví dụ Android + iOS)

Trường hợp: một folder chứa hai repo, mỗi repo có git riêng, còn bản thân folder không phải repo.

```
ipc/                 ← không phải git repo
├── CLAUDE.md        ← ghi chú chung cho cả hai bên (tuỳ chọn)
├── ipc_v2/          ← repo Android, có ai-sdlc/ riêng
└── ipc_ios/         ← repo iOS, có ai-sdlc/ riêng
```

Mỗi repo là một project ai-sdlc riêng, với config, baseline, rules, specs, branch, gate, review và PR riêng.
Từ 0.16.0, bạn có thể mở session ở folder cha để làm việc với cả hai repo, và các hook vẫn kiểm tra đúng repo.

## Cài đặt (một lần)

1. **Bật plugin ở folder cha.** Nếu plugin đã bật cho toàn user thì bỏ qua bước này. Nếu chưa:
   ```bash
   cd ipc && claude plugin install ai-sdlc@ai-sdlc-custom --scope local
   ```
2. **Init từng repo.** Có hai cách, chọn một:
   - Vào từng repo rồi chạy init: `cd ipc_v2`, chạy `/ai-sdlc:init`; sau đó làm lại với `ipc_ios`.
   - Chạy `/ai-sdlc:init` ở folder cha và chọn các repo cần setup. Init sẽ làm lần lượt từng repo, mọi bước đều chạy bên trong repo đó.

   Init hỏi riêng cho từng repo: integration branch, protected branches, tiền tố branch. Hai repo thường khác nhau ở những chỗ này.
3. **Tạo `ipc/CLAUDE.md` (tuỳ chọn).** Claude Code đọc file này cả khi session mở ở folder cha lẫn khi mở trong từng repo. Nên giữ ngắn, khoảng 20–40 dòng:
   - màn hình/module Android tương ứng với màn hình/module iOS nào,
   - API backend dùng chung,
   - những chỗ hai bên cố ý khác nhau.

## Làm một issue cần sửa cả hai bên

1. **Điều tra từ folder cha.** Mở session ở `ipc/`. Một session thấy được cả hai codebase để so sánh, tìm nguyên nhân và chốt một bộ acceptance criteria (AC) chung.
2. **Sửa lần lượt từng repo.** Agent làm xong pipeline của một repo rồi mới sang repo kia: branch → test → gate → review → PR. Repo thứ hai dùng lại cùng bộ AC.
   Lệnh git và `sdlc` chạy bên trong repo, ví dụ `cd ipc_ios && bash ai-sdlc/bin/sdlc gate --full`.
3. **Muốn chạy song song hai bên:** mở hai session, mỗi session ở một repo, và đưa cho cả hai cùng bộ AC.

Nên đặt tên branch giống nhau ở hai bên, ví dụ `feature/ev-cv-payment-first`, để dễ đối chiếu hai PR.

## Hook làm gì khi session mở ở folder cha

| Hook | Hành vi |
|---|---|
| SessionStart | liệt kê các project và branch hiện tại của từng project (branch nào protected thì ghi rõ) |
| Edit/Write, lint sau khi sửa | kiểm tra theo repo chứa file: protected branch, đọc rules trước, thêm dependency, file bất biến |
| Ghi file bằng shell (`>`, `tee`, `cp`, `sed -i`…) | cũng kiểm tra theo repo chứa file đích, kể cả đường dẫn `../repo-kia/…` |
| Stop | kiểm tra từng repo (e2e, review, gate) và ghi rõ repo nào còn việc dở |
| PreCompact | chụp trạng thái riêng cho từng repo; sau khi compact, SessionStart hiện lại các trạng thái đó |
| Ghi verdict của gatekeeper | gatekeeper ghi `Project: <folder>` dưới dòng `VERDICT:`, hook dựa vào đó để ghi verdict cho đúng repo |

Session mở bên trong một repo vẫn hoạt động như cũ. Nếu từ đó sửa file của repo kia, hook sẽ dùng rule của repo kia.

## Giới hạn

- Gate, review và PR luôn tính riêng từng repo. Không có lệnh gate nào chạy chung cho cả hai repo.
- Folder cha không có `ai-sdlc/` riêng. Rules và specs nằm trong từng repo; phần mô tả chung cho cả hai bên để trong `ipc/CLAUDE.md`.
- Hook chỉ tìm project nằm ngay dưới folder cha một hoặc hai cấp.

# Database riêng cho e2e — hướng dẫn

e2e chạy trên database mà backend **đang kết nối lúc chạy**. Mặc định đó là DB dev của bạn (`SDLC_E2E_DB="local"`), nên dữ liệu test lẫn vào dữ liệu bạn
đang dùng để phát triển. Hướng dẫn này cho e2e một database riêng (ví dụ `madison_e2e`), nằm cạnh DB dev trên cùng server.

Hỗ trợ tự động: app có Prisma (`postgresql`, `mysql`, `sqlite`, `sqlserver`, `cockroachdb`) và URL nằm trong file env của app (ví dụ `backend/.env`).
Stack khác: xem mục [Làm bằng tay](#làm-bằng-tay).

## Cách nó hoạt động

```
DB dev:   madison        ← backend chạy bình thường (npm run start:dev)
DB test:  madison_e2e    ← lúc VERIFY, agent bật backend trên DB này (`sdlc e2e up`, cùng port); e2e chỉ chạy khi backend ở chế độ này
```

- `sdlc testdb create` tạo `madison_e2e`, chạy migration, chạy seed, rồi ghi URL vào `backend/.env.e2e`. File này có quyền 600, không vào git và không bao giờ được in ra.
- `create` cũng ghi lệnh start (`APP_backend_START`) và `SDLC_E2E_START="agent"`. Từ đó, lúc VERIFY gate tự bật backend trên DB test (`sdlc e2e up`), ở port cũ,
  nên frontend không cần đổi gì. Việc agent bật server được ghi vào `ai-sdlc/decisions.log`.
- Trước mỗi lần chạy e2e, gate kiểm tra backend có đang chạy trên DB test không. Nếu backend dev của bạn đang giữ port, agent không tự tắt nó mà nhờ bạn tắt.
  Vì vậy e2e không bao giờ ghi vào DB dev.

## Trường hợp 1 — project mới, đang chạy `/ai-sdlc:init`

Ở bước e2e, agent hỏi e2e chạy trên dữ liệu nào:

- **Test database, tạo ngay (khuyên dùng)** — agent chạy `sdlc testdb create` và báo kết quả. Bạn không phải làm gì thêm.
- **Local dev DB** — giữ như cũ. Sau này vẫn chuyển được, xem trường hợp 2.

## Trường hợp 2 — project đã init, đang dùng DB local

Trong Claude Code, tại thư mục project:

```
/ai-sdlc:testdb
```

Agent sẽ:
1. Cho bạn xem kế hoạch (`sdlc testdb plan`), ví dụ:
   ```
   backend: postgresql · DATABASE_URL from backend/.env
     dev DB:   postgresql://***@localhost:5432/madison
     test DB:  postgresql://***@localhost:5432/madison_e2e — not created yet
   ```
2. Hỏi bạn có tạo không, và tên DB.
3. Tạo DB, migrate, seed, cập nhật `ai-sdlc/sdlc.config.sh` (`SDLC_E2E_DB="dedicated"`, `SDLC_TESTDB_APPS="backend"`), rồi ghi lại quyết định.

Không muốn qua agent thì tự chạy:

```bash
bash ai-sdlc/bin/sdlc testdb plan
bash ai-sdlc/bin/sdlc testdb create backend            # hoặc: create backend <tên_db>
```

## Hằng ngày

| Việc | Lệnh |
|---|---|
| Chạy e2e | không cần làm gì: lúc VERIFY agent tự bật (`sdlc e2e up`). Chỉ cần tắt backend dev nếu nó đang chạy |
| Bật tay (khi muốn tự test) | `bash ai-sdlc/bin/sdlc e2e up` |
| Quay lại phát triển trên DB dev | `bash ai-sdlc/bin/sdlc e2e down`, rồi bật backend như bình thường |
| Kiểm tra backend có đang ở DB test không | `bash ai-sdlc/bin/sdlc testdb check` |
| Chạy một lệnh một lần trên DB test (script, truy vấn) | `bash ai-sdlc/bin/sdlc testdb run backend -- node script.js`. Lệnh này không được tính là server: `testdb check` vẫn thấy server đang chạy. Bật server bằng lệnh khác lệnh start của app: thêm `--server` (`testdb run backend --server -- <lệnh>`) |
| Dữ liệu test bị rác, muốn làm sạch | nhắn agent "làm sạch DB test": agent chạy `sdlc testdb refresh backend`, bạn bấm **Yes** ở hộp xác nhận (xoá, migrate và seed lại DB test; có ghi log). Với PostgreSQL, DB bị xoá hẳn rồi tạo lại, nên không được có gì đang kết nối tới nó: server e2e đang chạy thì tắt trước bằng `sdlc e2e down` |
| Muốn mỗi lần chạy e2e đều bắt đầu từ DB sạch | đặt `SDLC_TESTDB_RESET="run"`, xem mục [Mỗi lần chạy e2e bắt đầu từ DB sạch](#mỗi-lần-chạy-e2e-bắt-đầu-từ-db-sạch) |
| Sau khi pull migration mới | không cần làm gì: `sdlc e2e up` tự áp các migration còn thiếu trước khi bật server (không xoá dữ liệu). Làm tay: `bash ai-sdlc/bin/sdlc testdb migrate backend` |

Server do `sdlc e2e up` bật vẫn chạy sau khi task xong, để lần VERIFY sau nhanh hơn. Agent nhắc điều này khi bàn giao.
Nếu code của app đã đổi kể từ lúc server đó được bật (không tính file test và tài liệu), `sdlc e2e up` và `e2e run` tự khởi động lại nó, để e2e không test bản build cũ.
Server tự nạp lại code (watch mode: `--watch`, `nodemon`, `next dev`, `vite` …) thì được để yên. Lệnh start không thuộc các dạng trên mà vẫn tự nạp lại code:
đặt `APP_<app>_START_RELOADS="yes"`.

## Mỗi lần chạy e2e bắt đầu từ DB sạch

Mặc định DB test giữ lại những gì các lần chạy trước để lại. Spec nào quên dọn dữ liệu, hoặc chết giữa chừng, thì rác tích dần và làm spec khác fail.
Đặt trong `ai-sdlc/sdlc.config.sh`:

```bash
SDLC_TESTDB_RESET="run"
```

Từ đó, trước mỗi lần chạy e2e (và trước khi chạy lại riêng các spec vừa fail), gate làm như sau:
1. Tắt server backend do `sdlc e2e up` bật trên DB test, vì PostgreSQL không cho xoá một DB đang có kết nối.
2. Chạy `sdlc testdb reset backend`: DB test được thay bằng một bản sao của DB mẫu `<db test>_tpl` (ví dụ `madison_e2e_tpl`), mất khoảng 1–2 giây.
   DB mẫu được dựng một lần (migrate + seed), các lần sau chỉ áp thêm migration còn thiếu. Bản sao được tạo dưới tên `<db test>_next` rồi mới đổi tên,
   nên nếu tạo bản sao lỗi thì DB test vẫn giữ nguyên như cũ.
3. Bật lại server trên bản sao đó, rồi mới chạy spec.

Lưu ý:
- Chỉ hỗ trợ PostgreSQL (dùng database template).
- Mỗi lần chạy mất thêm thời gian khởi động lại backend.
- Nếu còn kết nối khác tới DB test (server bạn tự bật, TablePlus, psql …), gate không reset được. Khi đó e2e vẫn chạy trên DB như cũ, kèm cảnh báo `the test DB was not reset`.
- `sdlc testdb refresh` xoá luôn DB mẫu. Lần reset sau sẽ dựng lại DB mẫu từ migration và seed hiện tại, ví dụ sau khi bạn sửa seed.
- Spec vẫn phải tự dọn dữ liệu nó tạo ra, vì các spec trong cùng một lần chạy dùng chung bản sao đó (Playwright chạy song song nhiều file).
- Muốn reset tay, nhắn agent; agent chạy `sdlc testdb reset backend` và bạn bấm **Yes**.

## DB riêng cho integration test (`--int`)

Integration test của backend (G11: gọi API thật qua route → guard → validation → service → DB) dùng một DB riêng, tách khỏi DB e2e để hai bộ test không đụng dữ liệu của nhau.

| Việc | Lệnh |
|---|---|
| Tạo một lần | `bash ai-sdlc/bin/sdlc testdb create backend --int` — tạo `<db dev>_int`, migrate, seed, ghi `backend/.env.int` và `APP_backend_INT_DB=testdb`. Không đổi cấu hình e2e |
| Chạy integration test | không cần làm gì: `gate --full` (G11) tự áp migration còn thiếu rồi chạy cả suite. Không cần bật server |
| Chạy tay một file | `bash ai-sdlc/bin/sdlc testdb run backend --int -- npx jest --config test/jest-int.json <file>` |
| Sau khi pull migration mới | không cần làm gì: G11 chỉ áp migration còn thiếu, không có thì không làm gì. Làm tay: `bash ai-sdlc/bin/sdlc testdb migrate backend --int` |
| Làm sạch | nhắn agent "làm sạch DB integration": agent chạy `sdlc testdb refresh backend --int`, bạn bấm **Yes** |

Khi nào bắt buộc phải có integration test: xem `skills/run/references/test-layers.md` (I1–I7). Thiếu thì G11 chỉ cảnh báo (WARN), gatekeeper quyết định.

## An toàn

- Chỉ tạo DB trên máy local (`localhost`, `127.0.0.1`, `::1`, `host.docker.internal`). Server test khác phải được thêm vào `SDLC_TESTDB_HOSTS`.
- Từ chối nếu tên DB test trùng tên DB dev.
- Không bao giờ xoá gì, trừ `refresh` sau khi bạn bấm Yes, và lệnh đó chỉ tác động lên DB test ghi trong `.env.e2e`.
- Mật khẩu không xuất hiện trong output. Agent không đọc file `.env*`.

## Lỗi thường gặp

| Thông báo | Nghĩa là | Làm gì |
|---|---|---|
| `no env file defines DATABASE_URL` | URL không nằm trong `<app>/.env` | đặt `APP_backend_DB_ENV_FILE="backend/.env.development"` trong config |
| `… is empty or built from other variables` | URL ghép từ biến khác (`${DB_HOST}`…) | làm bằng tay, hoặc ghi URL đầy đủ vào file env |
| `refused: the database host … is not local` | DB dev nằm trên server khác | thêm host vào `SDLC_TESTDB_HOSTS` nếu đó là server test |
| `migrating the test DB failed` | DB server tắt, sai quyền, hoặc migration lỗi | đọc các dòng kèm theo, sửa rồi chạy lại `create` |
| `no seed script` | project chưa có `prisma.seed` | e2e phải tự tạo dữ liệu nó cần (trong setup của test) |
| `… does not run on the test DB — the dev backend server holds the port` | backend dev của bạn đang giữ port | tắt nó; agent bật lại trên DB test |
| `N connection(s) to <db> — a server or a database client still uses it` | `refresh`/`reset` cần DB không có kết nối nào | `sdlc e2e down`, đóng TablePlus/psql đang mở DB test, rồi chạy lại |
| `the test DB was not reset, e2e runs on it as it is — …` | bật `SDLC_TESTDB_RESET=run` nhưng lần này không reset được (lý do nằm cuối dòng) | sửa theo lý do; lần chạy này dùng DB như cũ |

## Làm bằng tay

Dùng khi không có Prisma hoặc URL không đọc được:

1. Tạo DB cạnh DB dev, chạy migration và seed bằng công cụ của project, trỏ vào DB mới.
2. Ghi biến DB cho nó vào `<app>/.env.e2e`, và thêm `/<app>/.env.e2e` vào `.git/info/exclude`.
3. Trong `ai-sdlc/sdlc.config.sh`:
   ```bash
   SDLC_E2E_DB="dedicated"
   SDLC_TESTDB_APPS="backend"
   APP_backend_START="<start command>"
   APP_backend_START_URL="http://localhost:3001/api"
   SDLC_E2E_START="agent"
   ```
4. `sdlc e2e up` bật server qua `sdlc testdb run`. Lệnh này nạp `<app>/.env.e2e` cho mọi stack.

# Hai tài khoản Claude: đổi tài khoản giữa task khi hết token

Bạn dùng hai tài khoản Claude Code trên cùng một máy:
- `claude`: thư mục `~/.claude`;
- `claude2`: thư mục `~/.claude-acc2`, mở bằng alias `claude2='CLAUDE_CONFIG_DIR=$HOME/.claude-acc2 claude'`.

Khi một tài khoản hết token giữa task, bạn chuyển hội thoại đó sang tài khoản kia và làm tiếp.
Công cụ cho việc này: `tools/ai-sdlc-sync.sh`, gọi tắt là `ai-sdlc-sync`.

## Đổi tài khoản giữa task (dùng nhiều nhất)

```bash
cd <thư mục project>
ai-sdlc-sync switch
```
1. **Thoát** session của tài khoản đang hết token trước. Hai session cùng ghi vào một hội thoại một lúc sẽ làm mất lượt.
2. Chạy `ai-sdlc-sync switch` trong thư mục project. Lệnh copy **hội thoại mới nhất** của project sang tài khoản kia (kèm thư mục subagent của nó),
   rồi in ra lệnh để mở lại, ví dụ:
   ```
   copied conversation 9bcf397b-…: claude -> claude2  (last turn 2026-12-01 16:18)
   resume it:  cd "/Users/…/gll_app_madison" && claude2 --resume 9bcf397b-…
   ```
3. Chạy đúng lệnh `resume it` đó, rồi gõ "tiếp tục". Agent còn nguyên đoạn hội thoại cũ.

Lệnh tự chọn chiều: hội thoại mới nhất đang ở tài khoản nào thì copy từ tài khoản đó sang tài khoản kia. Chiều về cũng dùng đúng lệnh này.

| Muốn | Lệnh |
|---|---|
| Chọn hẳn tài khoản đích | `ai-sdlc-sync switch --to claude2` (hoặc `--to claude`) |
| Project ở thư mục khác, không cần `cd` | `ai-sdlc-sync switch /đường/dẫn/project` |
| Ghi đè dù tài khoản đích đang có bản mới hơn | `ai-sdlc-sync switch --force` (cẩn thận: mất các lượt ở bản mới hơn) |

Lệnh **không ghi đè** khi tài khoản đích đang có bản mới hơn của chính hội thoại đó, ví dụ khi bạn đã làm tiếp ở bên kia rồi.

**Không đi theo khi đổi tài khoản:** memory của Claude Code. Mỗi tài khoản giữ memory riêng. Những gì task đã quyết và đã làm vẫn nằm trong
project (`sdlc log`, `sdlc progress` cho LIGHT, `PROGRESS.md` cho FULL, `ai-sdlc/.state/`), nên không mất. Không mở lại được hội thoại thì vẫn còn cách khác: mở project bằng tài
khoản kia và gõ `resume` (`/ai-sdlc:run resume`). Agent sẽ đọc lại nhánh, `sdlc progress` / `PROGRESS.md`, `sdlc status` và `sdlc log` để làm tiếp.

## Đổi qua lại giữa Claude Code và Antigravity / Gemini CLI khi hết token

Giữa Claude và Gemini không dùng chung định dạng hội thoại `.jsonl`, nhưng **không cần chạy lệnh sync nào ở terminal**:
1. Mọi trạng thái công việc của cả task **LIGHT** (`ai-sdlc/.state/progress.<nhánh>.md` qua `sdlc progress`) và **FULL** (`ai-sdlc/tasks/<ID>/PROGRESS.md`), kèm kết quả gate/review (`ai-sdlc/.state/`) và quyết định (`sdlc log`) đều nằm sẵn trong thư mục project.
2. Khi Claude bị rate limit giữa chừng, mở thẳng project bên **Antigravity IDE** (hoặc **Gemini CLI**) và gõ `/sdlc-run resume` (hoặc `resume`). Hook đầu phiên sẽ tự nhận ra task đang dở, đọc lại mục tiêu, mapping test, các hướng thử đã fail (`Tried and failed`) và làm tiếp ngay bước đó — chiều ngược lại từ Antigravity quay về Claude cũng gõ `/ai-sdlc:run resume` y hệt.

## Giữ hai tài khoản cùng version

```bash
ai-sdlc-sync           # cập nhật: core (chỉ khi đang ở main), rồi marketplace và plugin của cả hai tài khoản, cuối cùng in các version
ai-sdlc-sync status    # chỉ xem version, không đổi gì
```
Nên chạy `ai-sdlc-sync` khi có bản mới, hoặc ngay trước khi đổi tài khoản. `switch` cũng tự nhắc nếu hai tài khoản đang lệch version.

## Cài đặt (một lần cho mỗi máy)

1. Cả hai tài khoản cài plugin theo **scope user**. Plugin khi đó bật ở mọi project, nên mọi project đã `init` ai-sdlc đều có ở cả hai tài khoản:
   ```bash
   env -u CLAUDE_CONFIG_DIR claude plugin install ai-sdlc@ai-sdlc-custom --scope user
   CLAUDE_CONFIG_DIR=$HOME/.claude-acc2 claude plugin install ai-sdlc@ai-sdlc-custom --scope user
   ```
   Có bản cài scope local cũ thì gỡ đi, **sau khi** đã cài scope user ở cả hai tài khoản (`ai-sdlc-sync status` liệt kê chúng):
   `cd <project> && claude plugin uninstall ai-sdlc@ai-sdlc-custom --scope local`, làm cho từng tài khoản.
2. Đưa lệnh vào PATH:
   ```bash
   ln -sf /Users/Shared/dung_data/Android_Doc/mobile_project/ai-sdlc-custom/tools/ai-sdlc-sync.sh ~/.local/bin/ai-sdlc-sync
   echo "alias ai-sdlc-sync='bash ~/.local/bin/ai-sdlc-sync'" >> ~/.zshrc && source ~/.zshrc
   ```
3. Bật auto-update cho **mỗi** tài khoản: trong Claude Code gõ `/plugin`, vào tab **Marketplaces**, chọn `ai-sdlc-custom`, rồi chọn **Enable auto-update**.

Đổi được bằng biến môi trường: `AI_SDLC_ACC1` / `AI_SDLC_ACC2` (thư mục của hai tài khoản), `AI_SDLC_ACC1_CMD` / `AI_SDLC_ACC2_CMD` (lệnh
mở từng tài khoản), `AI_SDLC_CORE` (bản clone core, mặc định là repo chứa script), `AI_SDLC_PROJECTS` (nơi `status` tìm project).

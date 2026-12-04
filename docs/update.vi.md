# Cập nhật plugin cho project đang dùng

Dùng hai tài khoản Claude trên một máy (đổi tài khoản giữa task khi hết token): [two-accounts.vi.md](two-accounts.vi.md), một lệnh `ai-sdlc-sync` cập nhật cả hai.

Một project dùng ai-sdlc qua hai đường, và cả hai phải ở cùng một version:

| Thành phần | Chạy từ đâu | Gồm những gì |
|---|---|---|
| **core** | thư mục `SDLC_CORE` trong `ai-sdlc/sdlc.config.sh` | `sdlc` và gate (G0–G10), e2e, testdb, perf |
| **plugin** | bản Claude Code đã cài cho project, nằm trong cache theo version | skills, agents, hooks |

Hai dòng đầu của `bash ai-sdlc/bin/sdlc doctor` cho biết version của mỗi bên. Khi hai bản lệch nhau, dòng `plugin:` ghi lệnh cần chạy.

Mỗi bản mới được merge vào `main` sẽ có branch `version/<x.y.z>` và release `v<x.y.z>` trên GitHub. Nội dung thay đổi nằm trong `CHANGELOG.md`.

## Cách 1: cập nhật bằng tay mỗi lần có bản mới

Cách này dùng khi marketplace `ai-sdlc-custom` được add từ **thư mục local** (bản clone của repo). Đây là cách cài hiện tại.

```bash
# 1. core, đồng thời là nguồn của marketplace: luôn đứng ở main trước
cd <thư mục clone ai-sdlc-custom> && git checkout main && git pull

# 2. plugin: làm mới marketplace, rồi update trong từng project (scope local là theo từng project)
claude plugin marketplace update ai-sdlc-custom
cd <project> && claude plugin update ai-sdlc@ai-sdlc-custom --scope local
```

Sau đó, trong project:
- Khởi động lại Claude Code, hoặc gõ `/reload-plugins` trong session đang mở.
- `bash ai-sdlc/bin/sdlc doctor` phải hiện `plugin: … · same as the core`.
- `bash ai-sdlc/bin/sdlc upgrade` cho biết config có thiếu setting mới nào không. Thêm `--apply` để ghi các setting đó vào config.

Lưu ý: thư mục clone vừa là core vừa là nguồn của marketplace. Nếu nó đang ở một branch chưa merge, project sẽ nhận code chưa release.
Vì vậy luôn `git checkout main` trước, hoặc chuyển sang cách 2.

## Cách 2 (khuyên dùng): lấy từ GitHub và tự update

Project chỉ nhận những bản đã merge vào `main` và có CI xanh. Mỗi lần mở session, Claude Code tự làm mới marketplace và update plugin.
Core cũng nằm trong bản clone đó, nên core và plugin luôn cùng version.

**Một lần cho mỗi máy:**

```bash
gh auth setup-git      # cho git dùng tài khoản gh, để Claude Code clone được repo private, kể cả khi update chạy nền
claude plugin marketplace remove ai-sdlc-custom      # gỡ marketplace cũ (thư mục local). Plugin bị gỡ khỏi mọi project đang dùng nó
claude plugin marketplace add https://github.com/nguyenvudung030121/ai-sdlc.git
```

**Một lần cho mỗi project:**

```bash
cd <project> && claude plugin install ai-sdlc@ai-sdlc-custom --scope local
```

Sửa `SDLC_CORE` trong `ai-sdlc/sdlc.config.sh` thành **đường dẫn tuyệt đối** tới bản clone của marketplace. Shim đọc dòng này
nguyên văn, nên `$HOME` và `~` không được thay bằng thư mục home:

```bash
SDLC_CORE="/Users/<user>/.claude/plugins/marketplaces/ai-sdlc-custom"
```

**Bật auto-update** trong Claude Code: `/plugin` → tab **Marketplaces** → `ai-sdlc-custom` → **Enable auto-update**.
Khi có bản mới, Claude Code báo `Plugin updated … Run /reload-plugins`, và session sau sẽ chạy bản mới.

**Kiểm tra:** chạy `bash ai-sdlc/bin/sdlc doctor`. Kết quả phải là `core: /Users/<user>/.claude/plugins/marketplaces/ai-sdlc-custom · <x.y.z>` và `plugin: … · same as the core`.

Phát triển core vẫn làm trong bản clone riêng như cũ. Để thử một thay đổi chưa release trong một project:
- skills, agents, hooks: `claude --plugin-dir <thư mục clone>` nạp plugin từ thư mục đó cho đúng một session.
- script: chạy trực tiếp `bash <thư mục clone>/bin/sdlc <lệnh>`.

## Dùng song song trên Antigravity IDE và Gemini CLI

Cả hai công cụ dùng chung trực tiếp bản clone core (hoặc được `ai-sdlc-sync` tự liên kết):

```bash
# Antigravity IDE (một lần cho mỗi máy)
ln -sfn <thư mục clone ai-sdlc-custom> ~/.gemini/config/plugins/ai-sdlc

# Gemini CLI (một lần cho mỗi máy)
gemini extensions link <thư mục clone ai-sdlc-custom>/adapters/gemini/ai-sdlc

# Trong từng project đã init từ bản cũ, bật thêm file local (.agent/, .antigravityignore, .geminiignore):
cd <project> && bash ai-sdlc/bin/sdlc host-setup
```

Vì liên kết bằng symlink trực tiếp tới core, mỗi khi chạy `ai-sdlc-sync`, cả Claude Code, Antigravity, Gemini CLI và bộ file local `host-setup` của mọi project dưới `AI_SDLC_PROJECTS` đều được cập nhật đồng bộ (chạy lại nhiều lần hoàn toàn an toàn, không trùng dòng). Kiểm tra bằng `ai-sdlc-sync status` hoặc `bash ai-sdlc/bin/sdlc doctor`.

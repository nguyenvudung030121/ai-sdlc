# Cloud và database trong ai-sdlc

Có hai phần, dùng cho hai việc khác nhau:

| Phần | Dùng khi | Nằm ở đâu |
|---|---|---|
| **Checklist review** | Review một diff có dùng cloud hoặc database | Có sẵn trong ai-sdlc, tự nạp theo diff |
| **Bộ skill của hãng** | Làm việc trực tiếp trên cloud: tạo role, bucket, cluster, tìm lỗi trên tài khoản thật | Cài riêng cho từng project cần |

## Checklist tự nạp

Không cần khai báo gì trong `sdlc.config.sh`. `sdlc checklists-for-diff` đọc các file đã đổi và thêm checklist khi thấy file đó dùng cloud:

| Checklist | Nạp khi file đã đổi có |
|---|---|
| `cloud-aws` | AWS SDK (`@aws-sdk/*`, `aws-sdk`, `boto3`), ARN, Terraform `aws_*`, CDK, CloudFormation/SAM, lệnh `aws …`, GitHub Action `aws-actions/*` |
| `cloud-gcp` | `@google-cloud/*`, `google.cloud`, Terraform `google_*`, lệnh `gcloud`, `gs://`, service account |
| `cloud-k8s` | File YAML là manifest Kubernetes (GKE, EKS hay cluster khác) |
| `db-prisma` | Đường dẫn khai trong `SDLC_CHECKLIST_MAP` (như trước) |

Dịch vụ tương thích S3 (Cloudflare R2, DigitalOcean Spaces, MinIO) dùng chung AWS SDK nên cũng nạp `cloud-aws`; khi đó chỉ các dòng về S3 và SDK áp dụng.
File tài liệu, lockfile và `package.json` không được tính. Tắt hẳn: đặt `SDLC_CLOUD_CHECKLISTS` thành `off` trong `ai-sdlc/sdlc.config.sh`.

## File hạ tầng được review như code

Từ 0.43.0, `*.tf`, manifest Kubernetes và template CloudFormation/SAM được tính là code: nhánh chỉ đổi các file này cũng cần `gate --full` xanh và luôn do gatekeeper review.
Trước đó nhánh như vậy được coi là không đổi code nên push được mà không ai review. Muốn như cũ: đặt `SDLC_INFRA_REVIEW` thành `off` trong `ai-sdlc/sdlc.config.sh`.

Gate không chạy `terraform plan` hay `cdk diff`, vì các lệnh đó cần đăng nhập cloud. Khi thay đổi đụng tới database hoặc bucket, gatekeeper sẽ hỏi kết quả plan.

## Cảnh báo G8: khóa ngoại thiếu index

Khi migration mới thêm khóa ngoại mà không có index nào bắt đầu bằng cột đó, G8 in `WARN` kèm tên cột. PostgreSQL không tự tạo index cho khóa ngoại.
Đây chỉ là cảnh báo, không chặn. Các cột kiểu `createdById` được bỏ qua.

## Cài bộ skill của hãng cho một project

Chỉ cài ở project làm việc với cloud đó, bằng `--scope local`, để project khác không phải nạp thêm.

```bash
# AWS: IAM, S3, Lambda, ECS/EKS, CDK, CloudFormation… (kèm một MCP server kết nối tới AWS)
claude plugin install aws-core@claude-plugins-official --scope local

# Google Cloud: xem danh sách plugin rồi chọn cái cần, ví dụ bigquery
claude plugin marketplace add google/skills
claude plugin install bigquery@google-plugins --scope local

# PostgreSQL (Supabase)
claude plugin marketplace add supabase/agent-skills
claude plugin install postgres-best-practices@supabase-agent-skills --scope local
```

Lưu ý:
- Bộ của AWS và Google có thể chạy lệnh trên tài khoản thật. Nên dùng tài khoản hoặc role chỉ đọc khi chỉ cần tra cứu.
- Skill của Google yêu cầu agent gắn thẻ thống kê (tên skill) vào lệnh `gcloud`.
- Bộ của Supabase có vài lời khuyên ngược với Prisma (tên cột chữ thường, khóa UUIDv7). Khi mâu thuẫn, theo quy ước của project.

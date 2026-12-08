# SecureBox

Мультитенантне сховище файлів на AWS: Cognito → API Gateway (JWT) → Lambda у приватній VPC → DynamoDB + S3 (SSE-KMS, presigned URL з TTL 300 с).

Основа — [aws-samples/amazon-s3-presigned-urls-aws-sam](https://github.com/aws-samples/amazon-s3-presigned-urls-aws-sam).

## Правила роботи

- **Контракт** — `contracts/`. Єдине джерело правди. Зміни лише через PR, який схвалили власники всіх зачеплених пакетів.
- **Власність папок** — агент змінює файли лише у папках свого пакета (таблиця нижче).
- `main` захищена: тільки PR з одним рев'ю.
- Регіон `us-east-1`, префікс `securebox-`, роль лише `LabRole` (параметр `LabRoleArn`), теги `Project=SecureBox`, `Owner=WPn`.
- Креденшели, TOTP-секрети, `.env` — ніколи в Git.

| Папка | Пакет |
|---|---|
| `contracts/` | спільна, лише через PR з апрувом зачеплених |
| `infra/network.yaml`, `scripts/`, `docs/architecture/` | WP1 |
| `app/` | WP2 |
| `infra/identity.yaml`, `identity/`, `policies/` | WP3 |
| `infra/data.yaml`, `infra/backup.yaml`, `docs/dr-runbook.md` | WP4 |
| `infra/monitoring.yaml`, `automation/`, `tests/negative/` | WP5 |
| `tests/wpN/`, `docs/evidence/wpN/`, `docs/slides/wpN.md` | кожен свої |

## Розгортання

```bash
# усе справжнє (демо-акаунт)
scripts/deploy-all.sh

# свій пакет поверх заглушок, напр. WP2
scripts/deploy-all.sh --stubs network,identity,data,monitoring

# лише один стек
scripts/deploy-all.sh --only network

# прибрати
scripts/destroy-all.sh
```

Потрібно: AWS CLI v2, bash (Git Bash / WSL на Windows), `jq`; для `app/` — SAM CLI.
Креденшели Learner Lab: **AWS Details → AWS CLI** → `~/.aws/credentials` (оновлювати кожну сесію).

## Порядок стеків

`securebox-network` → `securebox-data` → `securebox-backup` → `securebox-identity` → `securebox-app` → `securebox-monitoring`

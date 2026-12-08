# Спільний контракт SecureBox

Усе, що пов'язує пакети WP1–WP5, зафіксовано тут. Агент кожного учасника отримує цей каталог як контекст і **не змінює його**. Зміна — лише PR, який схвалили власники всіх зачеплених пакетів.

Файли:
- `openapi.yaml` — API
- `audit-event.schema.json` — формат аудит-події
- `stubs/` — заглушки п'яти стеків з тими самими exports
- `tools/get-token.sh` — JWT для будь-якого користувача

## Базові рішення

| Рішення | Значення |
|---|---|
| Готовий застосунок | aws-samples/amazon-s3-presigned-urls-aws-sam, Node.js 20, AWS SDK v3 |
| IaC | CloudFormation; SAM лише для стеку застосунку. Без CDK |
| Регіон | us-east-1 |
| Префікс імен ресурсів | `securebox-` |
| Роль для всіх сервісів | LabRole; ARN передається параметром `LabRoleArn` у кожен шаблон |
| Теги | `Project=SecureBox`, `Owner=WP1…WP5` |
| Організації | org-a: alice, bob; org-b: carol, dave. alice і carol — tenant-admin, bob і dave — member |
| Claims у JWT | `sub`, `email`, `custom:tenant_id`, `cognito:groups` |
| TTL signed URL | 300 с для PUT і GET |
| Файл, якого користувач не бачить | **404**, так само як для неіснуючого |
| Заборонена дія з файлом, який він бачить | **403** |

## Правила доступу

- Бачить файл: власник або той, кому видано grant.
- Скачує: власник або grant із `can_download = true`.
- Видає, змінює й відкликає доступ: власник, grant із `can_share = true` або `tenant-admin` своєї організації.
- Доступ видається лише користувачу з того самого `tenant_id` і не ширший за права того, хто видає.
- `tenant_id` і `sub` беруться **лише з перевіреного JWT**; значення з тіла чи параметрів запиту ігноруються.

## Стеки та exports

Кожен стек експортує значення під фіксованими іменами; споживачі читають їх через `Fn::ImportValue`. Будь-який стек можна замінити заглушкою з `stubs/`.

| Стек | Пакет | Exports | Імпортує |
|---|---|---|---|
| securebox-network | WP1 | `securebox-VpcId`, `securebox-PrivateSubnetIds` (через кому), `securebox-LambdaSgId` | — |
| securebox-identity | WP3 | `securebox-UserPoolId`, `securebox-UserPoolArn`, `securebox-UserPoolClientId`, `securebox-JwtIssuer` | — |
| securebox-data | WP4 | `securebox-FilesBucketName`, `securebox-FilesBucketArn`, `securebox-KmsKeyArn`, `securebox-TableName`, `securebox-TableArn`, `securebox-LogBucketName` | — |
| securebox-app | WP2 | `securebox-ApiUrl`, `securebox-ApiFunctionName`, `securebox-AuditLogGroupName` | network, identity, data |
| securebox-monitoring | WP5 | `securebox-AlertsTopicArn` | data, app |

## Інші спільні імена

| Ресурс | Ім'я | Створює | Використовує |
|---|---|---|---|
| Ключ об'єкта в S3 | `tenants/{tenant_id}/{file_id}` | WP2 | WP4 (bucket policy), WP5 (тести) |
| Префікси в лог-бакеті | `cloudtrail/`, `s3-access/` | WP4 | WP5 |
| Лог-група аудиту | `/aws/lambda/securebox-api` | WP2 | WP5 |
| Параметр TTL | `/securebox/config/url-ttl-seconds` = `300` (Parameter Store) | WP4 | WP2 |
| Секрет вебхука алертів | `securebox/alerts-webhook` (Secrets Manager) | WP4 | WP5 |

## Модель даних — одна таблиця DynamoDB

Ключі: `PK` (String), `SK` (String). Tenant входить у ключ, тож файл іншої організації неможливо навіть знайти.

| Запис | PK | SK | Поля | Пише |
|---|---|---|---|---|
| Файл | `TENANT#{tenant_id}` | `FILE#{file_id}` | owner_sub, name, s3_key, size, status (PENDING / ACTIVE), created_at | WP2 |
| Доступ | `TENANT#{tenant_id}` | `FILE#{file_id}#GRANT#{user_sub}` | can_download, can_share, granted_by, granted_at | WP2 |
| Користувач | `TENANT#{tenant_id}` | `USER#{user_sub}` | email, role | WP3 (`identity/seed-users.sh`) |

## API

Деталі — `openapi.yaml`.

| Метод і шлях | Дія | Аудит-подія |
|---|---|---|
| POST /files | Ініціювати завантаження, отримати presigned PUT | UPLOAD |
| GET /files | Список власних і доступних файлів | — |
| GET /files/{id}/download | Перевірка прав і presigned GET | DOWNLOAD_URL_ISSUED |
| POST /files/{id}/grants | Видати доступ | SHARE_GRANTED |
| PATCH /files/{id}/grants/{user} | Змінити can_download / can_share | PERMISSION_CHANGED |
| DELETE /files/{id}/grants/{user} | Відкликати доступ | SHARE_REVOKED |
| Будь-яка відмова | — | ACCESS_DENIED |

## Аудит-подія

Один JSON-рядок у stdout Lambda → лог-група `/aws/lambda/securebox-api`. Схема — `audit-event.schema.json`.

```json
{"type":"AUDIT","ts":"2026-12-10T10:00:00Z","request_id":"…","actor_sub":"…","actor_tenant":"org-a","action":"ACCESS_DENIED","file_id":"…","target_user":null,"result":"DENY","reason":"NOT_FOUND_IN_TENANT","source_ip":"…"}
```

WP5 будує фільтри за цим форматом: `{ $.type = "AUDIT" && $.result = "DENY" }`.

## Відомі відхилення від контракту в Learner Lab

| Що | Рішення | Статус |
|---|---|---|
| AWS Config recorder через LabRole | LabRole не довіряє `config.amazonaws.com`. Рекордер використовує service-linked role `AWSServiceRoleForConfig`, якщо її дозволено створити; інакше — запланована Lambda-перевірка (EventBridge Scheduler → Lambda → CloudWatch metric/SNS). | обговорюється (WP5, WP1) |

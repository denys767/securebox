# Заглушки стеків

Кожна заглушка має **те саме ім'я стеку і ті самі exports**, що й справжній стек, але мінімальний вміст. Розгортання через `scripts/deploy-all.sh --stubs <список>`.

| Файл | Замінює | Що всередині |
|---|---|---|
| `network.yaml` | securebox-network (WP1) | VPC, 2 приватні підмережі, SG без ingress |
| `identity.yaml` | securebox-identity (WP3) | User Pool без MFA, групи, клієнт з USER_PASSWORD_AUTH, alice/bob/carol/dave |
| `data.yaml` | securebox-data (WP4) | KMS-ключ, бакет файлів, лог-бакет, таблиця, параметр TTL, секрет вебхука |
| `app.yaml` | securebox-app (WP2) | лише лог-група `/aws/lambda/securebox-api` і фіктивний ApiUrl |
| `monitoring.yaml` | securebox-monitoring (WP5) | SNS-топік |

Після `identity`-заглушки задайте постійні паролі користувачам:

```bash
SECUREBOX_PASSWORD='Stub-Passw0rd!' contracts/tools/get-token.sh --init-stub-users
```

Пароль береться зі змінної середовища і в Git не потрапляє.

# IAM та ізоляція організацій

- Cognito User Pool: ім'я користувача `alice`, email — лише атрибут
- `custom:tenant_id` зберігається в Cognito → потрапляє в ID-токен
- Клієнт застосунку: атрибут доступний на читання, запис заборонено → користувач не змінить собі організацію
- Групи `tenant-admin` / `member` їдуть у токені як `cognito:groups`
- Бекенд бере tenant і sub лише з claims; тіло запиту й параметри ігноруються
- Токен підписаний Cognito → підробити claims неможливо

# Два незалежні бар'єри

| Автентифікація | Авторизація |
| --- | --- |
| Cognito, обов'язковий TOTP MFA | JWT-авторизатор на всіх маршрутах, без токена 401 |
| Паролі від 12 символів, усі класи | tenant і групи — лише з перевірених claims |
| Самореєстрації немає, користувачів створює адмін | tenant входить у ключ DynamoDB → чужий файл не знайти |
| Токени живуть 60 хвилин | `PreventUserExistenceErrors` → без підказок при переборі імен |

Докази: 11 файлів у `docs/evidence/wp3/` — розкодований токен, `amr: [mfa, otp, pwd]`, відмова при чужому коді, відмова при спробі змінити собі tenant

# Обмеження Learner Lab і prod-версія

| Чого не дає лаба | Що зробили натомість | Як було б у prod |
| --- | --- | --- |
| IAM-ролі на кожну функцію | усе від `LabRole`, суворість у bucket і KMS policy | 5 ролей у `policies/target/` |
| AWS Organizations, отже SCP | SCP як документи | 4 SCP на OU |
| окремі ролі людям | окремі акаунти + обов'язкове PR-рев'ю | IAM Identity Center з SSO |

Бракує рівно трьох дозволів: `iam:CreateRole`, `iam:PutRolePolicy`, `iam:PassRole` — доказ у `09-cannot-create-iam-role.txt`

Наступні кроки: pre-token-generation тригер, Cognito Advanced Security, `dynamodb:LeadingKeys` із session tags

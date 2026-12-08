# Проблема і бізнес-цінність

- Компанії обмінюються документами з контрагентами через пошту й публічні посилання → витоки
- SecureBox: файли кожної організації ізольовані, доступ — лише за явним grant, посилання живе 5 хвилин
- Кожна дія і кожна відмова — в аудиті; небезпечні зміни конфігурації відкочуються автоматично

---

# Архітектура

- Cognito (MFA) → API Gateway (JWT) → Lambda у приватній VPC → DynamoDB + S3
- Файл іде **напряму** клієнт ↔ S3 за presigned URL, Lambda його не бачить
- VPC на 2 AZ, **без Internet Gateway і NAT**; вихід лише через gateway endpoints S3 і DynamoDB з політикою `securebox-*`
- Security group: 0 вхідних правил, вихід лише HTTPS
- Усе — CloudFormation, 5 стеків з контрактом exports; `deploy-all.sh` піднімає все однією командою

---

# Security pillar Well-Architected

| Область | SecureBox |
|---|---|
| Identity | Cognito MFA, tenant у JWT, перевірка на бекенді |
| Detection | CloudTrail, Config, аудит-лог, алерти |
| Infrastructure | приватні підмережі, SG/NACL, endpoint policies |
| Data | SSE-KMS, TLS-only, BPA, PITR, Backup, DR |
| Incident response | авто-відновлення Block Public Access |

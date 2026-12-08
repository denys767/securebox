# Архітектура SecureBox (WP1)

## Діаграма

```mermaid
flowchart LR
  U[Користувач / веб-клієнт] -- 1. логін + TOTP --> COG[Cognito User Pool<br/>securebox-identity]
  U -- 2. HTTPS + JWT --> APIGW[API Gateway HTTP API<br/>JWT authorizer, throttling, access logs]
  APIGW --> L[Lambda securebox-api<br/>LabRole]
  subgraph VPC[securebox-vpc 10.20.0.0/16 · без IGW і NAT]
    subgraph AZA[us-east-1a · private-a]
      L
    end
    subgraph AZB[us-east-1b · private-b]
      L2[Lambda ENI]
    end
    EPS3[(Gateway endpoint S3<br/>лише securebox-*)]
    EPDDB[(Gateway endpoint DynamoDB<br/>лише securebox-*)]
  end
  L -- tenant + права --> EPDDB --> DDB[(DynamoDB<br/>PK TENANT#id · PITR · KMS)]
  L -- HeadObject --> EPS3 --> S3[(S3 files<br/>SSE-KMS · BPA · versioning)]
  L -. 3. presigned URL 300 с .-> U
  U -- 4. PUT/GET напряму, TLS --> S3
  KMS[KMS CMK<br/>ротація] --- S3
  KMS --- DDB
  L -- аудит JSON --> CWL[CloudWatch Logs<br/>/aws/lambda/securebox-api]
  CWL --> MF[Metric filter → Alarm → SNS]
  CT[CloudTrail<br/>mgmt + S3 data events] --> LOGS[(S3 logs<br/>cloudtrail/ s3-access/)]
  CT --> EB[EventBridge<br/>PutBucketPolicy/ACL/BPA] --> REM[Lambda remediate-bpa] --> S3
```

Потік даних: файл **ніколи не проходить через Lambda** — Lambda лише перевіряє tenant і права в DynamoDB і видає короткоживучий presigned URL; байти йдуть напряму клієнт ↔ S3 по TLS.

## Мережа (`infra/network.yaml`)

| Елемент | Рішення | Чому |
|---|---|---|
| VPC | 10.20.0.0/16, DNS увімкнено | ізольована мережа для Lambda |
| Підмережі | 2 приватні в різних AZ, без публічних IP | HA: Lambda створює ENI в обох AZ |
| Internet Gateway, NAT | **немає** | немає шляху в інтернет → немає ексфільтрації, немає витрат на NAT (~$32/міс) |
| Маршрути | лише local + prefix lists gateway endpoints | `0.0.0.0/0` відсутній, перевіряється тестом |
| Gateway endpoints | S3, DynamoDB (безкоштовні) | трафік не виходить з мережі AWS |
| Endpoint policies | лише ресурси `securebox-*` | data perimeter: скомпрометована Lambda не зможе писати в чужий бакет |
| Security group | ingress — немає; egress — лише tcp/443 | Lambda не приймає з'єднань, лише HTTPS-клієнт |
| Network ACL | вхід: ephemeral + 443 з VPC; вихід: 443 + ephemeral у VPC | defence in depth поверх SG |
| Flow logs | опційно, REJECT → лог-бакет | параметр `FlowLogsBucketArn`, не ламає незалежність стеку |

Наслідок для WP2: Lambda у VPC без NAT не бачить SSM, Secrets Manager, Cognito, KMS API. Тому TTL читається **під час розгортання** у змінну середовища, а JWT перевіряє API Gateway. Interface endpoints (~$7/міс кожен на AZ) свідомо не створюємо.

## Розбір за Security pillar AWS Well-Architected

| Область | Що зроблено | Що було б у prod |
|---|---|---|
| **SEC 1 Security foundations** | Окремий акаунт для демо, пісочниці для розробки, усе в IaC (CloudFormation), теги Project/Owner, один регіон | AWS Organizations, SCP (`policies/scp/`), Control Tower, окремі акаунти dev/stage/prod |
| **SEC 2–3 Identity & permissions** | Cognito з обов'язковим TOTP MFA, групи tenant-admin/member, tenant у JWT; авторизація на бекенді перед кожною операцією; звуження прав через bucket/KMS policy та endpoint policies | Окрема роль на кожну Lambda (`policies/target/`), permission boundaries, IAM Access Analyzer |
| **SEC 4 Detection** | CloudTrail (mgmt + S3 data events), AWS Config rules, аудит застосунку в CloudWatch Logs, metric filter → alarm | GuardDuty, Security Hub, Macie, централізований лог-акаунт |
| **SEC 5 Infrastructure protection** | Приватні підмережі без IGW/NAT, SG без ingress, NACL, gateway endpoints з політиками, throttling на API | AWS WAF на API, Shield Advanced, Network Firewall для egress |
| **SEC 6–7 Data protection** | SSE-KMS з CMK і ротацією, TLS-only bucket policy, Block Public Access, versioning, signed URL 300 с, PITR, AWS Backup, DR в інший акаунт | Cross-region replication, Object Lock, Backup Vault Lock |
| **SEC 8 Incident response** | EventBridge → Lambda повертає Block Public Access + алерт; опційно блокування користувача після серії відмов | Runbooks у Systems Manager Incident Manager, ізоляція через SCP, game days |
| **SEC 9 Application security** | Контракт + OpenAPI, негативні тести 1–13, 404 замість 403 для чужих файлів (не розкриваємо існування) | SAST/DAST у CI, dependency scanning, підписані артефакти |

## HA і масштабування

- Усі компоненти serverless і multi-AZ за замовчуванням (API Gateway, Lambda, DynamoDB, S3, Cognito).
- Lambda має ENI у двох AZ; падіння однієї AZ не зупиняє API.
- 100 організацій: tenant — частина ключа DynamoDB (`TENANT#id`), префікс S3 (`tenants/{id}/`); нові організації — лише дані, не інфраструктура. Для великих tenant — окремий KMS-ключ на tenant або S3 Access Points.

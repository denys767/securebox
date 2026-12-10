# Прогін WP5 у Learner Lab

9 грудня 2026 року, `us-east-1`. CloudFormation створив стеки `securebox-wp5-smoke-data`, `securebox-wp5-smoke-app` і `securebox-wp5-smoke-monitoring`. Стек моніторингу створено з `infra/monitoring.yaml` поверх заглушок. Він опублікував експорт `securebox-AlertsTopicArn`.

Команда запуску [smoke-тесту](../../../tests/wp5/smoke.sh) з кореня репозиторію після розгортання цих стеків

```bash
AWS_REGION=us-east-1 WP5_MONITORING_STACK=securebox-wp5-smoke-monitoring bash tests/wp5/smoke.sh
```

| Перевірка | Результат | Доказ |
| --- | --- | --- |
| Алерт на відмову | PASS | Після запису `wp5-smoke-20261209T130230Z-517-27761` CloudWatch перейшов у `ALARM` о 13:03:01 UTC. Історія alarm підтвердила успішний виклик SNS. |
| Відновлення Block Public Access | PASS | CloudTrail зафіксував, що Lambda повернула всі чотири параметри до `true` о 13:03:15 UTC. ID події `f7416460-bd39-4015-86d0-06e60b291367`. |

Код завершення скрипта — `0`. Після прогону звірили стан чинного рекордера AWS Config і Block Public Access початкового бакета з початковими значеннями.

Заглушка `app` експортувала наявну лог-групу `/aws/lambda/securebox-api`. Для цього прогону застосували `EnableConfig=false`. Прогін підтверджує дію SNS, автовідновлення S3 і розгортання відповідних ресурсів із шаблону. Створення ресурсів AWS Config із шаблону, доставка листа й перевірки демо API потребують окремих результатів.

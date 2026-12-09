# Окрема перевірка WP5 у Learner Lab

Ця інструкція відтворює перевірку WP5 перед інтеграцією. У своїй пісочниці учасник WP5 розгортає моніторинг із заглушками `data` і `app` та запускає `tests/wp5/smoke.sh`.

Після злиття командних PR учасник WP1 розгортає всі справжні стеки зі спільної гілки `main` у демо-акаунті Learner Lab командою `scripts/deploy-all.sh` без `--stubs`. Для спільного запуску потрібні справжні шаблони всіх стеків, оскільки скрипт підставляє заглушку, коли відповідний файл відсутній. Учасник WP5 запускає `tests/negative/` проти демо-експорту `securebox-ApiUrl`. [Спільне розгортання](../../../README.md#розгортання)

Команди запускайте з кореня репозиторію в AWS CloudShell у тестовому Learner Lab. Потрібні Bash, AWS CLI v2, jq і доступ до наявної ролі `LabRole`. WP5 імпортує ім’я й ARN бакета файлів, ім’я лог-бакета та ім’я лог-групи аудиту. Заглушки `data` і `app` надають ці експорти. [Шаблон WP5](../../../infra/monitoring.yaml)

## 1. Перевірте середовище

```bash
export AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1 AWS_PAGER=''

aws sts get-caller-identity --query Account --output text
aws cloudformation list-stacks \
  --query "StackSummaries[?StackStatus != 'DELETE_COMPLETE' && starts_with(StackName, 'securebox-')].[StackName,StackStatus]" \
  --output table
aws cloudformation list-exports \
  --query "Exports[?starts_with(Name, 'securebox-')].[Name,ExportingStackId]" \
  --output table
aws configservice describe-configuration-recorders --query 'ConfigurationRecorders[].name'
aws configservice describe-delivery-channels --query 'DeliveryChannels[].name'
aws logs describe-log-groups --log-group-name-prefix /aws/lambda/securebox-api \
  --query "logGroups[?logGroupName == '/aws/lambda/securebox-api'].logGroupName"
```

Для першого розгортання оберіть пісочницю, де вільні імена тестових стеків, ресурсів заглушок та їхніх експортів. Якщо стеки WP5 із заглушками вже успішно розгорнуті, перейдіть до кроку 3 і задайте `monitoring_stack` з іменем свого стеку. [Експорти CloudFormation](https://docs.aws.amazon.com/AWSCloudFormation/latest/UserGuide/using-cfn-stack-exports.html)

## 2. Розгорніть заглушки та WP5

### Чиста пісочниця

У цьому варіанті потрібна роль `AWSServiceRoleForConfig` і вільні імена стеків `securebox-data`, `securebox-app`, `securebox-monitoring` та лог-групи `/aws/lambda/securebox-api`. Для створення ресурсів AWS Config у регіоні мають бути відсутні чинний customer-managed recorder і delivery channel. [Канал доставки AWS Config](https://docs.aws.amazon.com/cli/latest/reference/configservice/put-delivery-channel.html)

```bash
aws iam get-role --role-name AWSServiceRoleForConfig --query Role.Arn --output text
bash scripts/deploy-all.sh --stubs data,app --only data,app,monitoring --no-seed
monitoring_stack=securebox-monitoring
```

### Learner Lab із наявною лог-групою та AWS Config

У прогоні 9 грудня використали наявну `/aws/lambda/securebox-api`. Тимчасова заглушка `app` опублікувала її ім’я через контрактний експорт. Параметр `EnableConfig=false` пропустив створення рекордера, каналу доставки й правил AWS Config у стеку WP5. Чинний рекордер продовжував працювати. Для демо-акаунта готовність AWS Config перевіряють окремо. [Обмеження рекордерів AWS Config](https://docs.aws.amazon.com/config/latest/developerguide/stop-start-recorder.html)

Спочатку розгорніть заглушку `data` і створіть локальний файл для заглушки `app`.

```bash
stack_prefix=securebox-wp5-smoke
monitoring_stack="$stack_prefix-monitoring"
lab_role_arn=$(aws iam get-role --role-name LabRole --query Role.Arn --output text)
workdir=$(mktemp -d)

aws cloudformation deploy --stack-name "$stack_prefix-data" \
  --template-file contracts/stubs/data.yaml --tags Project=SecureBox Owner=WP5

cat > "$workdir/app.yaml" <<'YAML'
AWSTemplateFormatVersion: '2010-09-09'
Description: SecureBox smoke app stub for an existing audit log group
Resources:
  StubMarker:
    Type: AWS::SSM::Parameter
    Properties:
      Name: !Sub '/${AWS::StackName}/AuditLogGroupName'
      Type: String
      Value: /aws/lambda/securebox-api
Outputs:
  ApiUrl:
    Value: https://stub.invalid
    Export: { Name: securebox-ApiUrl }
  ApiFunctionName:
    Value: securebox-api
    Export: { Name: securebox-ApiFunctionName }
  AuditLogGroupName:
    Value: /aws/lambda/securebox-api
    Export: { Name: securebox-AuditLogGroupName }
YAML

aws cloudformation deploy --stack-name "$stack_prefix-app" \
  --template-file "$workdir/app.yaml" --tags Project=SecureBox Owner=WP5
```

Після успішного розгортання обох заглушок запакуйте код Lambda в лог-бакет заглушки `data` і розгорніть згенерований шаблон. Для цього прогону використайте вільне ім’я трейлу `securebox-wp5-smoke-audit`. [Пакування шаблону AWS CLI](https://docs.aws.amazon.com/cli/latest/reference/cloudformation/package.html)

```bash
logs_bucket=$(aws cloudformation describe-stacks --stack-name "$stack_prefix-data" \
  --query "Stacks[0].Outputs[?OutputKey == 'LogBucketName'].OutputValue | [0]" --output text)

aws cloudformation package --template-file infra/monitoring.yaml \
  --s3-bucket "$logs_bucket" --s3-prefix wp5-smoke-artifacts \
  --output-template-file "$workdir/monitoring-packaged.yaml" && \
aws cloudformation deploy --stack-name "$monitoring_stack" \
  --template-file "$workdir/monitoring-packaged.yaml" \
  --parameter-overrides "LabRoleArn=$lab_role_arn" EnableConfig=false \
    "TrailName=$stack_prefix-audit" \
  --tags Project=SecureBox Owner=WP5
```

## 3. Перевірте експорт і запустіть smoke-тест

Якщо ви повернулися до стеків прогону 9 грудня, задайте `monitoring_stack=securebox-wp5-smoke-monitoring`. Перша команда має повернути ARN SNS-топіка з експорту `securebox-AlertsTopicArn`. Перед запуском дочекайтеся стану `OK` для CloudWatch alarm із порогом `1`.

```bash
aws cloudformation list-exports \
  --query "Exports[?Name == 'securebox-AlertsTopicArn'].Value" --output json

aws cloudwatch describe-alarms --alarm-names "$monitoring_stack-access-denied" \
  --query 'MetricAlarms[0].{State:StateValue,Threshold:Threshold}' --output table

WP5_MONITORING_STACK="$monitoring_stack" bash tests/wp5/smoke.sh
```

Очікуваний результат — `PASS Denial alert`, `PASS S3 Block Public Access remediation` і код завершення `0`. Скрипт підтверджує виклик SNS за історією CloudWatch і відновлення захисту бакета-заглушки за подією CloudTrail. Для перевірки доставки листів додайте `AlertEmail=<адреса>` до `--parameter-overrides` під час розгортання WP5, підтвердьте підписку і перевірте пошту окремо. [Попередній прогін у Learner Lab](smoke-learner-lab.md)

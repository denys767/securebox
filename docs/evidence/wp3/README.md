# WP3 evidence

| File | Command or source | What it proves |
| --- | --- | --- |
| 00-verify-day1.txt | tests/wp3/verify-day1.sh | the whole package end to end |
| 01-four-users-pass.txt | tests/wp3/smoke.sh | all four users sign in, claims are correct |
| 02-exports.txt | aws cloudformation list-exports | the four contract exports exist |
| 03-mfa-all-four.txt | admin-get-user UserMFASettingList | MFA is on for every user |
| 04-users-tenants.txt | cognito-idp list-users | two tenants, two users each |
| 05-groups.txt | admin-list-groups-for-user | roles inside each tenant |
| 06-user-records-ddb.txt | dynamodb query | USER# records written per contract |
| 07-id-vs-access-token.txt | initiate-auth + respond-to-auth-challenge | custom:tenant_id is only in the ID token |
| 08-wrong-mfa-code.txt | respond-to-auth-challenge with 000000 | a wrong second factor is rejected |

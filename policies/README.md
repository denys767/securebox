# policies

## Access matrix: team roles in AWS

| Action | App Developer | Security Engineer | Ops/Support |
| --- | --- | --- | --- |
| Deploy a stack to a sandbox | yes | no | no |
| Deploy a stack to the demo account | no | no | yes |
| Read own Lambda logs | yes | yes | yes |
| Read audit log and CloudTrail | no | yes | yes |
| Read DynamoDB | sandbox only | yes | read only |
| Write to the demo table directly | no | no | no |
| Scan the whole table | no | no | no |
| Download objects from the files bucket | no | no | no |
| Change config in Parameter Store | sandbox | yes, with review | no |
| Read secrets from Secrets Manager | no | yes | no |
| Manage Cognito users and groups | no | yes | no |
| Change IAM, bucket policy, KMS policy | no | yes | no |
| Turn off Block Public Access | no | no | no |
| Delete backups or object versions | no | no | no |
| Stop CloudTrail | no | no | no |

## Access matrix: users inside SecureBox

| Action | File owner | can_download | can_share | tenant-admin | Other org |
| --- | --- | --- | --- | --- | --- |
| Upload a file | yes | n/a | n/a | yes | yes, in own tenant |
| See the file in a list | yes | yes | yes | yes | 404 |
| Download the file | yes | yes | yes | yes | 404 |
| Grant access to someone | yes | 403 | yes | yes | 404 |
| Grant access to another org | 403 | 403 | 403 | 403 | n/a |
| Change or revoke access | yes | 403 | 403 | yes | 404 |
| Delete the file | yes | 403 | 403 | yes | 404 |

## Two rules that hold everywhere

No person downloads objects from the files bucket directly, not even a Security
Engineer. All file access goes through the application, which writes an audit event.

Nobody writes to the demo table by hand. Changes go through the Lambda that checks the tenant first.

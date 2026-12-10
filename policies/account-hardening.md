# Account hardening

Three controls the syllabus asks for that we cannot configure in Learner Lab.
This page records the intended design and what we do instead.

## 1. Root account protection

In production:

- MFA on the root user
- no access keys on root
- root is never used for daily work, break-glass only
- CloudTrail alert on every root sign-in
- `scp/04-deny-root.json` denies all actions to root

In the lab: we have no root access at all. Everything runs as `LabRole`.

## 2. Access keys and rotation

The project uses no long-lived access keys. Lab credentials are temporary
(`ASIA...` plus a session token) and expire after a few hours, so there is
nothing to rotate. In production people would sign in through IAM Identity
Center and also receive short-lived credentials.

What does rotate:

| Secret | How | How often | Owner |
| --- | --- | --- | --- |
| KMS customer managed key | automatic | every year | Security Engineer |
| alerts webhook in Secrets Manager | manual | every 90 days | Security Engineer |

## 3. Environment separation

Separation is by account, not by a name prefix inside one account.

| Environment | Account | Who deploys |
| --- | --- | --- |
| dev | one sandbox per team member | the owner |
| demo | shared demo account | WP1 only |
| DR | WP4 sandbox | WP4 |

Accounts share nothing, so a mistake in a sandbox cannot reach demo. This is
stronger than IAM separation inside a single account.

Changes reach the demo account only through a pull request into `main` and a
deploy run by the account owner.

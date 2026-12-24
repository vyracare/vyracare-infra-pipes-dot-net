# Isolated .NET 11 Dev Lambda pilot

This directory is an opt-in Terraform root for one disposable Tenancy API pilot function. It is not wired to any of the six existing API functions, API Gateway integrations, `live` aliases, or current runtime resources. The default parameter environment names match the Tenancy API bootstrapper: `MONGO_PARAMETER_NAME`, `JWT_PARAMETER_NAME`, and `TENANCY_INTERNAL_API_KEY_PARAMETER_NAME`.

## Safety defaults

- `enable_pilot` defaults to `false`; a normal plan is a no-op.
- The function and alias names are fixed to `vyracare-dotnet11-pilot-dev` and `dotnet11-pilot`.
- Runtime is `provided.al2023` with `bootstrap`, using one immutable S3 object version and a SHA-256 digest.
- IAM requires the immutable Tenancy repository subject for the dotnet11-dev-pilot environment and the STS audience. The GitHub environment branch rule limits access to develop. Verify that it allows only develop before applying Terraform. The preflight workflow also checks the branch.
- The Lambda execution role can read only the three explicit SecureString parameter ARNs under `/vyracare/dotnet11-pilot-dev/` and can decrypt only explicit KMS key ARNs.
- No secret values are Terraform inputs. The module injects parameter names only.
- Rollback can only repoint or remove the candidate alias. It does not modify the function code, existing aliases, or API Gateway. Set `pilot_alias_function_version` to the selected numeric version during rollback so Terraform does not automatically promote the latest published version again. Clear the override to resume following the latest version.

## OIDC preflight role

The module creates a second role for a non-mutating OIDC preflight. It is trusted only by the same repository, the `dotnet11-dev-pilot` environment, and `develop`; its policy only reads the isolated Lambda configuration and `dotnet11-pilot` alias. The workflow must not use the deployment role for a read-only check.
## Required inputs before an enabled plan

Provide the target region; account-local GitHub OIDC provider ARN; an existing private, versioned artifact bucket and its region; S3 key exactly matching `dotnet11/dev/vyracare-dotnet11-pilot-dev/<sha256-hex>.zip`, immutable object version ID, and lowercase hex plus Base64 SHA-256 values from the same artifact; three dedicated SSM SecureString parameter ARNs and the explicit KMS key ARN(s) that encrypt them. Do not pass secret values as variables or ordinary Lambda environment values.

The artifact bucket is intentionally external and is never created or changed here. Before a future pilot, verify that versioning, encryption, public access block, retention, and the caller's `PutObject`/Lambda `GetObjectVersion` permissions are already configured. Verify each SSM parameter uses one supplied KMS key and that its key policy permits the pilot execution role.

Terraform checks digest formats and that the S3 key contains the supplied hex digest, but does not recompute the digest from the S3 object. The artifact staging workflow must supply both digests from the same verified ZIP before a plan. No Lambda runtime smoke is included here.

## Terraform state and locking

The backend is configured for the existing `vyracare-terraform-state-510253726006` bucket in `us-east-1`, with the exclusive key `vyracare-dotnet11-pilot/dev/terraform.tfstate`, SSE enabled, and S3 native locking enabled with `use_lockfile = true`. This module does not create or modify the state bucket.

The pilot deploy role receives only the permissions needed for this backend: `s3:ListBucket` constrained to the exact state prefix, `s3:GetObject`/`s3:PutObject` on the state object, and `s3:GetObject`/`s3:PutObject`/`s3:DeleteObject` on its `.tflock` object. It cannot delete the state object or access other keys. The release-path workflow pins Terraform 1.17.3, which supports the configured S3 lockfile.

CI deliberately runs `terraform init -backend=false`, so formatting, validation, and mocked tests do not contact S3 or AWS. The PR does not initialize the remote backend or write state. The remote pilot bootstrap has already been applied. A deploy workflow may assume the role only when its OIDC token has the configured repository, `dotnet11-dev-pilot` environment, and exact `develop` branch subject. The environment currently enforces its branch allowlist; GitHub required-reviewer protection for private repositories is unavailable on the current plan.

## Monitoring the Dev pilot

The enabled pilot creates three CloudWatch metric alarms for the isolated Lambda. Errors and throttles trigger at one occurrence in a minute. The duration alarm evaluates the maximum over two consecutive one-minute periods at 80% of the configured timeout. Idle periods are treated as non-breaching.

Alarm states are visible in CloudWatch. The alarm definitions have actions disabled, so an alarm cannot move an alias or send an external notification. The infrastructure operator manages the alarms. The pilot deployment role can only read their three exact ARNs for Terraform refresh.

Lambda `Errors` counts invocation failures. Continue to verify HTTP responses in the smoke. An application response with HTTP 5xx can be returned by a successful Lambda invocation. The alarms do not replace this check or the rollback procedure below.

## Validation and rollback

Run:

```powershell
terraform fmt -check -recursive infra-dotnet11-pilot
terraform -chdir=infra-dotnet11-pilot init -backend=false -input=false -lockfile=readonly
terraform -chdir=infra-dotnet11-pilot validate -no-color
terraform -chdir=infra-dotnet11-pilot test -no-color
python -m unittest -v infra-dotnet11-pilot/test_pilot_safety.py
```

For an isolated candidate release, rollback to a known prior published candidate version with `rollback-alias.sh <numeric-version>`. If the alias has no prior candidate target, run `rollback-alias.sh` to remove the isolated alias. The helper never accepts a function or alias name. After repointing, set `pilot_alias_function_version` in the approved Terraform variables to keep the rollback target stable.

The root manages only the isolated pilot function, its roles, log group, and candidate alias. It is not connected to API Gateway or any existing `live` alias. The runtime and health/rollback evidence below describe the Dev deployment; no production API or route was changed.

## Dev pilot observation ? 23/12/2026

The isolated function `vyracare-dotnet11-pilot-dev` was created in `us-east-1` with runtime `provided.al2023`; alias `dotnet11-pilot` initially targeted version `1`. The package came from API Tenancy candidate commit `b1fc23961214cf32ddfaaf65e592db8a1b906c6a`; the S3 object version is `F3MHSYvJnlmkWKVSSaUJeFvs5h4zPgKS` and SHA-256 is `cb3c0c109d748849bf8a4c6bf900338dbac368c7b77926b214eccdd686378779`. Direct API Gateway v2 `GET /health` invocation returned HTTP 200. A second identical package version was published, the alias was moved to version `2`, health returned 200, and rollback to version `1` returned health 200.

A post-rollback Terraform plan correctly identified that the latest published version is now `2` and would move the alias back to it. Until the rollback target is pinned with `pilot_alias_function_version = "1"`, do not apply the default configuration after a manual rollback. The pilot remains isolated: no API Gateway integration, existing `live` alias, or business endpoint was changed.

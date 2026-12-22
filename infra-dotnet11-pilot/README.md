# Isolated .NET 11 Dev Lambda pilot

This directory is an opt-in Terraform root for one disposable Tenancy API pilot function. It is not wired to any of the six existing API functions, API Gateway integrations, `live` aliases, or current runtime resources. The default parameter environment names match the Tenancy API bootstrapper: `MONGO_PARAMETER_NAME`, `JWT_PARAMETER_NAME`, and `TENANCY_INTERNAL_API_KEY_PARAMETER_NAME`.

## Safety defaults

- `enable_pilot` defaults to `false`; a normal plan is a no-op.
- The function and alias names are fixed to `vyracare-dotnet11-pilot-dev` and `dotnet11-pilot`.
- Runtime is `provided.al2023` with `bootstrap`, using one immutable S3 object version and a SHA-256 digest.
- OIDC trust is limited to `vyracare/vyracare-api-tenancy`, the `dotnet11-dev-pilot` GitHub Environment, and branch `develop`.
- The Lambda execution role can read only the three explicit SecureString parameter ARNs under `/vyracare/dotnet11-pilot-dev/` and can decrypt only explicit KMS key ARNs.
- No secret values are Terraform inputs. The module injects parameter names only.
- Rollback can only repoint or remove the candidate alias. It does not modify the function code, existing aliases, or API Gateway.

## Required inputs before an enabled plan

Provide the target region; account-local GitHub OIDC provider ARN; an existing private, versioned artifact bucket and its region; S3 key exactly matching `dotnet11/dev/vyracare-dotnet11-pilot-dev/<sha256-hex>.zip`, immutable object version ID, and lowercase hex plus Base64 SHA-256 values from the same artifact; three dedicated SSM SecureString parameter ARNs and the explicit KMS key ARN(s) that encrypt them. Do not pass secret values as variables or ordinary Lambda environment values.

The artifact bucket is intentionally external and is never created or changed here. Before a future pilot, verify that versioning, encryption, public access block, retention, and the caller's `PutObject`/Lambda `GetObjectVersion` permissions are already configured. Verify each SSM parameter uses one supplied KMS key and that its key policy permits the pilot execution role.

Terraform checks digest formats and that the S3 key contains the supplied hex digest, but does not recompute the digest from the S3 object. The artifact staging workflow must supply both digests from the same verified ZIP before a plan. No Lambda runtime smoke is included here.

## Terraform state and locking

The backend is configured for the existing `vyracare-terraform-state-510253726006` bucket in `us-east-1`, with the exclusive key `vyracare-dotnet11-pilot/dev/terraform.tfstate`, SSE enabled, and S3 native locking enabled with `use_lockfile = true`. This module does not create or modify the state bucket.

The pilot deploy role receives only the permissions needed for this backend: `s3:ListBucket` constrained to the exact state prefix, `s3:GetObject`/`s3:PutObject` on the state object, and `s3:GetObject`/`s3:PutObject`/`s3:DeleteObject` on its `.tflock` object. It cannot delete the state object or access other keys. The release-path workflow pins Terraform 1.17.3, which supports the configured S3 lockfile.

CI deliberately runs `terraform init -backend=false`, so formatting, validation, and mocked tests do not contact S3 or AWS. The PR does not initialize the remote backend or write state. The initial approved bootstrap must provide access to this state object while creating the pilot roles; the GitHub OIDC role and its policy do not exist until that bootstrap completes.

## Validation and rollback

Run:

```powershell
terraform fmt -check -recursive infra-dotnet11-pilot
terraform -chdir=infra-dotnet11-pilot init -backend=false -input=false -lockfile=readonly
terraform -chdir=infra-dotnet11-pilot validate -no-color
terraform -chdir=infra-dotnet11-pilot test -no-color
python -m unittest -v infra-dotnet11-pilot/test_pilot_safety.py
```

After a future isolated candidate release, rollback to a known prior published candidate version with `rollback-alias.sh <numeric-version>`. If the alias has no prior candidate target, run `rollback-alias.sh` to remove the isolated alias. The helper never accepts a function or alias name.

This PR adds configuration and synthetic/static checks only. It does not apply Terraform, create roles/functions, upload artifacts, invoke Lambda, or verify runtime behavior in AWS.

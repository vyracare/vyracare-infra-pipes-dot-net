# Preparação e validação do runtime .NET 11

## Snapshot das APIs — 2026-12-20

A leitura dos `.csproj` nas refs remotas atuais encontrou uma diferença entre `main` e `develop`: as seis APIs em `main` continuam em `net10.0`; as seis em `develop` estão em `net11.0`. Os SHAs abaixo identificam as refs consultadas. Isso confirma retarget de código em `develop`; não confirma publicação nem runtime no AWS Lambda. Nenhum dos seis repositórios de API foi alterado nesta proposta.

| API | `main` SHA | `develop` SHA | TFM `main` | TFM `develop` |
| --- | --- | --- | --- | --- |
| Appointments | `46f4906a6b64605836e8a8d1cfe6e3d0a4a75f0e` | `dbbad88bdcf1b703299378d99e588b2c818b5a50` | `net10.0` | `net11.0` |
| Authentication | `7cd902cf3229e2030090205d17e53ed2a2a49489` | `6d11b6c5e7c88bd58cb5e9713b2fc82cd0eebfd7` | `net10.0` | `net11.0` |
| Client | `6310ce964b0ad791f0221d71c8869a870a43b0c9` | `0e7f0f6a4a0957365fcc0440aebb5d7257ef5f04` | `net10.0` | `net11.0` |
| Finance | `304bb3ee205527b775a2c18f337d4d7863eefdd4` | `248f6dfc62ab71bb01779d082145c5390db1690c` | `net10.0` | `net11.0` |
| Proceedings | `a0c9cd3e011084a24603e72dd0d089fdbbd38795` | `7575737912f56d63af4734d8bf77e12b94ce1d3c` | `net10.0` | `net11.0` |
| Tenancy | `c37d1c189f60233526dd83de34b15f12876be786` | `d9bb87fd42ad7cc9f381f78ec778d9b2c1157ed1` | `net10.0` | `net11.0` |

The local `origin/develop` refs in the six shared checkouts were stale, so the snapshot used current remote branch refs and read-only source retrieval. The Tenancy file was read from a temporary bare clone; the other five project files were read from the remote raw source. No API branch, tag, PR, or worktree was changed.

## Isolated pilot and current limits

This PR's `infra-dotnet11-pilot` root defines one separate Tenancy API pilot function `vyracare-dotnet11-pilot-dev` and alias `dotnet11-pilot`, with `enable_pilot=false` by default. It is not wired to any of the six existing API functions, API Gateway integrations, `live` aliases, or current runtime resources. Terraform tests cover the disabled no-op, a fully synthetic enabled plan, and rejection of missing inputs.

The pilot defaults match the Tenancy API bootstrapper environment names: `MONGO_PARAMETER_NAME`, `JWT_PARAMETER_NAME`, and `TENANCY_INTERNAL_API_KEY_PARAMETER_NAME`. Its execution policy only reads three explicit SecureString ARNs under `/vyracare/dotnet11-pilot-dev/` and only decrypts the explicitly provided KMS key ARNs. The OIDC trust defaults to `vyracare/vyracare-api-tenancy`, the `dotnet11-dev-pilot` GitHub Environment, and branch `develop`.

Before an enabled plan, the following external inputs must exist and be reviewed: a private, versioned artifact bucket and exact staged ZIP key/object-version/digest; the three dedicated SSM SecureString ARNs and KMS key ARNs; the account's GitHub OIDC provider ARN; and an approved remote Terraform state bucket/key/locking configuration. The module does not create the artifact bucket or state backend. It does not verify the secret values, parameter contents, key policies, or bucket controls.

The pilot function has no API Gateway integration by design. It can be directly invoked for an isolated runtime check, but a full HTTP route/authentication smoke requires a separate pilot endpoint design. No Lambda/function, IAM role, artifact, route, or state resource has been created or changed. No AWS pilot or managed-Lambda .NET 11 validation has occurred.

## Safe next steps after this PR

1. Run restore, unit tests, self-contained `linux-x64` publish, structural package validation, and synthetic RIE checks for each `develop` API at its recorded SHA. Confirm .NET 11 patch versions and dependency advisories, and confirm the workflows actually run for each repo.
2. Supply the external inputs above for the isolated Tenancy pilot and create a separate test route/invocation plan. Review the Terraform plan to show only the fixed pilot function, dedicated roles, candidate alias, log group, and narrow policies.
3. Execute one Dev pilot, validate bootstrap/startup, SSM/KMS access, protected routes, tenant isolation, logs, and alias rollback. Keep all six existing Lambda functions and live aliases on their current managed `dotnet10` runtime during this stage.
4. After the pilot passes, promote API code and runtime one API at a time in `Dev → HML → Prod`, with CI, endpoint smoke, permission/tenant checks, and rollback evidence at each environment. Only then consider merging the `develop` .NET 11 targets into `main` and connecting existing API routes to a reviewed candidate alias.

## Synthetic package checks

The workflow `ci-dotnet11-synthetic.yml` is a reusable packaging/emulator workflow with synthetic configuration; it does not deploy to AWS. `validate_dotnet11_publish.py` checks package structure, size, symlinks, ELF Linux x86-64, bootstrap, and .NET 11 framework versions. The synthetic staging tool replaces `appsettings` with synthetic values, but these checks do not prove that a real package has no credentials or that it behaves correctly in AWS.

The tests use mocked providers and synthetic files. They validate Terraform configuration and local package gates only.

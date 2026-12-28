mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }

  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/vyracare-dotnet11-pilot-dev-exec" }
  }

  mock_resource "aws_lambda_function" {
    defaults = {
      version = "1"
      arn     = "arn:aws:lambda:us-east-1:123456789012:function:vyracare-dotnet11-pilot-dev"
    }
  }

  mock_resource "aws_lambda_alias" {
    defaults = { arn = "arn:aws:lambda:us-east-1:123456789012:function:vyracare-dotnet11-pilot-dev:dotnet11-pilot" }
  }
}

run "disabled_is_noop_by_default" {
  command = plan

  assert {
    condition     = length(aws_lambda_function.pilot) == 0 && length(aws_lambda_alias.pilot) == 0
    error_message = "A normal plan must not create the .NET 11 pilot unless enable_pilot is explicitly true."
  }

  assert {
    condition     = output.pilot_function_name == null && output.pilot_deploy_role_arn == null && output.pilot_preflight_role_arn == null
    error_message = "Disabled pilot outputs must be null."
  }

  assert {
    condition     = length(aws_iam_role_policy.pilot_state_backend) == 0
    error_message = "The disabled pilot must not attach any state backend permissions."
  }
}

run "enabled_plan_is_separate_and_uses_only_dedicated_inputs" {
  command = plan

  variables {
    enable_pilot                   = true
    github_oidc_provider_arn       = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
    github_repository              = "vyracare/vyracare-api-tenancy"
    artifact_bucket_name           = "vyracare-dotnet-pilot-artifacts-example"
    artifact_bucket_region         = "us-east-1"
    artifact_key                   = "dotnet11/dev/vyracare-dotnet11-pilot-dev/0000000000000000000000000000000000000000000000000000000000000000.zip"
    artifact_object_version        = "synthetic-object-version"
    artifact_sha256_hex            = "0000000000000000000000000000000000000000000000000000000000000000"
    artifact_sha256_base64         = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
    mongo_parameter_arn            = "arn:aws:ssm:us-east-1:123456789012:parameter/vyracare/dotnet11-pilot-dev/mongo"
    jwt_parameter_arn              = "arn:aws:ssm:us-east-1:123456789012:parameter/vyracare/dotnet11-pilot-dev/jwt"
    internal_api_key_parameter_arn = "arn:aws:ssm:us-east-1:123456789012:parameter/vyracare/dotnet11-pilot-dev/internal-api-key"
    parameter_kms_key_arns         = ["arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"]
    parameter_environment_keys     = { mongo = "MONGO_PARAMETER_NAME", jwt = "JWT_PARAMETER_NAME", internal_api_key = "TENANCY_INTERNAL_API_KEY_PARAMETER_NAME" }
  }

  assert {
    condition     = aws_lambda_function.pilot[0].function_name == "vyracare-dotnet11-pilot-dev" && aws_lambda_function.pilot[0].runtime == "provided.al2023" && aws_lambda_function.pilot[0].handler == "bootstrap"
    error_message = "The only function must be the fixed, isolated .NET 11 custom runtime pilot."
  }

  assert {
    condition     = aws_lambda_alias.pilot[0].name == "dotnet11-pilot" && aws_lambda_alias.pilot[0].function_name == aws_lambda_function.pilot[0].function_name
    error_message = "The candidate alias must target the isolated pilot function only."
  }

  assert {
    condition = jsondecode(aws_iam_role_policy.pilot_parameters[0].policy).Statement[0].Resource == [
      "arn:aws:ssm:us-east-1:123456789012:parameter/vyracare/dotnet11-pilot-dev/mongo",
      "arn:aws:ssm:us-east-1:123456789012:parameter/vyracare/dotnet11-pilot-dev/jwt",
      "arn:aws:ssm:us-east-1:123456789012:parameter/vyracare/dotnet11-pilot-dev/internal-api-key"
    ]
    error_message = "The execution role must only read the three explicit dedicated pilot parameters."
  }

  assert {
    condition     = jsondecode(aws_iam_role_policy.pilot_parameter_kms[0].policy).Statement[0].Resource == ["arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"]
    error_message = "The execution role must only decrypt the explicit pilot parameter KMS key."
  }

  assert {
    condition = alltrue([
      for policy in [aws_iam_role.pilot_deploy[0].assume_role_policy, aws_iam_role.pilot_preflight[0].assume_role_policy] :
      jsondecode(policy).Statement[0].Condition == {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = "repo:vyracare@232079025/vyracare-api-tenancy@1411848232:environment:dotnet11-dev-pilot"
        }
      }
    ])
    error_message = "Both roles must trust the exact immutable Tenancy environment subject and STS audience."
  }

  assert {
    condition = alltrue([
      for statement in jsondecode(aws_iam_role_policy.pilot_preflight[0].policy).Statement :
      statement.Resource == "arn:aws:lambda:us-east-1:123456789012:function:vyracare-dotnet11-pilot-dev"
    ]) && jsondecode(aws_iam_role_policy.pilot_preflight[0].policy).Statement[1].Action[0] == "lambda:GetAlias"
    error_message = "GetAlias must be authorized on the pilot function ARN without an alias suffix."
  }

  assert {
    condition = (
      jsondecode(aws_iam_role_policy.pilot_state_backend[0].policy).Statement[0].Resource == "arn:aws:s3:::vyracare-terraform-state-510253726006" &&
      jsondecode(aws_iam_role_policy.pilot_state_backend[0].policy).Statement[0].Condition.StringEquals["s3:prefix"] == "vyracare-dotnet11-pilot/dev/terraform.tfstate" &&
      jsondecode(aws_iam_role_policy.pilot_state_backend[0].policy).Statement[1].Resource == "arn:aws:s3:::vyracare-terraform-state-510253726006/vyracare-dotnet11-pilot/dev/terraform.tfstate" &&
      jsondecode(aws_iam_role_policy.pilot_state_backend[0].policy).Statement[2].Resource == "arn:aws:s3:::vyracare-terraform-state-510253726006/vyracare-dotnet11-pilot/dev/terraform.tfstate.tflock"
    )
    error_message = "State access must be limited to the fixed pilot object, its lock file, and exact list prefix."
  }

  assert {
    condition = (
      jsondecode(aws_iam_role_policy.pilot_state_backend[0].policy).Statement[1].Action == ["s3:GetObject", "s3:PutObject"] &&
      jsondecode(aws_iam_role_policy.pilot_state_backend[0].policy).Statement[2].Action == ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    )
    error_message = "The state file must not have delete permission; only the lock object may be deleted."
  }
}

run "enabled_pins_requested_alias_version" {
  command = plan

  variables {
    pilot_jwt_validation = {
      issuer   = "https://issuer.example.invalid/dev"
      audience = "vyracare-pilot-test"
    }
    enable_pilot                   = true
    pilot_alias_function_version   = "1"
    github_oidc_provider_arn       = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
    github_repository              = "vyracare/vyracare-api-tenancy"
    artifact_bucket_name           = "vyracare-dotnet-pilot-artifacts-example"
    artifact_bucket_region         = "us-east-1"
    artifact_key                   = "dotnet11/dev/vyracare-dotnet11-pilot-dev/0000000000000000000000000000000000000000000000000000000000000000.zip"
    artifact_object_version        = "synthetic-object-version"
    artifact_sha256_hex            = "0000000000000000000000000000000000000000000000000000000000000000"
    artifact_sha256_base64         = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
    mongo_parameter_arn            = "arn:aws:ssm:us-east-1:123456789012:parameter/vyracare/dotnet11-pilot-dev/mongo"
    jwt_parameter_arn              = "arn:aws:ssm:us-east-1:123456789012:parameter/vyracare/dotnet11-pilot-dev/jwt"
    internal_api_key_parameter_arn = "arn:aws:ssm:us-east-1:123456789012:parameter/vyracare/dotnet11-pilot-dev/internal-api-key"
    parameter_kms_key_arns         = ["arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"]
    parameter_environment_keys     = { mongo = "MONGO_PARAMETER_NAME", jwt = "JWT_PARAMETER_NAME", internal_api_key = "TENANCY_INTERNAL_API_KEY_PARAMETER_NAME" }
  }

  assert {
    condition = (
      aws_lambda_function.pilot[0].environment[0].variables["Jwt__Issuer"] == "https://issuer.example.invalid/dev" &&
      aws_lambda_function.pilot[0].environment[0].variables["Jwt__Audience"] == "vyracare-pilot-test" &&
      aws_lambda_function.pilot[0].environment[0].variables["JWT_PARAMETER_NAME"] == "vyracare/dotnet11-pilot-dev/jwt"
    )
    error_message = "The isolated candidate must receive the public Dev issuer and audience while the signing key remains in SSM."
  }

  assert {
    condition     = aws_lambda_alias.pilot[0].function_version == "1"
    error_message = "An explicit rollback target must remain selected instead of following the newest Lambda version."
  }
}

run "enabled_rejects_parameter_outside_pilot_prefix" {
  command = plan

  variables {
    enable_pilot                   = true
    github_oidc_provider_arn       = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
    github_repository              = "vyracare/vyracare-api-tenancy"
    artifact_bucket_name           = "vyracare-dotnet-pilot-artifacts-example"
    artifact_bucket_region         = "us-east-1"
    artifact_key                   = "dotnet11/dev/vyracare-dotnet11-pilot-dev/0000000000000000000000000000000000000000000000000000000000000000.zip"
    artifact_object_version        = "synthetic-object-version"
    artifact_sha256_hex            = "0000000000000000000000000000000000000000000000000000000000000000"
    artifact_sha256_base64         = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
    mongo_parameter_arn            = "arn:aws:ssm:us-east-1:123456789012:parameter/vyracare/dotnet11-pilot-dev/mongo"
    jwt_parameter_arn              = "arn:aws:ssm:us-east-1:123456789012:parameter/vyracare/shared/jwt-prod"
    internal_api_key_parameter_arn = "arn:aws:ssm:us-east-1:123456789012:parameter/vyracare/dotnet11-pilot-dev/internal-api-key"
    parameter_kms_key_arns         = ["arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"]
    parameter_environment_keys     = { mongo = "MONGO_PARAMETER_NAME", jwt = "JWT_PARAMETER_NAME", internal_api_key = "TENANCY_INTERNAL_API_KEY_PARAMETER_NAME" }
  }

  expect_failures = [aws_lambda_function.pilot]
}

run "enabled_rejects_artifact_bucket_in_other_region" {
  command = plan

  variables {
    enable_pilot                   = true
    github_oidc_provider_arn       = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
    github_repository              = "vyracare/vyracare-api-tenancy"
    artifact_bucket_name           = "vyracare-dotnet-pilot-artifacts-example"
    artifact_bucket_region         = "us-west-2"
    artifact_key                   = "dotnet11/dev/vyracare-dotnet11-pilot-dev/0000000000000000000000000000000000000000000000000000000000000000.zip"
    artifact_object_version        = "synthetic-object-version"
    artifact_sha256_hex            = "0000000000000000000000000000000000000000000000000000000000000000"
    artifact_sha256_base64         = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
    mongo_parameter_arn            = "arn:aws:ssm:us-east-1:123456789012:parameter/vyracare/dotnet11-pilot-dev/mongo"
    jwt_parameter_arn              = "arn:aws:ssm:us-east-1:123456789012:parameter/vyracare/dotnet11-pilot-dev/jwt"
    internal_api_key_parameter_arn = "arn:aws:ssm:us-east-1:123456789012:parameter/vyracare/dotnet11-pilot-dev/internal-api-key"
    parameter_kms_key_arns         = ["arn:aws:kms:us-east-1:123456789012:key/11111111-1111-1111-1111-111111111111"]
    parameter_environment_keys     = { mongo = "MONGO_PARAMETER_NAME", jwt = "JWT_PARAMETER_NAME", internal_api_key = "TENANCY_INTERNAL_API_KEY_PARAMETER_NAME" }
  }

  expect_failures = [aws_lambda_function.pilot]
}

run "enabled_missing_inputs_fails_closed" {
  command = plan

  variables {
    enable_pilot             = true
    github_oidc_provider_arn = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
  }

  expect_failures = [terraform_data.required_inputs]
}

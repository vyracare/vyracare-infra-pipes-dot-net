mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }

  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/vyracare-test-api-dev-exec" }
  }

  mock_resource "aws_lambda_function" {
    defaults = {
      version = "7"
      arn     = "arn:aws:lambda:us-east-1:123456789012:function:vyracare-test-api-dev"
    }
  }

  mock_resource "aws_apigatewayv2_api" {
    defaults = {
      id            = "abc123"
      execution_arn = "arn:aws:execute-api:us-east-1:123456789012:abc123"
    }
  }
}

variables {
  api_gateway_name     = "vyracare-test-api"
  lambda_function_name = "vyracare-test-api-dev"
  lambda_handler       = "Vyracare.Api"
  lambda_assembly_name = "Vyracare.Api"
  route_base_path      = "api/test"
  lambda_source_dir    = "tests/fixtures/dotnet11"
  env_suffix           = "dev"
  cors_allow_origins    = ["https://dnhcnj7sdnfel.cloudfront.net", "https://localhost", "capacitor://localhost", "http://localhost:4200"]
}

run "managed_runtime_default_is_preserved" {
  command = apply

  assert {
    condition     = aws_lambda_function.backend_api.runtime == "dotnet10"
    error_message = "The default release path must remain on managed .NET 10."
  }

  assert {
    condition     = aws_lambda_alias.backend_api_live.function_version == aws_lambda_function.backend_api.version
    error_message = "Managed .NET 10 must continue moving the live alias to its published version."
  }
}

run "custom_runtime_uses_s3_version_and_keeps_live_pinned" {
  command = apply

  variables {
    lambda_runtime_mode          = "dotnet11-custom-al2023"
    lambda_live_alias_version    = "12"
    lambda_artifact_bucket_name  = "vyracare-lambda-artifacts-123456789012-us-east-1-abcdef12"
    lambda_s3_key                = "dotnet11/dev/api/commit/digest.zip"
    lambda_s3_object_version     = "object-version-1"
    lambda_package_sha256        = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
    lambda_environment_variables = { DOTNET_SYSTEM_GLOBALIZATION_APPLOCALICU = "67" }
  }

  assert {
    condition     = aws_lambda_function.backend_api.runtime == "provided.al2023" && aws_lambda_function.backend_api.handler == "bootstrap"
    error_message = "The candidate must use the custom Amazon Linux 2023 runtime and bootstrap handler."
  }

  assert {
    condition     = aws_lambda_function.backend_api.s3_bucket == "vyracare-lambda-artifacts-123456789012-us-east-1-abcdef12" && aws_lambda_function.backend_api.s3_key == "dotnet11/dev/api/commit/digest.zip" && aws_lambda_function.backend_api.s3_object_version == "object-version-1"
    error_message = "The candidate must use the exact immutable S3 object version."
  }

  assert {
    condition     = aws_lambda_alias.backend_api_live.function_version == "12" && aws_lambda_alias.backend_api_dotnet11_pilot[0].function_version == aws_lambda_function.backend_api.version
    error_message = "The custom candidate must stay isolated from the pinned live alias."
  }

  assert {
    condition     = aws_s3_bucket_versioning.dotnet11_artifacts[0].versioning_configuration[0].status == "Enabled"
    error_message = "The artifact store must retain immutable S3 object versions."
  }
}

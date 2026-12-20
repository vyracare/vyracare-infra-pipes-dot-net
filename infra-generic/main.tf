terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
    archive = {
      source = "hashicorp/archive"
    }
  }
}

provider "aws" {
  region = var.region
}

data "aws_caller_identity" "current" {}

locals {
  lambda_source_dir_input = trimspace(var.lambda_source_dir)
  lambda_source_dir       = abspath(local.lambda_source_dir_input)
  normalized_env_suffix   = trimspace(var.env_suffix)
  resource_suffix         = local.normalized_env_suffix == "prod" ? "" : "-${local.normalized_env_suffix}"
  api_gateway_full_name   = "${var.api_gateway_name}${local.resource_suffix}"
  dotnet11_custom         = var.lambda_runtime_mode == "dotnet11-custom-al2023"
  lambda_uses_s3          = local.dotnet11_custom && trimspace(var.lambda_s3_key) != ""
  lambda_assembly_name    = trimspace(var.lambda_assembly_name) != "" ? trimspace(var.lambda_assembly_name) : trimspace(var.lambda_handler)
}

resource "aws_apigatewayv2_api" "http_api" {
  name          = local.api_gateway_full_name
  protocol_type = "HTTP"

  cors_configuration {
    allow_origins = var.cors_allow_origins
    allow_methods = ["OPTIONS", "GET", "POST", "PUT", "PATCH", "DELETE"]
    allow_headers = distinct(concat([
      "authorization",
      "content-type",
      "x-amz-date",
      "x-api-key",
      "x-amz-security-token",
      "x-amz-user-agent"
    ], tolist(var.cors_extra_allow_headers)))
    max_age = 3600
  }
}

data "archive_file" "lambda" {
  count       = local.dotnet11_custom ? 0 : 1
  type        = "zip"
  source_dir  = local.lambda_source_dir
  output_path = "${path.module}/lambda.zip"
}

resource "aws_s3_bucket" "dotnet11_artifacts" {
  count         = trimspace(var.lambda_artifact_bucket_name) != "" ? 1 : 0
  bucket        = var.lambda_artifact_bucket_name
  force_destroy = false

  tags = {
    Environment = var.env_suffix
    Project     = var.api_gateway_name
    Purpose     = "Lambda deployment artifacts"
  }
}

resource "aws_s3_bucket_versioning" "dotnet11_artifacts" {
  count  = trimspace(var.lambda_artifact_bucket_name) != "" ? 1 : 0
  bucket = aws_s3_bucket.dotnet11_artifacts[0].id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "dotnet11_artifacts" {
  count  = trimspace(var.lambda_artifact_bucket_name) != "" ? 1 : 0
  bucket = aws_s3_bucket.dotnet11_artifacts[0].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "dotnet11_artifacts" {
  count                   = trimspace(var.lambda_artifact_bucket_name) != "" ? 1 : 0
  bucket                  = aws_s3_bucket.dotnet11_artifacts[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_policy" "dotnet11_artifacts" {
  count  = trimspace(var.lambda_artifact_bucket_name) != "" ? 1 : 0
  bucket = aws_s3_bucket.dotnet11_artifacts[0].id
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Sid       = "DenyInsecureTransport",
      Effect    = "Deny",
      Principal = "*",
      Action    = "s3:*",
      Resource  = [aws_s3_bucket.dotnet11_artifacts[0].arn, "${aws_s3_bucket.dotnet11_artifacts[0].arn}/*"],
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })

  depends_on = [aws_s3_bucket_public_access_block.dotnet11_artifacts]
}

resource "aws_s3_bucket_lifecycle_configuration" "dotnet11_artifacts" {
  count  = trimspace(var.lambda_artifact_bucket_name) != "" ? 1 : 0
  bucket = aws_s3_bucket.dotnet11_artifacts[0].id

  rule {
    id     = "retain-lambda-artifact-versions-one-year"
    status = "Enabled"
    filter { prefix = "" }
    expiration { days = 365 }
    noncurrent_version_expiration { noncurrent_days = 365 }
  }

  depends_on = [aws_s3_bucket_versioning.dotnet11_artifacts]
}

resource "aws_iam_role" "lambda_exec" {
  name = "${var.lambda_function_name}-exec"

  assume_role_policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Action    = "sts:AssumeRole",
      Effect    = "Allow",
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "lambda_logs" {
  role       = aws_iam_role.lambda_exec.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy" "lambda_secrets_manager" {
  name = "${var.lambda_function_name}-parameter-store"
  role = aws_iam_role.lambda_exec.id

  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect = "Allow",
        Action = [
          "ssm:GetParameter",
          "ssm:GetParameters"
        ],
        Resource = "arn:aws:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter/vyracare/*"
      }
    ]
  })
}

resource "aws_lambda_function" "backend_api" {
  function_name     = var.lambda_function_name
  role              = aws_iam_role.lambda_exec.arn
  handler           = local.dotnet11_custom ? "bootstrap" : var.lambda_handler
  runtime           = local.dotnet11_custom ? "provided.al2023" : "dotnet10"
  memory_size       = var.lambda_memory_mb
  filename          = local.dotnet11_custom ? (local.lambda_uses_s3 ? null : var.lambda_package_zip) : data.archive_file.lambda[0].output_path
  s3_bucket         = local.lambda_uses_s3 ? var.lambda_artifact_bucket_name : null
  s3_key            = local.lambda_uses_s3 ? var.lambda_s3_key : null
  s3_object_version = local.lambda_uses_s3 ? var.lambda_s3_object_version : null
  source_code_hash  = local.dotnet11_custom ? var.lambda_package_sha256 : data.archive_file.lambda[0].output_base64sha256
  publish           = true
  timeout           = 30
  architectures     = ["x86_64"]

  environment {
    variables = var.lambda_environment_variables
  }

  lifecycle {
    precondition {
      condition = !local.dotnet11_custom || alltrue([
        for relative in ["bootstrap", "lib/libicudata.so.67", "lib/libicui18n.so.67", "lib/libicuuc.so.67"] :
        fileexists("${local.lambda_source_dir}/${relative}")
      ])
      error_message = "The .NET 11 custom runtime requires a staged bootstrap and all three app-local ICU 67 libraries."
    }
    precondition {
      condition     = !local.dotnet11_custom || lookup(var.lambda_environment_variables, "DOTNET_SYSTEM_GLOBALIZATION_APPLOCALICU", "") == "67"
      error_message = "The .NET 11 custom runtime requires DOTNET_SYSTEM_GLOBALIZATION_APPLOCALICU=67."
    }
    precondition {
      condition = !local.dotnet11_custom || alltrue([
        can(regex("^[A-Za-z0-9][A-Za-z0-9_.-]*$", local.lambda_assembly_name)),
        !strcontains(local.lambda_assembly_name, ".."),
        fileexists("${local.lambda_source_dir}/${local.lambda_assembly_name}.dll"),
        fileexists("${local.lambda_source_dir}/${local.lambda_assembly_name}.deps.json"),
        fileexists("${local.lambda_source_dir}/${local.lambda_assembly_name}.runtimeconfig.json"),
        fileexists("${local.lambda_source_dir}/libcoreclr.so"),
        fileexists("${local.lambda_source_dir}/libhostfxr.so"),
        fileexists("${local.lambda_source_dir}/libhostpolicy.so")
      ])
      error_message = "The custom runtime requires a safe assembly name, application files and self-contained .NET runtime libraries."
    }
    precondition {
      condition     = !local.dotnet11_custom || (var.env_suffix == "dev" && endswith(var.lambda_function_name, "-dev"))
      error_message = "The .NET 11 custom runtime is restricted to an explicitly suffixed Dev Lambda."
    }
    precondition {
      condition     = !local.dotnet11_custom || trimspace(var.lambda_live_alias_version) != ""
      error_message = "A .NET 11 pilot must pin the existing live alias version before updating $LATEST."
    }
    precondition {
      condition = !local.dotnet11_custom || (local.lambda_uses_s3 ? (
        trimspace(var.lambda_artifact_bucket_name) != "" && trimspace(var.lambda_s3_object_version) != "" &&
        can(regex("^[A-Za-z0-9+/]{43}=$", var.lambda_package_sha256))
        ) : (
        trimspace(var.lambda_package_zip) != "" && fileexists(var.lambda_package_zip) &&
        filesize(var.lambda_package_zip) <= 50 * 1024 * 1024 &&
        can(regex("^[A-Za-z0-9+/]{43}=$", var.lambda_package_sha256))
      ))
      error_message = "The .NET 11 package must be a validated direct ZIP under 50 MiB or an S3 versioned artifact with its SHA-256."
    }
  }
}

resource "aws_cloudwatch_log_group" "lambda_logs" {
  name              = "/aws/lambda/${aws_lambda_function.backend_api.function_name}"
  retention_in_days = 14

  tags = {
    Environment = var.env_suffix
    Project     = var.api_gateway_name
  }
}

resource "aws_lambda_alias" "backend_api_live" {
  name             = "live"
  description      = "Alias para API Gateway usar a versão publicada"
  function_name    = aws_lambda_function.backend_api.function_name
  function_version = local.dotnet11_custom ? var.lambda_live_alias_version : aws_lambda_function.backend_api.version
}

resource "aws_lambda_alias" "backend_api_dotnet11_pilot" {
  count            = local.dotnet11_custom ? 1 : 0
  name             = "dotnet11-pilot"
  description      = "Alias isolado para validar .NET 11 em Dev antes de promover live"
  function_name    = aws_lambda_function.backend_api.function_name
  function_version = aws_lambda_function.backend_api.version
}

resource "aws_lambda_provisioned_concurrency_config" "backend_api" {
  count = var.lambda_provisioned_concurrency > 0 ? 1 : 0

  function_name                     = aws_lambda_function.backend_api.function_name
  qualifier                         = aws_lambda_alias.backend_api_live.name
  provisioned_concurrent_executions = var.lambda_provisioned_concurrency

  depends_on = [aws_lambda_alias.backend_api_live]
}

resource "aws_lambda_permission" "apigw" {
  statement_id_prefix = "AllowAPIGatewayInvoke-"
  action              = "lambda:InvokeFunction"
  function_name       = aws_lambda_function.backend_api.function_name
  qualifier           = aws_lambda_alias.backend_api_live.name
  principal           = "apigateway.amazonaws.com"
  source_arn          = "${aws_apigatewayv2_api.http_api.execution_arn}/*/*"
}

resource "aws_apigatewayv2_integration" "lambda_integration" {
  api_id                 = aws_apigatewayv2_api.http_api.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_alias.backend_api_live.invoke_arn
  integration_method     = "POST"
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "api_root" {
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "ANY /${var.route_base_path}"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_route" "api_proxy" {
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "ANY /${var.route_base_path}/{proxy+}"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_route" "swagger_root" {
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "ANY /swagger"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_route" "swagger_proxy" {
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "ANY /swagger/{proxy+}"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_route" "health" {
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "GET /health"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.http_api.id
  name        = "$default"
  auto_deploy = true
}

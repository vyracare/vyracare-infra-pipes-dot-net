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
  type        = "zip"
  source_dir  = local.lambda_source_dir
  output_path = "${path.module}/lambda.zip"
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
  function_name    = var.lambda_function_name
  role             = aws_iam_role.lambda_exec.arn
  handler          = var.lambda_handler
  runtime          = var.lambda_runtime_mode == "managed-dotnet10" ? "dotnet10" : "provided.al2023"
  memory_size      = var.lambda_memory_mb
  filename         = data.archive_file.lambda.output_path
  source_code_hash = data.archive_file.lambda.output_base64sha256
  publish          = true
  timeout          = 30

  environment {
    variables = var.lambda_environment_variables
  }

  lifecycle {
    precondition {
      condition = var.lambda_runtime_mode != "dotnet11-custom-al2023" || alltrue([
        for relative in ["bootstrap", "lib/libicudata.so.67", "lib/libicui18n.so.67", "lib/libicuuc.so.67"] :
        fileexists("${local.lambda_source_dir}/${relative}")
      ])
      error_message = "The .NET 11 custom runtime requires a bootstrap and all three app-local ICU 67 libraries."
    }
    precondition {
      condition     = var.lambda_runtime_mode != "dotnet11-custom-al2023" || lookup(var.lambda_environment_variables, "DOTNET_SYSTEM_GLOBALIZATION_APPLOCALICU", "") == "67"
      error_message = "The .NET 11 custom runtime requires DOTNET_SYSTEM_GLOBALIZATION_APPLOCALICU=67."
    }
    precondition {
      condition     = var.lambda_runtime_mode != "dotnet11-custom-al2023" || (can(regex("^[A-Za-z0-9][A-Za-z0-9_.-]*$", var.lambda_handler)) && !strcontains(var.lambda_handler, ".."))
      error_message = "The custom runtime handler must be a safe assembly name."
    }
    precondition {
      condition = var.lambda_runtime_mode != "dotnet11-custom-al2023" || alltrue([
        for relative in ["${var.lambda_handler}.dll", "${var.lambda_handler}.deps.json", "${var.lambda_handler}.runtimeconfig.json", "libcoreclr.so", "libhostfxr.so", "libhostpolicy.so"] :
        fileexists("${local.lambda_source_dir}/${relative}")
      ])
      error_message = "The custom runtime requires the application assembly, dependency and runtime configuration files, and .NET runtime libraries."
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

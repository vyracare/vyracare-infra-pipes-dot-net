terraform {
  required_providers {
    aws = { source = "hashicorp/aws" }
  }
}

provider "aws" {
  region = var.region
}

data "aws_caller_identity" "current" {}

locals {
  normalized_env_suffix = trimspace(var.env_suffix)
  resource_suffix       = local.normalized_env_suffix == "prod" ? "" : "-${local.normalized_env_suffix}"
}

# ------------------------------
# Cognito User Pool + App Client
# ------------------------------
resource "aws_cognito_user_pool" "user_pool" {
  name = "vyracare-user-pool${local.resource_suffix}"
  auto_verified_attributes = ["email"]
}

resource "aws_cognito_user_pool_client" "app_client" {
  name            = "vyracare-spa-client${local.resource_suffix}"
  user_pool_id    = aws_cognito_user_pool.user_pool.id
  generate_secret = false

  explicit_auth_flows = [
    "ALLOW_USER_PASSWORD_AUTH",
    "ALLOW_REFRESH_TOKEN_AUTH"
  ]

  allowed_oauth_flows       = ["code"]
  allowed_oauth_scopes      = ["openid", "email", "profile"]
  allowed_oauth_flows_user_pool_client = true

  callback_urls = ["http://localhost:4200/"]
  logout_urls   = ["http://localhost:4200/"]
}

# ------------------------------
# API Gateway
# ------------------------------
resource "aws_apigatewayv2_api" "http_api" {
  name          = "vyracare-api-authentication${local.resource_suffix}"
  protocol_type = "HTTP"

  cors_configuration {
    allow_origins = var.cors_allow_origins
    allow_methods = ["OPTIONS", "GET", "POST", "PUT", "PATCH", "DELETE"]
    allow_headers = [
      "authorization",
      "content-type",
      "x-amz-date",
      "x-api-key",
      "x-amz-security-token",
      "x-amz-user-agent"
    ]
    max_age = 3600
  }
}

# ------------------------------
# Lambda Function
# ------------------------------
locals {
  lambda_source_dir_input = trimspace(var.lambda_source_dir)
  lambda_source_dir       = abspath(local.lambda_source_dir_input)
}

data "archive_file" "lambda" {
  type        = "zip"
  source_dir  = local.lambda_source_dir
  output_path = "${path.module}/lambda.zip"
}

resource "aws_iam_role" "lambda_exec" {
  name = "vyracare-lambda-exec${local.resource_suffix}"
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
  name = "vyracare-lambda-parameter-store${local.resource_suffix}"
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

resource "aws_cloudwatch_log_group" "lambda_logs" {
  name              = "/aws/lambda/${aws_lambda_function.auth_api.function_name}"
  retention_in_days = 14

  tags = {
    Environment = var.env_suffix
    Project     = "vyracare-api-authentication"
  }

  lifecycle {
    prevent_destroy = false   # permite destruir logs quando necessario
    ignore_changes  = [retention_in_days] # evita recriação por mudança de retenção
  }
}


resource "aws_lambda_function" "auth_api" {
  function_name = var.lambda_function_name
  role          = aws_iam_role.lambda_exec.arn
  handler       = "Vyracare.Auth" # apenas o nome do assembly!
  runtime       = "dotnet10"
  memory_size   = var.lambda_memory_mb
  filename      = data.archive_file.lambda.output_path
  source_code_hash = data.archive_file.lambda.output_base64sha256
  publish = true
  timeout = 30

  environment {
    variables = var.lambda_environment_variables
  }
}

# Alias fixo para apontar o API Gateway para a versão publicada e permitir provisioned concurrency
resource "aws_lambda_alias" "auth_api_live" {
  name             = "live"
  description      = "Alias para API Gateway usar a versão publicada"
  function_name    = aws_lambda_function.auth_api.function_name
  function_version = aws_lambda_function.auth_api.version
}

# Provisioned Concurrency para reduzir cold start
resource "aws_lambda_provisioned_concurrency_config" "auth_api" {
  count                            = var.lambda_provisioned_concurrency > 0 ? 1 : 0
  function_name                     = aws_lambda_function.auth_api.function_name
  qualifier                         = aws_lambda_alias.auth_api_live.name
  provisioned_concurrent_executions = var.lambda_provisioned_concurrency

  # Garante ordem de aplicação: primeiro remove/atualiza alias, depois ativa provisioned concurrency
  depends_on = [aws_lambda_alias.auth_api_live]
}


resource "aws_lambda_permission" "apigw" {
  statement_id_prefix = "AllowAPIGatewayInvoke-"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.auth_api.function_name
  qualifier     = aws_lambda_alias.auth_api_live.name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.http_api.execution_arn}/*/*"
}


# ------------------------------
# API Gateway Integration + Authorizer
# ------------------------------
resource "aws_apigatewayv2_integration" "lambda_integration" {
  api_id             = aws_apigatewayv2_api.http_api.id
  integration_type   = "AWS_PROXY"
  integration_uri    = aws_lambda_alias.auth_api_live.invoke_arn
  integration_method = "POST"
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_authorizer" "jwt" {
  api_id          = aws_apigatewayv2_api.http_api.id
  name            = "jwt-authorizer"
  authorizer_type = "JWT"
  identity_sources = ["$request.header.Authorization"]

  jwt_configuration {
    audience = [aws_cognito_user_pool_client.app_client.id]
    issuer   = "https://cognito-idp.${var.region}.amazonaws.com/${aws_cognito_user_pool.user_pool.id}"
  }
}

# ------------------------------
# Rotas
# ------------------------------
# The application validates its own JWT; the Cognito authorizer above accepts a
# different issuer and cannot validate the authentication service's tokens.
resource "aws_apigatewayv2_route" "auth_me" {
  for_each  = toset(["GET /api/auth/me", "PUT /api/auth/me/photo", "PUT /api/auth/me/password"])
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = each.value
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_route" "health" {
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "GET /health"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_route" "auth_login" {
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "POST /api/auth/login"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_route" "auth_register" {
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "POST /api/auth/register"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_route" "auth_first_access_check" {
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "POST /api/auth/first-access/check"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_route" "auth_first_access_set_password" {
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "POST /api/auth/first-access/set-password"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_route" "auth_forgot_password" {
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "POST /api/auth/forgot-password"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_route" "auth_organization" {
  count     = contains(["dev", "hml", "prod"], var.env_suffix) ? 1 : 0
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "POST /api/auth/organization"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_route" "auth_employees_manage" {
  count     = contains(["dev", "hml", "prod"], var.env_suffix) ? 1 : 0
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "GET /api/auth/employees/manage"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_route" "auth_employees_search" {
  count     = contains(["dev", "hml", "prod"], var.env_suffix) ? 1 : 0
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "GET /api/auth/employees"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_route" "auth_employees_create" {
  count     = contains(["dev", "hml", "prod"], var.env_suffix) ? 1 : 0
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "POST /api/auth/employees"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_route" "auth_employees_detail" {
  count     = contains(["dev", "hml", "prod"], var.env_suffix) ? 1 : 0
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "GET /api/auth/employees/{id}"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_route" "auth_employees_delete" {
  count     = contains(["dev", "hml", "prod"], var.env_suffix) ? 1 : 0
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "DELETE /api/auth/employees/{id}"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_route" "auth_employees_update" {
  count     = contains(["dev", "hml", "prod"], var.env_suffix) ? 1 : 0
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "PUT /api/auth/employees/{id}"
  target    = "integrations/${aws_apigatewayv2_integration.lambda_integration.id}"
}

resource "aws_apigatewayv2_route" "auth_employees_status" {
  count     = contains(["dev", "hml", "prod"], var.env_suffix) ? 1 : 0
  api_id    = aws_apigatewayv2_api.http_api.id
  route_key = "PATCH /api/auth/employees/{id}/status"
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

# ------------------------------
# Stage
# ------------------------------
resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.http_api.id
  name        = "$default"
  auto_deploy = true
}


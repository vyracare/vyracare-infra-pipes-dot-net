mock_provider "aws" {}
mock_provider "archive" {}

variables {
  api_gateway_name     = "synthetic-api"
  lambda_function_name = "synthetic-function"
  lambda_handler       = "Synthetic"
  route_base_path      = "api/synthetic"
  lambda_source_dir    = "tests/cors-fixture"
}

run "default_keeps_existing_headers_only" {
  command = plan
  assert {
    condition = alltrue([
      for header in ["authorization", "content-type", "x-api-key", "x-amz-date", "x-amz-security-token", "x-amz-user-agent"] :
      contains(aws_apigatewayv2_api.http_api.cors_configuration[0].allow_headers, header)
    ]) && !contains(aws_apigatewayv2_api.http_api.cors_configuration[0].allow_headers, "idempotency-key")
    error_message = "Default CORS must preserve existing headers and not add idempotency."
  }
}

run "explicit_origins_are_applied_to_gateway" {
  command = plan
  variables {
    cors_allow_origins       = ["https://shell.example.invalid", "https://localhost"]
    cors_extra_allow_headers = ["idempotency-key", "x-invoice-client-version"]
  }
  assert {
    condition = (
      toset(aws_apigatewayv2_api.http_api.cors_configuration[0].allow_origins) ==
      toset(["https://shell.example.invalid", "https://localhost"])
      && contains(aws_apigatewayv2_api.http_api.cors_configuration[0].allow_headers, "idempotency-key")
      && contains(aws_apigatewayv2_api.http_api.cors_configuration[0].allow_headers, "x-invoice-client-version")
    )
    error_message = "The gateway must use only the configured origins and retain required request headers."
  }
}

run "default_preserves_wildcard" {
  command = plan
  assert {
    condition     = toset(aws_apigatewayv2_api.http_api.cors_configuration[0].allow_origins) == toset(["*"])
    error_message = "Existing callers must retain the default CORS origin until explicitly configured."
  }
}

run "explicitly_allows_idempotency" {
  command = plan
  variables {
    cors_extra_allow_headers = ["idempotency-key"]
  }
  assert {
    condition = alltrue([
      for header in ["idempotency-key", "authorization", "content-type", "x-api-key", "x-amz-date", "x-amz-security-token", "x-amz-user-agent"] :
      contains(aws_apigatewayv2_api.http_api.cors_configuration[0].allow_headers, header)
    ])
    error_message = "Opt-in CORS must add idempotency and preserve existing headers."
  }
}

run "rejects_invalid_header" {
  command = plan
  variables {
    cors_extra_allow_headers = ["bad header"]
  }
  expect_failures = [var.cors_extra_allow_headers]
}

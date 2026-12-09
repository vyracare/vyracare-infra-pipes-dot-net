mock_provider "aws" {}
mock_provider "archive" {}

variables {
  api_gateway_name     = "synthetic-api"
  lambda_function_name = "synthetic-function"
  lambda_handler       = "Synthetic"
  route_base_path      = "api/synthetic"
  lambda_source_dir    = "tests/cors-fixture"
}

run "allows_idempotency_and_existing_headers" {
  command = plan
  assert {
    condition = alltrue([
      for header in ["idempotency-key", "authorization", "content-type", "x-api-key", "x-amz-date", "x-amz-security-token", "x-amz-user-agent"] :
      contains(aws_apigatewayv2_api.http_api.cors_configuration[0].allow_headers, header)
    ])
    error_message = "CORS must allow the idempotency key and all existing headers."
  }
}

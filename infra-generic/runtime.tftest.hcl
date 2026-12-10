mock_provider "aws" {}
mock_provider "archive" {}

variables {
  api_gateway_name     = "synthetic-api"
  lambda_function_name = "synthetic-function"
  lambda_handler       = "Synthetic"
  route_base_path      = "api/synthetic"
  lambda_source_dir    = "tests/fixtures/empty"
}

run "managed_runtime_remains_default" {
  command = plan

  assert {
    condition     = aws_lambda_function.backend_api.runtime == "dotnet10"
    error_message = "Existing deployments must keep the managed .NET 10 runtime by default."
  }
}

run "reject_unknown_runtime" {
  command = plan
  variables {
    lambda_runtime_mode = "unknown"
  }
  expect_failures = [var.lambda_runtime_mode]
}

run "custom_runtime_requires_files" {
  command = plan
  variables {
    lambda_runtime_mode          = "dotnet11-custom-al2023"
    lambda_environment_variables = { DOTNET_SYSTEM_GLOBALIZATION_APPLOCALICU = "67" }
  }
  expect_failures = [aws_lambda_function.backend_api]
}

run "custom_runtime_requires_icu_configuration" {
  command = plan
  variables {
    lambda_runtime_mode = "dotnet11-custom-al2023"
    lambda_source_dir   = "tests/fixtures/full"
  }
  expect_failures = [aws_lambda_function.backend_api]
}

run "custom_runtime_with_required_inputs" {
  command = plan
  variables {
    lambda_runtime_mode          = "dotnet11-custom-al2023"
    lambda_source_dir            = "tests/fixtures/full"
    lambda_environment_variables = { DOTNET_SYSTEM_GLOBALIZATION_APPLOCALICU = "67" }
  }
  assert {
    condition     = aws_lambda_function.backend_api.runtime == "provided.al2023"
    error_message = "Custom .NET 11 runtime must use provided.al2023."
  }
}

run "custom_runtime_rejects_unsafe_handler" {
  command = plan
  variables {
    lambda_runtime_mode          = "dotnet11-custom-al2023"
    lambda_source_dir            = "tests/fixtures/full"
    lambda_handler               = "../Synthetic"
    lambda_environment_variables = { DOTNET_SYSTEM_GLOBALIZATION_APPLOCALICU = "67" }
  }
  expect_failures = [aws_lambda_function.backend_api]
}

run "custom_runtime_rejects_missing_application_files" {
  command = plan
  variables {
    lambda_runtime_mode          = "dotnet11-custom-al2023"
    lambda_source_dir            = "tests/fixtures/full"
    lambda_handler               = "Other"
    lambda_environment_variables = { DOTNET_SYSTEM_GLOBALIZATION_APPLOCALICU = "67" }
  }
  expect_failures = [aws_lambda_function.backend_api]
}

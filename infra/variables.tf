variable "region" {
  type    = string
  default = "us-east-1"
}

variable "env_suffix" {
  type    = string
  default = "dev"
}

variable "cors_allow_origins" {
  description = "Explicit allowed origins for API Gateway CORS"
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.cors_allow_origins) > 0 && !contains(var.cors_allow_origins, "*")
    error_message = "At least one explicit CORS origin is required; wildcard origins are not allowed."
  }
}

variable "api_id" {
  description = "Existing API Gateway ID to reuse"
  default     = ""
}

variable "authorizer_id" {
  description = "Existing API Gateway authorizer id for jwt-authorizer"
  type        = string
  default     = ""
}

variable "route_id_auth_login" {
  description = "Existing route id for POST /api/auth/login"
  type        = string
  default     = ""
}

variable "route_id_auth_register" {
  description = "Existing route id for POST /api/auth/register"
  type        = string
  default     = ""
}

variable "route_id_auth_first_access_check" {
  description = "Existing route id for POST /api/auth/first-access/check"
  type        = string
  default     = ""
}

variable "route_id_auth_first_access_set_password" {
  description = "Existing route id for POST /api/auth/first-access/set-password"
  type        = string
  default     = ""
}

variable "route_id_auth_forgot_password" {
  description = "Existing route id for POST /api/auth/forgot-password"
  type        = string
  default     = ""
}

variable "lambda_function_name" {
  default = "vyracare-api-authentication"
}

variable "lambda_source_dir" {
  type        = string
  description = "Absolute path to the published Lambda project directory"
  nullable    = false

  validation {
    condition     = trimspace(var.lambda_source_dir) != ""
    error_message = "lambda_source_dir must be a non-empty path."
  }
}

variable "user_pool_client_id" {
  default = ""
}

variable "user_pool_id" {
  default = ""
}

variable "lambda_memory_mb" {
  description = "Lambda memory in MB (increases CPU proportionally)"
  type        = number
  default     = 1024
}

variable "lambda_provisioned_concurrency" {
  description = "Provisioned concurrency (0 disables)"
  type        = number
  default     = 0
}

variable "lambda_environment_variables" {
  description = "Environment variables injected into the Lambda function"
  type        = map(string)
  default     = {}
}

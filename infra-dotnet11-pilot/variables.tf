variable "region" {
  type    = string
  default = "us-east-1"
}

variable "enable_pilot" {
  description = "Creates only the named isolated .NET 11 pilot resources. Defaults off."
  type        = bool
  default     = false
}

variable "pilot_alias_function_version" {
  description = "Optional published version pin used to keep an emergency alias rollback stable. Empty follows the newest version."
  type        = string
  default     = ""

  validation {
    condition     = var.pilot_alias_function_version == "" || can(regex("^[1-9][0-9]*$", var.pilot_alias_function_version))
    error_message = "pilot_alias_function_version must be empty or a positive published Lambda version number."
  }
}

variable "github_oidc_provider_arn" {
  type    = string
  default = ""
}

variable "github_repository" {
  description = "Exact owner/repository allowed to assume the pilot deployment role."
  type        = string
  default     = "vyracare/vyracare-api-tenancy"
}

variable "github_oidc_branch" {
  description = "Exact Git branch allowed to assume the isolated pilot deployment role; no GitHub Environment is required."
  type        = string
  default     = "develop"

  validation {
    condition = (
      can(regex("^[A-Za-z0-9][A-Za-z0-9._/-]*$", var.github_oidc_branch)) &&
      !strcontains(var.github_oidc_branch, "..") &&
      !strcontains(var.github_oidc_branch, "//") &&
      !endswith(var.github_oidc_branch, "/") &&
      !endswith(var.github_oidc_branch, ".")
    )
    error_message = "github_oidc_branch must be one exact, valid-looking branch name without wildcards or ambiguous separators."
  }
}

variable "artifact_bucket_name" {
  description = "Existing, versioned, private artifact bucket; the module does not create or manage it."
  type        = string
  default     = ""
}

variable "artifact_bucket_region" {
  type    = string
  default = ""
}

variable "artifact_key" {
  description = "Content-addressed ZIP key under the fixed pilot prefix."
  type        = string
  default     = ""
}

variable "artifact_object_version" {
  description = "Immutable version ID returned by staging the package to S3."
  type        = string
  default     = ""
}

variable "artifact_sha256_hex" {
  description = "Lowercase SHA-256 hex digest used as the content-addressed S3 key component."
  type        = string
  default     = ""
}

variable "artifact_sha256_base64" {
  description = "SHA-256 digest of the exact ZIP bytes, Base64 encoded."
  type        = string
  default     = ""
}

variable "mongo_parameter_arn" {
  description = "Dedicated pilot MongoDB SecureString parameter ARN, never its value."
  type        = string
  default     = ""
}

variable "jwt_parameter_arn" {
  description = "Dedicated pilot JWT signing SecureString parameter ARN, never its value."
  type        = string
  default     = ""
}

variable "internal_api_key_parameter_arn" {
  description = "Dedicated pilot internal API key SecureString parameter ARN, never its value."
  type        = string
  default     = ""
}

variable "parameter_kms_key_arns" {
  description = "Explicit KMS key ARNs that encrypt the dedicated SSM SecureString values."
  type        = list(string)
  default     = []
}

variable "parameter_environment_keys" {
  description = "Application-supported environment variable names that receive the dedicated SSM parameter names."
  type = object({
    mongo            = string
    jwt              = string
    internal_api_key = string
  })
  default = {
    mongo            = "MONGO_PARAMETER_NAME"
    jwt              = "JWT_PARAMETER_NAME"
    internal_api_key = "TENANCY_INTERNAL_API_KEY_PARAMETER_NAME"
  }
}

locals {
  enable_input_checks = !var.enable_pilot || (
    trimspace(var.github_oidc_provider_arn) != "" &&
    trimspace(var.github_repository) != "" &&
    trimspace(var.artifact_bucket_name) != "" &&
    trimspace(var.artifact_bucket_region) != "" &&
    trimspace(var.artifact_key) != "" &&
    trimspace(var.artifact_object_version) != "" &&
    trimspace(var.artifact_sha256_hex) != "" &&
    trimspace(var.artifact_sha256_base64) != "" &&
    trimspace(var.mongo_parameter_arn) != "" &&
    trimspace(var.jwt_parameter_arn) != "" &&
    trimspace(var.internal_api_key_parameter_arn) != "" &&
    length(var.parameter_kms_key_arns) > 0 &&
    trimspace(var.parameter_environment_keys.mongo) != "" &&
    trimspace(var.parameter_environment_keys.jwt) != "" &&
    trimspace(var.parameter_environment_keys.internal_api_key) != "" &&
    length(distinct([var.parameter_environment_keys.mongo, var.parameter_environment_keys.jwt, var.parameter_environment_keys.internal_api_key])) == 3 &&
    alltrue([for key in [var.parameter_environment_keys.mongo, var.parameter_environment_keys.jwt, var.parameter_environment_keys.internal_api_key] : can(regex("^[A-Za-z_][A-Za-z0-9_]*$", key))])
  )
}

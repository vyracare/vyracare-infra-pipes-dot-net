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
  description = "Pilot repository. Must match the repository pinned by the IAM subject."
  type        = string
  default     = "vyracare/vyracare-api-tenancy"

  validation {
    condition     = var.github_repository == "vyracare/vyracare-api-tenancy"
    error_message = "The repository must match the immutable Tenancy OIDC subject."
  }
}

variable "github_oidc_branch" {
  description = "Pilot branch allowed by the dotnet11-dev-pilot GitHub Environment."
  type        = string
  default     = "develop"

  validation {
    condition     = var.github_oidc_branch == "develop"
    error_message = "The pilot GitHub Environment must allow only develop."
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

variable "pilot_jwt_validation" {
  description = "Optional public issuer and audience from the active Dev Auth API for authenticated pilot validation."
  type = object({
    issuer   = string
    audience = string
  })
  default = null

  validation {
    condition = var.pilot_jwt_validation == null ? true : alltrue([
      for value in [var.pilot_jwt_validation.issuer, var.pilot_jwt_validation.audience] :
      can(regex("^\\S+$", value))
    ])
    error_message = "Supply both a nonempty JWT issuer and audience without whitespace."
  }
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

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

variable "cors_extra_allow_headers" {
  description = "Additional CORS request headers for this API"
  type        = set(string)
  default     = []

  validation {
    condition     = alltrue([for header in var.cors_extra_allow_headers : can(regex("^[A-Za-z0-9-]+$", header))])
    error_message = "Additional CORS headers must contain only letters, digits and hyphens."
  }
}
variable "api_gateway_name" {
  description = "Nome base do API Gateway"
  type        = string
}

variable "lambda_function_name" {
  description = "Nome da função Lambda"
  type        = string
}

variable "lambda_handler" {
  description = "Assembly/handler .NET da Lambda"
  type        = string
}

variable "lambda_assembly_name" {
  description = "Nome da aplicacao publicada no pacote customizado .NET"
  type        = string
  default     = ""
}

variable "lambda_runtime_mode" {
  description = "Runtime gerenciado atual ou runtime proprio .NET 11 com ICU local"
  type        = string
  default     = "managed-dotnet10"

  validation {
    condition     = contains(["managed-dotnet10", "dotnet11-custom-al2023"], var.lambda_runtime_mode)
    error_message = "lambda_runtime_mode must be managed-dotnet10 or dotnet11-custom-al2023."
  }
}

variable "lambda_live_alias_version" {
  description = "Versao atual do alias live, usada para manter o trafego no release custom candidate"
  type        = string
  default     = ""
}

variable "lambda_package_zip" {
  description = "ZIP local validado do runtime custom; usado apenas quando o pacote cabe no upload direto"
  type        = string
  default     = ""
}

variable "lambda_package_sha256" {
  description = "SHA-256 Base64 do ZIP custom validado"
  type        = string
  default     = ""
}

variable "lambda_artifact_bucket_name" {
  description = "Bucket versionado de artefatos Lambda .NET 11; vazio fora do fluxo custom com pacote grande"
  type        = string
  default     = ""
}

variable "lambda_s3_key" {
  description = "Chave content-addressed do pacote custom publicado no bucket de artefatos"
  type        = string
  default     = ""
}

variable "lambda_s3_object_version" {
  description = "Versao imutavel do objeto S3 usada pela Lambda"
  type        = string
  default     = ""
}

variable "route_base_path" {
  description = "Base path exposta no API Gateway sem barra inicial"
  type        = string

  validation {
    condition     = trimspace(var.route_base_path) != "" && !startswith(var.route_base_path, "/")
    error_message = "route_base_path must be non-empty and must not start with '/'."
  }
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

variable "lambda_memory_mb" {
  description = "Lambda memory in MB"
  type        = number
  default     = 1024
}

variable "lambda_provisioned_concurrency" {
  description = "Provisioned concurrency (0 disables)"
  type        = number
  default     = 0
}

variable "lambda_environment_variables" {
  description = "Variaveis de ambiente aplicadas na Lambda"
  type        = map(string)
  default     = {}
}

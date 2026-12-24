terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  backend "s3" {
    bucket       = "vyracare-terraform-state-510253726006"
    key          = "vyracare-dotnet11-pilot/dev/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region
}

data "aws_caller_identity" "current" {
  count = var.enable_pilot ? 1 : 0
}

locals {
  function_name       = "vyracare-dotnet11-pilot-dev"
  alias_name          = "dotnet11-pilot"
  execution_role_name = "vyracare-dotnet11-pilot-dev-exec"
  deploy_role_name    = "vyracare-dotnet11-pilot-dev-deploy"
  account_id          = var.enable_pilot ? data.aws_caller_identity.current[0].account_id : "000000000000"

  function_arn          = "arn:aws:lambda:${var.region}:${local.account_id}:function:${local.function_name}"
  function_versions_arn = "${local.function_arn}:*"
  alias_arn             = "${local.function_arn}:${local.alias_name}"
  execution_role_arn    = "arn:aws:iam::${local.account_id}:role/${local.execution_role_name}"
  log_group_arn         = "arn:aws:logs:${var.region}:${local.account_id}:log-group:/aws/lambda/${local.function_name}"
  log_stream_arn        = "${local.log_group_arn}:*"

  parameter_arns = [
    var.mongo_parameter_arn,
    var.jwt_parameter_arn,
    var.internal_api_key_parameter_arn,
  ]

  parameter_names = {
    mongo            = trimprefix(var.mongo_parameter_arn, "arn:aws:ssm:${var.region}:${local.account_id}:parameter/")
    jwt              = trimprefix(var.jwt_parameter_arn, "arn:aws:ssm:${var.region}:${local.account_id}:parameter/")
    internal_api_key = trimprefix(var.internal_api_key_parameter_arn, "arn:aws:ssm:${var.region}:${local.account_id}:parameter/")
  }

  github_oidc_subject = "repo:vyracare@232079025/vyracare-api-tenancy@1411848232:environment:dotnet11-dev-pilot"

  artifact_prefix     = "dotnet11/dev/vyracare-dotnet11-pilot-dev"
  artifact_bucket_arn = var.artifact_bucket_name == "" ? "" : "arn:aws:s3:::${var.artifact_bucket_name}"
  artifact_object_arn = var.artifact_bucket_name == "" ? "" : "${local.artifact_bucket_arn}/${local.artifact_prefix}/*"

  state_bucket_name     = "vyracare-terraform-state-510253726006"
  state_bucket_arn      = "arn:aws:s3:::${local.state_bucket_name}"
  state_object_arn      = "${local.state_bucket_arn}/vyracare-dotnet11-pilot/dev/terraform.tfstate"
  state_lock_object_arn = "${local.state_object_arn}.tflock"
}

resource "terraform_data" "required_inputs" {
  count = var.enable_pilot ? 1 : 0

  lifecycle {
    precondition {
      condition     = local.enable_input_checks
      error_message = "Pilot is fail-closed: provide all dedicated OIDC, immutable artifact, parameter ARN, and application env-key inputs before enabling it."
    }
  }
}

resource "aws_iam_role" "pilot_execution" {
  count = var.enable_pilot ? 1 : 0

  name = local.execution_role_name
  assume_role_policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Effect    = "Allow",
      Action    = "sts:AssumeRole",
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy" "pilot_parameters" {
  count = var.enable_pilot ? 1 : 0

  name = "dotnet11-pilot-dedicated-parameters"
  role = aws_iam_role.pilot_execution[0].id
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Effect   = "Allow",
      Action   = ["ssm:GetParameter"],
      Resource = local.parameter_arns
    }]
  })
}


resource "aws_iam_role_policy" "pilot_parameter_kms" {
  count = var.enable_pilot ? 1 : 0

  name = "dotnet11-pilot-parameter-decryption"
  role = aws_iam_role.pilot_execution[0].id
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Effect   = "Allow",
      Action   = ["kms:Decrypt"],
      Resource = var.parameter_kms_key_arns
    }]
  })

  lifecycle {
    precondition {
      condition = alltrue([
        for arn in var.parameter_kms_key_arns : can(regex(
          "^arn:aws:kms:${var.region}:${local.account_id}:key/[A-Fa-f0-9-]+$",
          arn
        ))
      ])
      error_message = "Supply only explicit KMS key ARNs in the pilot account and region."
    }
  }
}
resource "aws_iam_role_policy" "pilot_logs" {
  count = var.enable_pilot ? 1 : 0

  name = "dotnet11-pilot-cloudwatch-logs"
  role = aws_iam_role.pilot_execution[0].id
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Effect   = "Allow",
      Action   = ["logs:CreateLogStream", "logs:PutLogEvents"],
      Resource = [local.log_stream_arn]
    }]
  })
}

resource "aws_iam_role" "pilot_deploy" {
  count = var.enable_pilot ? 1 : 0

  name = local.deploy_role_name
  assume_role_policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Effect    = "Allow",
      Action    = "sts:AssumeRoleWithWebIdentity",
      Principal = { Federated = var.github_oidc_provider_arn },
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com",
          "token.actions.githubusercontent.com:sub" = local.github_oidc_subject
        }
      }
    }]
  })

  lifecycle {
    precondition {
      condition = can(regex(
        "^arn:aws:iam::${local.account_id}:oidc-provider/token\\.actions\\.githubusercontent\\.com$",
        var.github_oidc_provider_arn
      ))
      error_message = "Set the account-local GitHub OIDC provider ARN before enabling the pilot."
    }

    precondition {
      condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
      error_message = "github_repository must be an explicit owner/repository value."
    }

    precondition {
      condition     = trimspace(var.github_oidc_branch) != ""
      error_message = "github_oidc_branch must be a non-empty exact branch name."
    }
  }
}

resource "aws_iam_role_policy" "pilot_deploy" {
  count = var.enable_pilot ? 1 : 0

  name = "dotnet11-pilot-only"
  role = aws_iam_role.pilot_deploy[0].id
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Sid    = "ManageOnlyPilotFunctionAndAlias",
        Effect = "Allow",
        Action = [
          "lambda:CreateFunction", "lambda:DeleteFunction", "lambda:GetFunction",
          "lambda:GetFunctionConfiguration", "lambda:UpdateFunctionCode",
          "lambda:UpdateFunctionConfiguration", "lambda:PublishVersion",
          "lambda:CreateAlias", "lambda:DeleteAlias", "lambda:GetAlias",
          "lambda:ListAliases", "lambda:ListVersionsByFunction", "lambda:UpdateAlias",
          "lambda:InvokeFunction", "lambda:ListTags", "lambda:TagResource", "lambda:UntagResource"
        ],
        Resource = [local.function_arn, local.function_versions_arn]
      },
      {
        Sid    = "ManageOnlyPilotExecutionRole",
        Effect = "Allow",
        Action = [
          "iam:CreateRole", "iam:DeleteRole", "iam:GetRole", "iam:UpdateAssumeRolePolicy",
          "iam:PutRolePolicy", "iam:DeleteRolePolicy", "iam:GetRolePolicy",
          "iam:ListRolePolicies", "iam:TagRole", "iam:UntagRole"
        ],
        Resource = local.execution_role_arn
      },
      {
        Sid      = "PassOnlyPilotExecutionRole",
        Effect   = "Allow",
        Action   = ["iam:PassRole"],
        Resource = local.execution_role_arn,
        Condition = {
          StringEquals = { "iam:PassedToService" = "lambda.amazonaws.com" }
        }
      },
      {
        Sid      = "ReadArtifactBucketLocation",
        Effect   = "Allow",
        Action   = ["s3:GetBucketLocation"],
        Resource = local.artifact_bucket_arn
      },
      {
        Sid      = "ListOnlyPilotArtifactPrefix",
        Effect   = "Allow",
        Action   = ["s3:ListBucket"],
        Resource = local.artifact_bucket_arn,
        Condition = {
          StringLike = { "s3:prefix" = ["${local.artifact_prefix}/*"] }
        }
      },
      {
        Sid      = "ReadAndStageOnlyPilotArtifactPrefix",
        Effect   = "Allow",
        Action   = ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObject"],
        Resource = local.artifact_object_arn
      },
      {
        Sid    = "ManageOnlyPilotLogGroup",
        Effect = "Allow",
        Action = [
          "logs:CreateLogGroup", "logs:DeleteLogGroup", "logs:PutRetentionPolicy",
          "logs:DeleteRetentionPolicy", "logs:TagResource", "logs:UntagResource"
        ],
        Resource = [local.log_group_arn, local.log_stream_arn]
      },
      {
        Sid      = "ReadOnlyPilotAlarms"
        Effect   = "Allow"
        Action   = ["cloudwatch:DescribeAlarms", "cloudwatch:ListTagsForResource"]
        Resource = local.pilot_alarm_arns
      },
      {
        Sid      = "ReadLogGroupInventoryForTerraform",
        Effect   = "Allow",
        Action   = ["logs:DescribeLogGroups"],
        Resource = "*"
      }
    ]
  })
}

resource "aws_iam_role_policy" "pilot_state_backend" {
  count = var.enable_pilot ? 1 : 0

  name = "dotnet11-pilot-state-backend"
  role = aws_iam_role.pilot_deploy[0].id
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Sid      = "ListOnlyPilotStateKey"
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = local.state_bucket_arn
        Condition = {
          StringEquals = { "s3:prefix" = "vyracare-dotnet11-pilot/dev/terraform.tfstate" }
        }
      },
      {
        Sid      = "ReadWriteOnlyPilotState"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = local.state_object_arn
      },
      {
        Sid      = "ManageOnlyPilotStateLock"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = local.state_lock_object_arn
      }
    ]
  })
}

resource "aws_cloudwatch_log_group" "pilot" {
  count = var.enable_pilot ? 1 : 0

  name              = "/aws/lambda/${local.function_name}"
  retention_in_days = 14
}

resource "aws_lambda_function" "pilot" {
  count = var.enable_pilot ? 1 : 0

  function_name     = local.function_name
  role              = aws_iam_role.pilot_execution[0].arn
  runtime           = "provided.al2023"
  handler           = "bootstrap"
  package_type      = "Zip"
  s3_bucket         = var.artifact_bucket_name
  s3_key            = var.artifact_key
  s3_object_version = var.artifact_object_version
  source_code_hash  = var.artifact_sha256_base64
  architectures     = ["x86_64"]
  memory_size       = 1024
  timeout           = local.pilot_timeout_seconds
  publish           = true

  environment {
    variables = {
      (var.parameter_environment_keys.mongo)            = local.parameter_names.mongo
      (var.parameter_environment_keys.jwt)              = local.parameter_names.jwt
      (var.parameter_environment_keys.internal_api_key) = local.parameter_names.internal_api_key
      DOTNET_SYSTEM_GLOBALIZATION_APPLOCALICU           = "67"
    }
  }

  depends_on = [
    aws_iam_role_policy.pilot_parameters,
    aws_iam_role_policy.pilot_parameter_kms,
    aws_iam_role_policy.pilot_logs,
    terraform_data.required_inputs,
    aws_cloudwatch_log_group.pilot
  ]

  lifecycle {
    precondition {
      condition = alltrue([
        for arn in local.parameter_arns : can(regex(
          "^arn:aws:ssm:${var.region}:${local.account_id}:parameter/vyracare/dotnet11-pilot-dev/[A-Za-z0-9_./-]+$",
          arn
        ))
      ])
      error_message = "All three explicit SSM ARNs must be in this account and under /vyracare/dotnet11-pilot-dev/."
    }

    precondition {
      condition     = var.artifact_bucket_region == var.region
      error_message = "The artifact bucket and pilot Lambda must use the same region."
    }

    precondition {
      condition = (
        can(regex("^[a-f0-9]{64}$", var.artifact_sha256_hex)) &&
        var.artifact_key == "${local.artifact_prefix}/${var.artifact_sha256_hex}.zip" &&
        can(regex("^[A-Za-z0-9+/]{43}=$", var.artifact_sha256_base64))
      )
      error_message = "The artifact key must be the content-addressed ZIP for the exact 64-character SHA-256 digest."
    }
  }
}

resource "aws_lambda_alias" "pilot" {
  count = var.enable_pilot ? 1 : 0

  name             = local.alias_name
  description      = "Isolated .NET 11 Dev pilot; never attached to an existing API Gateway or live alias."
  function_name    = aws_lambda_function.pilot[0].function_name
  function_version = var.pilot_alias_function_version != "" ? var.pilot_alias_function_version : aws_lambda_function.pilot[0].version
}
resource "aws_iam_role" "pilot_preflight" {
  count = var.enable_pilot ? 1 : 0

  name = "vyracare-dotnet11-pilot-dev-preflight"
  assume_role_policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Effect    = "Allow",
      Action    = "sts:AssumeRoleWithWebIdentity",
      Principal = { Federated = var.github_oidc_provider_arn },
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com",
          "token.actions.githubusercontent.com:sub" = local.github_oidc_subject
        }
      }
    }]
  })

  lifecycle {
    precondition {
      condition = can(regex(
        "^arn:aws:iam::${local.account_id}:oidc-provider/token\\.actions\\.githubusercontent\\.com$",
        var.github_oidc_provider_arn
      ))
      error_message = "Set the account-local GitHub OIDC provider ARN before enabling the pilot preflight."
    }
  }
}

resource "aws_iam_role_policy" "pilot_preflight" {
  count = var.enable_pilot ? 1 : 0

  name = "dotnet11-pilot-readonly-preflight"
  role = aws_iam_role.pilot_preflight[0].id
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Sid      = "ReadOnlyPilotFunctionConfiguration",
        Effect   = "Allow",
        Action   = ["lambda:GetFunctionConfiguration"],
        Resource = local.function_arn
      },
      {
        Sid      = "ReadOnlyPilotCandidateAlias",
        Effect   = "Allow",
        Action   = ["lambda:GetAlias"],
        Resource = local.function_arn
      }
    ]
  })
}
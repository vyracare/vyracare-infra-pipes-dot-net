output "pilot_function_name" {
  value       = var.enable_pilot ? aws_lambda_function.pilot[0].function_name : null
  description = "The isolated pilot Lambda name, or null while disabled."
}

output "pilot_alias_arn" {
  value       = var.enable_pilot ? aws_lambda_alias.pilot[0].arn : null
  description = "The isolated candidate alias ARN, or null while disabled."
}

output "pilot_deploy_role_arn" {
  value       = var.enable_pilot ? aws_iam_role.pilot_deploy[0].arn : null
  description = "The OIDC deployment role scoped to the isolated pilot, or null while disabled."
}
output "pilot_preflight_role_arn" {
  value       = var.enable_pilot ? aws_iam_role.pilot_preflight[0].arn : null
  description = "A read-only OIDC role for the isolated pilot preflight, or null while disabled."
}
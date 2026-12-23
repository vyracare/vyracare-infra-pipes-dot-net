import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).parent
MAIN = (ROOT / "main.tf").read_text(encoding="utf-8")
VARIABLES = (ROOT / "variables.tf").read_text(encoding="utf-8")
ROLLBACK = (ROOT / "rollback-alias.sh").read_text(encoding="utf-8")
WORKFLOW = (ROOT.parent / ".github" / "workflows" / "dotnet11-release-path.yml").read_text(encoding="utf-8")


class IsolatedDotnet11PilotTests(unittest.TestCase):
    def test_fixed_function_and_alias_are_separate_from_existing_apis(self):
        self.assertRegex(MAIN, r'function_name\s*=\s*"vyracare-dotnet11-pilot-dev"')
        self.assertRegex(MAIN, r'alias_name\s*=\s*"dotnet11-pilot"')
        self.assertRegex(MAIN, r'runtime\s*=\s*"provided\.al2023"')
        self.assertRegex(MAIN, r'function_name\s*=\s*aws_lambda_function\.pilot\[0\]\.function_name')
        self.assertNotIn("backend_api", MAIN)
        self.assertNotIn('name = "live"', MAIN)
        self.assertNotIn("aws_apigateway", MAIN)

    def test_pilot_is_opt_in_and_fail_closed(self):
        self.assertRegex(VARIABLES, r'variable "enable_pilot"[\s\S]*?default\s*=\s*false')
        for required_input in (
            "github_oidc_provider_arn",
            "github_repository",
            "github_oidc_branch",
            "artifact_bucket_name",
            "artifact_object_version",
            "artifact_sha256_hex",
            "artifact_sha256_base64",
            "mongo_parameter_arn",
            "jwt_parameter_arn",
            "internal_api_key_parameter_arn",
            "parameter_kms_key_arns",
            "parameter_environment_keys",
        ):
            self.assertIn(required_input, VARIABLES)
        self.assertIn("Pilot is fail-closed", MAIN)
        self.assertIn('MONGO_PARAMETER_NAME', VARIABLES)
        self.assertIn('JWT_PARAMETER_NAME', VARIABLES)
        self.assertIn('TENANCY_INTERNAL_API_KEY_PARAMETER_NAME', VARIABLES)

    def test_execution_policy_is_explicitly_ssm_and_kms_scoped(self):
        parameter_policy = re.search(r'resource "aws_iam_role_policy" "pilot_parameters" \{([\s\S]*?)\n\}', MAIN)
        kms_policy = re.search(r'resource "aws_iam_role_policy" "pilot_parameter_kms" \{([\s\S]*?)\n\}', MAIN)
        self.assertIsNotNone(parameter_policy)
        self.assertIsNotNone(kms_policy)
        self.assertIn('Action   = ["ssm:GetParameter"]', parameter_policy.group(1))
        self.assertIn("Resource = local.parameter_arns", parameter_policy.group(1))
        self.assertIn('Action   = ["kms:Decrypt"]', kms_policy.group(1))
        self.assertIn("Resource = var.parameter_kms_key_arns", kms_policy.group(1))
        self.assertIn("/vyracare/dotnet11-pilot-dev/", MAIN)

    def test_oidc_trust_uses_the_immutable_environment_subject(self):
        self.assertIn('"repo:vyracare@232079025/vyracare-api-tenancy@1411848232:environment:dotnet11-dev-pilot"', MAIN)
        self.assertEqual(MAIN.count('= local.github_oidc_subject'), 2)
        self.assertNotIn("token.actions.githubusercontent.com:ref", MAIN)
        self.assertIn("AssumeRoleWithWebIdentity", MAIN)

    def test_preflight_role_is_read_only_and_scoped_to_pilot(self):
        self.assertIn('resource "aws_iam_role" "pilot_preflight"', MAIN)
        self.assertIn('resource "aws_iam_role_policy" "pilot_preflight"', MAIN)
        policy = re.search(r'resource "aws_iam_role_policy" "pilot_preflight" \{([\s\S]*?)\n\}', MAIN)
        self.assertIsNotNone(policy)
        self.assertIn('"lambda:GetFunctionConfiguration"', policy.group(1))
        self.assertIn('"lambda:GetAlias"', policy.group(1))
        self.assertIn('Resource = local.function_arn', policy.group(1))
        self.assertEqual(policy.group(1).count('Resource = local.function_arn'), 2)
        for forbidden in ("lambda:UpdateFunctionCode", "lambda:UpdateAlias", "lambda:DeleteFunction", "iam:PutRolePolicy", "iam:PassRole"):
            self.assertNotIn(forbidden, policy.group(1))
    def test_backend_is_fixed_to_remote_pilot_state_with_native_lock(self):
        backend = re.search(r'backend "s3" \{([\s\S]*?)\n  \}', MAIN)
        self.assertIsNotNone(backend)
        for setting in (
            'bucket       = "vyracare-terraform-state-510253726006"',
            'key          = "vyracare-dotnet11-pilot/dev/terraform.tfstate"',
            'region       = "us-east-1"',
            "use_lockfile = true",
        ):
            self.assertIn(setting, backend.group(1))

    def test_state_policy_has_no_wildcards_and_ci_pins_native_lock_terraform(self):
        policy = re.search(r'resource "aws_iam_role_policy" "pilot_state_backend" \{([\s\S]*?)\n\}', MAIN)
        self.assertIsNotNone(policy)
        self.assertIn("local.state_bucket_arn", policy.group(1))
        self.assertIn("local.state_object_arn", policy.group(1))
        self.assertIn("local.state_lock_object_arn", policy.group(1))
        self.assertNotIn('"Resource" = "*"', policy.group(1))
        self.assertNotIn('"s3:*"', policy.group(1))
        self.assertIn("terraform_version: 1.17.3", WORKFLOW)


    def test_alias_version_can_be_pinned_for_rollback(self):
        self.assertIn('variable "pilot_alias_function_version"', VARIABLES)
        self.assertIn(
            'function_version = var.pilot_alias_function_version != "" ? var.pilot_alias_function_version : aws_lambda_function.pilot[0].version',
            MAIN,
        )

    def test_rollback_can_only_move_or_remove_candidate_alias(self):
        self.assertIn('readonly FUNCTION_NAME="vyracare-dotnet11-pilot-dev"', ROLLBACK)
        self.assertIn('readonly ALIAS_NAME="dotnet11-pilot"', ROLLBACK)
        self.assertIn("update-alias", ROLLBACK)
        self.assertIn("delete-alias", ROLLBACK)
        self.assertNotIn("update-function-code", ROLLBACK)
        self.assertNotIn('"live"', ROLLBACK)


if __name__ == "__main__":
    unittest.main()

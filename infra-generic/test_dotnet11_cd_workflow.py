import unittest
from pathlib import Path


WORKFLOW = Path(__file__).resolve().parents[1] / ".github" / "workflows" / "cd-generic-dot-net.yml"


class CustomRuntimeWorkflowTemplateTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.workflow = WORKFLOW.read_text(encoding="utf-8")

    def test_unisolated_custom_runtime_is_blocked_before_checkout_or_aws_credentials(self):
        blocker = self.workflow.index("Block unisolated .NET 11 runtime in generic CD")
        checkout = self.workflow.index("Resolve checkout ref")
        assume_role = self.workflow.index("Configure Dev AWS credentials through OIDC")
        self.assertLess(blocker, checkout)
        self.assertLess(blocker, assume_role)
        self.assertIn("does not use the isolated infra-dotnet11-pilot root", self.workflow)

    def test_custom_runtime_is_development_only_and_managed_default_remains(self):
        self.assertIn("default: managed-dotnet10", self.workflow)
        self.assertIn("The .NET 11 custom runtime can only run from develop.", self.workflow)
        self.assertIn("role-to-assume: ${{ secrets.AWS_DEPLOY_ROLE_ARN }}", self.workflow)

    def test_only_opt_in_callers_must_grant_oidc_permission(self):
        self.assertNotIn("permissions:\n  contents: read\n  id-token: write", self.workflow)
        self.assertIn("role-to-assume: ${{ secrets.AWS_DEPLOY_ROLE_ARN }}", self.workflow)

    def test_dev_target_preflight_runs_before_oidc_assume_role(self):
        preflight = self.workflow.index("dotnet11_release_gate.py resolve")
        assume_role = self.workflow.index("Configure Dev AWS credentials through OIDC")
        self.assertLess(preflight, assume_role)
        self.assertIn("LAMBDA_FUNCTION_BASE: ${{ inputs['lambda-function-name'] }}", self.workflow)

    def test_large_package_is_versioned_and_checksum_checked_in_s3(self):
        self.assertIn('--workspace "$GITHUB_WORKSPACE"', self.workflow)
        self.assertIn("Stage versioned S3 artifact", self.workflow)
        self.assertIn("--checksum-algorithm SHA256", self.workflow)
        self.assertIn("--checksum-sha256", self.workflow)
        self.assertIn("--version-id \"$version_id\"", self.workflow)
        self.assertIn('TF_VAR_lambda_s3_object_version=$version_id', self.workflow)

    def test_candidate_smoke_does_not_move_live_alias_and_restores_candidate(self):
        self.assertIn("Smoke .NET 11 candidate and restore isolated alias on failure", self.workflow)
        self.assertIn("--qualifier dotnet11-pilot", self.workflow)
        self.assertIn("aws lambda update-alias", self.workflow)
        self.assertIn("aws lambda delete-alias", self.workflow)
        self.assertIn("inputs['lambda-runtime-mode'] != 'dotnet11-custom-al2023'", self.workflow)

    def test_finance_entry_pilot_inputs_are_environment_and_target_scoped(self):
        for input_name in (
            "finance-entry-v2-dev-tenant",
            "finance-entry-pause-dev-tenant",
            "finance-entry-v2-hml-tenant",
            "finance-entry-pause-hml-tenant",
            "finance-entry-v2-prod-tenant",
            "finance-entry-pause-prod-tenant",
        ):
            with self.subTest(input_name=input_name):
                self.assertIn(f"      {input_name}:", self.workflow)
                self.assertIn("${{ inputs['" + input_name + "'] }}", self.workflow)

        expected_targets = {
            "dev": '"dev": "vyracare-api-finance-dev"',
            "hml": '"hml": "vyracare-api-finance-hml"',
            "prod": '"prod": "vyracare-api-finance"',
        }
        for environment, target in expected_targets.items():
            with self.subTest(environment=environment):
                self.assertIn(target, self.workflow)

        self.assertIn('"dev": ref == "refs/heads/develop"', self.workflow)
        self.assertIn('"hml": ref == "refs/heads/release"', self.workflow)
        self.assertIn('"prod": ref == "refs/heads/main"', self.workflow)
        self.assertIn("Finance__RequireEntryClientV2ForTenants__0", self.workflow)
        self.assertIn("Finance__PauseEntryCreationForTenants__0", self.workflow)
        self.assertIn("Entry pilot settings are restricted to Finance {environment}.", self.workflow)


if __name__ == "__main__":
    unittest.main()

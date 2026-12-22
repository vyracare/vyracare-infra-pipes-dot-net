from pathlib import Path
import unittest


REPO_ROOT = Path(__file__).resolve().parents[1]
FINANCE_HEADERS = '["idempotency-key","x-invoice-client-version","x-finance-entry-client-version"]'
WORKFLOWS = (
    ".github/workflows/deploy-api-dev-hml-fresh.yml",
    ".github/workflows/deploy-managed-api-production.yml",
)


class FinanceEntryCorsCallerTests(unittest.TestCase):
    def test_manual_deploy_callers_allow_finance_entry_v2_header(self):
        for workflow_path in WORKFLOWS:
            with self.subTest(workflow=workflow_path):
                content = (REPO_ROOT / workflow_path).read_text(encoding="utf-8")
                self.assertIn(FINANCE_HEADERS, content)


if __name__ == "__main__":
    unittest.main()

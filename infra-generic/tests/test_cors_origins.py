import unittest

from resolve_cors_origins import resolve_origins


class ResolveCorsOriginsTests(unittest.TestCase):
    def test_dev_has_dev_web_local_web_and_both_mobile_origins(self):
        self.assertEqual(
            resolve_origins("dev"),
            [
                "https://dnhcnj7sdnfel.cloudfront.net",
                "https://localhost",
                "capacitor://localhost",
                "http://localhost:4200",
            ],
        )

    def test_hml_has_only_hml_web_and_native_origins(self):
        self.assertEqual(
            resolve_origins("hml"),
            [
                "https://d2ukbrzje889m2.cloudfront.net",
                "https://localhost",
                "capacitor://localhost",
            ],
        )

    def test_prod_has_only_production_web_and_native_origins(self):
        self.assertEqual(
            resolve_origins("prod"),
            [
                "https://d13ugmrrfi5a31.cloudfront.net",
                "https://localhost",
                "capacitor://localhost",
            ],
        )

    def test_unknown_environment_is_rejected(self):
        with self.assertRaises(ValueError):
            resolve_origins("qa")


if __name__ == "__main__":
    unittest.main()

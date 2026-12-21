"""Exercise the rollback helper against a local AWS CLI stub, never AWS."""
import os
import pathlib
import subprocess
import tempfile
import unittest


@unittest.skipIf(os.name == 'nt', 'Requires a Unix shell and executable stub')
class RollbackAliasBehaviorTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        root = pathlib.Path(self.temp.name)
        stub = root / 'aws'
        stub.write_text('#!/bin/sh\nprintf "%s\\n" "$@" > "$AWS_TEST_CAPTURE"\nexit "${AWS_TEST_EXIT:-0}"\n', encoding='utf-8')
        stub.chmod(0o755)
        self.capture = root / 'arguments'
        self.env = dict(os.environ, PATH=f'{root}{os.pathsep}{os.environ["PATH"]}',
                        AWS_TEST_CAPTURE=str(self.capture))
        self.script = pathlib.Path(__file__).with_name('rollback-alias.sh')

    def run_script(self, *args):
        return subprocess.run(['bash', str(self.script), *args], env=self.env,
                              capture_output=True, text=True, check=False)

    def test_numeric_version_repoints_only_the_fixed_pilot_alias(self):
        result = self.run_script('42')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.capture.read_text().splitlines(), [
            'lambda', 'update-alias', '--function-name', 'vyracare-dotnet11-pilot-dev',
            '--name', 'dotnet11-pilot', '--function-version', '42'])

    def test_no_version_deletes_only_the_fixed_pilot_alias(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.capture.read_text().splitlines(), [
            'lambda', 'delete-alias', '--function-name', 'vyracare-dotnet11-pilot-dev',
            '--name', 'dotnet11-pilot'])

    def test_invalid_input_never_calls_aws(self):
        for args in (('live',), ('$LATEST',), ('42;touch marker',), ('1', '2')):
            with self.subTest(args=args):
                result = self.run_script(*args)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(self.capture.exists())

    def test_aws_failure_is_propagated_for_update_and_delete(self):
        self.env['AWS_TEST_EXIT'] = '17'
        for args in (('42',), ()):
            with self.subTest(args=args):
                result = self.run_script(*args)
                self.assertEqual(result.returncode, 17)
                self.assertTrue(self.capture.exists())


if __name__ == '__main__':
    unittest.main()

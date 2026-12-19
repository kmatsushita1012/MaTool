import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from scripts.repo_policy_lint import collect_diagnostics


class RepositoryPolicyLintTests(unittest.TestCase):
    def setUp(self):
        environment = {
            key: value
            for key, value in os.environ.items()
            if not key.startswith("GIT_")
        }
        self.git_environment = patch.dict(
            os.environ, environment, clear=True
        )
        self.git_environment.start()
        self.addCleanup(self.git_environment.stop)
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.git("init", "-q")
        self.git("config", "user.name", "Lint Test")
        self.git("config", "user.email", "lint@example.invalid")
        self.write("README.md", "base\n")
        self.git("add", "README.md")
        self.git("commit", "-qm", "base")

    def git(self, *args):
        environment = {key: value for key, value in os.environ.items() if not key.startswith("GIT_")}
        subprocess.run(
            ["git", *args],
            cwd=self.root,
            env=environment,
            check=True,
            capture_output=True,
        )

    def write(self, path, content):
        file_path = self.root / path
        file_path.parent.mkdir(parents=True, exist_ok=True)
        file_path.write_text(content, encoding="utf-8")

    def staged_rules(self):
        return {
            diagnostic.rule
            for diagnostic in collect_diagnostics(self.root, "staged")
        }

    def test_staged_env_files_are_rejected_without_reading_contents(self):
        self.write(".env", "API_PASSWORD=do-not-print\n")
        self.write(".env.example", "API_PASSWORD=\n")
        self.git("add", ".env", ".env.example")

        diagnostics = collect_diagnostics(self.root, "staged")
        self.assertEqual({item.rule for item in diagnostics}, {"secret-env-file"})
        self.assertNotIn("do-not-print", "\n".join(map(str, diagnostics)))

    def test_package_resolved_requires_a_new_dependency_in_the_same_package(self):
        self.write("Backend/Package.resolved", "{}\n")
        self.git("add", "Backend/Package.resolved")
        self.assertIn("package-resolved-change", self.staged_rules())

        self.write(
            "Backend/Package.swift",
            'let dependencies = [.package(url: "https://example.invalid/pkg", from: "1.0.0")]\n',
        )
        self.git("add", "Backend/Package.swift")
        self.assertNotIn("package-resolved-change", self.staged_rules())

    def test_temporary_api_urls_are_rejected_in_product_sources_but_allowed_in_tests(self):
        self.write(
            "iOSApp/Sources/Configuration.swift",
            'let apiBaseURL = "https://dev-feature.execute-api.invalid"\n',
        )
        self.write(
            "iOSApp/Tests/ConfigurationTests.swift",
            'let testURL = "https://dev-test.execute-api.invalid"\n',
        )
        self.git("add", "iOSApp")

        diagnostics = collect_diagnostics(self.root, "staged")
        self.assertEqual([item.rule for item in diagnostics], ["temporary-dev-api-url"])
        self.assertEqual(diagnostics[0].path, "iOSApp/Sources/Configuration.swift")

    def test_working_tree_checks_untracked_source_files(self):
        self.write(
            "Backend/Sources/Configuration.swift",
            'let apiBaseURL = "https://dev-local.execute-api.invalid"\n',
        )

        diagnostics = collect_diagnostics(self.root, "working-tree")
        self.assertEqual([item.rule for item in diagnostics], ["temporary-dev-api-url"])


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Negative fixtures for the package CI gate; never alter the real package."""

import tempfile
import unittest
from pathlib import Path

from check_package import check


class PackageChecks(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        for name, text in {
            "pubspec.yaml": "version: 1.0.0\n",
            "example/pubspec.yaml": "version: 1.0.0\n",
            "android/build.gradle.kts": 'version = "1.0.0"\n',
            "ios/flutter_cyanbridge.podspec": "  s.version = '1.0.0'\n",
            "README.md": "# Package\n[Guide](doc/guide.md#usage)\n",
            "example/README.md": "[Package](../README.md)\n",
            "doc/guide.md": "# Usage\n",
        }.items():
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)

    def write(self, name, content):
        (self.root / name).write_text(content)

    def test_valid_package(self):
        errors, version, links = check(self.root)
        self.assertEqual(errors, [])
        self.assertEqual(version, "1.0.0")
        self.assertEqual(links, 2)

    def test_each_consumer_version_must_match(self):
        for name in [
            "example/pubspec.yaml",
            "android/build.gradle.kts",
            "ios/flutter_cyanbridge.podspec",
        ]:
            with self.subTest(name=name):
                path = self.root / name
                original = path.read_text()
                path.write_text(original.replace("1.0.0", "1.0.1"))
                self.assertIn(name + ": version 1.0.1", check(self.root)[0][0])
                path.write_text(original)

    def test_missing_and_duplicate_version_fail(self):
        for content in ["name: package\n", "version: 1.0.0\nversion: 1.0.1\n"]:
            self.write("pubspec.yaml", content)
            self.assertIn("expected exactly one version", check(self.root)[0][0])

    def test_deleted_document_fails(self):
        (self.root / "doc/guide.md").unlink()
        self.assertIn("README.md:2: missing", check(self.root)[0][0])

    def test_missing_metadata_and_example_readme_fail(self):
        for name in ["ios/flutter_cyanbridge.podspec", "example/README.md"]:
            (self.root / name).unlink()
        errors = check(self.root)[0]
        self.assertEqual(len(errors), 2)

    def test_remote_and_anchor_links_and_fenced_samples_are_ignored(self):
        self.write(
            "README.md",
            "[Web](https://example.test/no-file) [Heading](#usage)\n"
            "```md\n[Sample](absent.md)\n~~~\n[Still sample](absent.md)\n```\n",
        )
        self.assertEqual(check(self.root)[0], [])

    def test_encoded_paths_and_optional_titles(self):
        self.write("doc/guide file.md", "# Guide\n")
        self.write(
            "README.md",
            '[Guide](doc/guide%20file.md "Guide") [Guide](<doc/guide file.md>)\n',
        )
        self.assertEqual(check(self.root)[0], [])
        self.assertEqual(check(self.root)[2], 3)

    def test_links_cannot_escape_package(self):
        self.write("README.md", "[Outside](../)\n")
        self.assertIn("external local target", check(self.root)[0][0])


if __name__ == "__main__":
    unittest.main()

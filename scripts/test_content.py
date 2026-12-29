import runpy
import unittest
from pathlib import Path

content_only = runpy.run_path(str(Path(__file__).with_name("check-content.py")))["content_only"]


class ScopeTests(unittest.TestCase):
    def test_docs_and_public_assets(self):
        self.assertTrue(content_only(b"README.md\0docs/AGENTS.md\0site/index.html\0site/app.js\0"))
        self.assertTrue(content_only(b"docs/pictures/agents-overview.png\0site/style.css\0"))

    def test_uncertain_or_mixed_changes_need_the_full_suite(self):
        for diff in [b"", b"README.md", b"docs/guide.md\0\0", b"site/app.js\0Sources/a.swift\0",
                     b"portable/Cargo.lock\0", b"scripts/build-site.py\0", b"site/unknown.js\0",
                     b".github/workflows/ci.yml\0", b"docs/a\nb.md\0", b"docs/../Package.swift\0",
                     b"docs/README.md\0" * 400 + b"Tests/a.swift\0"]:
            with self.subTest(diff=diff):
                self.assertFalse(content_only(diff))


if __name__ == "__main__":
    unittest.main()

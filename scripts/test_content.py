import runpy
import unittest
from pathlib import Path

module = runpy.run_path(str(Path(__file__).with_name("check-content.py")))
content_only, check_promises = module["content_only"], module["check_promises"]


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


class PromiseTests(unittest.TestCase):
    """A release note without a test behind it stops the build."""
    CHANGES = "# Changes\n\n## 9.0, today\n\n- It flies.\n- It lands\n\n## 8.0\n\n- Old and untested.\n"
    REAL = "scripts/check-clients.py: nobody is called connected before it was"

    def kept(self, *tests, more=()):
        return {"9.0": [{"note": "It flies", "tests": list(tests)}, {"note": "It lands", "tests": [self.REAL]}, *more]}

    def test_only_a_note_with_a_real_test_passes(self):
        check_promises(self.CHANGES, self.kept(self.REAL))
        check_promises(self.CHANGES, self.kept("integrations/test_registration.py: test_every_state_at_once"))
        for wrong in ({}, self.kept(), self.kept("integrations/test_registration.py: test_that_is_gone"), self.kept("docs/AGENTS.md: works"), self.kept("scripts/check-clients.py: it flies"),
                      self.kept("Tests/Gone.swift: testIt"), self.kept(self.REAL, more=[{"note": "It swims", "tests": [self.REAL]}]), {"9.0": self.kept(self.REAL)["9.0"][:1]}):
            with self.subTest(wrong=wrong), self.assertRaises(ValueError):
                check_promises(self.CHANGES, wrong)


if __name__ == "__main__":
    unittest.main()

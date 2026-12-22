import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from release_notes import build_notes

FOOTER_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "RELEASE_NOTES.md")


class ReleaseNotesTest(unittest.TestCase):
    def test_notes_are_short_and_plain(self):
        notes = build_notes(
            [
                "Fix Windows small window after a reload; keep layout",
                "Fix iOS update banner coming back after Later",
                "Fix macOS stall recovery",
                "Fix Fire TV Escape firing twice",
                "Add plain release notes",
            ],
            "Support is on the [Website](https://beta.jewguard.dev/tickets), not in chat.\n",
        )
        self.assertNotIn(";", notes)
        self.assertIn("### Fixed\n- Windows small window after a reload, keep layout\n", notes)
        self.assertIn("### Added\n- Plain release notes\n", notes)
        fixed_items = notes.split("### Fixed\n")[1].split("\n\n")[0].splitlines()
        self.assertEqual(len(fixed_items), 3)
        self.assertTrue(notes.endswith("Support is on the [Website](https://beta.jewguard.dev/tickets), not in chat\n"))

    def test_long_subject_is_cut_at_a_word(self):
        notes = build_notes(["Fix " + "very long words here " * 10])
        item = notes.splitlines()[1]
        self.assertLessEqual(len(item), 2 + 60 + 3)
        self.assertTrue(item.endswith("..."))

    def test_nothing_to_list_uses_a_plain_line(self):
        self.assertEqual(build_notes([]), "### Fixed\n- Stability and playback improvements\n")

    def test_bare_fixed_bugs_subject_uses_the_plain_line(self):
        self.assertEqual(build_notes(["Fixed bugs"]), "### Fixed\n- Stability and playback improvements\n")

    def test_repo_footer_is_short_with_no_semicolons(self):
        with open(FOOTER_PATH, encoding="utf-8") as fh:
            footer = fh.read()
        self.assertNotIn(";", footer)
        self.assertNotIn("discord", footer.lower())
        self.assertIn("[Website](https://beta.jewguard.dev/tickets)", footer)
        self.assertLessEqual(len([line for line in footer.splitlines() if line.strip()]), 2)


if __name__ == "__main__":
    unittest.main()

import os
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from release_notes import MAX_ITEM_LEN, MAX_ITEMS, build_notes, main, plain, short_item, written_sections

NEXT_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "NEXT_RELEASE.md")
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

    def test_names_keep_their_own_capitals(self):
        self.assertEqual(short_item("iPhone videos stay paused"), "iPhone videos stay paused")
        self.assertEqual(short_item("Fix macOS window title"), "macOS window title")
        self.assertEqual(short_item("fix the splash"), "The splash")
        written = written_sections("### Fixed\n- iPhone videos stay paused\n")
        self.assertEqual(written["Fixed"], ["iPhone videos stay paused"])

    def test_nothing_to_list_uses_a_plain_line(self):
        self.assertEqual(build_notes([]), "### Fixed\n- Stability and playback improvements\n")

    def test_bare_fixed_bugs_subject_uses_the_plain_line(self):
        self.assertEqual(build_notes(["Fixed bugs"]), "### Fixed\n- Stability and playback improvements\n")

    def test_a_drop_in_the_middle_is_not_something_removed(self):
        notes = build_notes(["Keep the player alive through network drops", "Removed the old button"])
        self.assertIn("### Fixed\n- Keep the player alive through network drops\n", notes)
        self.assertIn("### Removed\n- The old button\n", notes)

    def test_written_notes_are_used_once_for_the_next_release(self):
        with tempfile.TemporaryDirectory() as tmp:
            here = os.getcwd()
            os.chdir(tmp)
            try:
                def git(*args):
                    subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.test", *args], check=True, capture_output=True)

                def notes():
                    main(["", "missing.md", "out.md"])
                    with open("out.md", encoding="utf-8") as fh:
                        return fh.read()

                def commit(subject):
                    git("add", "-A")
                    git("commit", "-q", "--allow-empty", "-m", subject)

                git("init", "-q")
                os.mkdir(".github")
                commit("First")
                git("tag", "v1.0.1")
                with open(".github/NEXT_RELEASE.md", "w", encoding="utf-8") as fh:
                    fh.write("### Fixed\n- Faster remote\n")
                commit("Fix something hard to read")
                self.assertEqual(notes(), "### Fixed\n- Faster remote\n")
                git("tag", "v1.0.2")
                commit("Fix the next thing")
                self.assertEqual(notes(), "### Fixed\n- The next thing\n")
            finally:
                os.chdir(here)

    def test_written_notes_fit_in_the_apps(self):
        with open(NEXT_PATH, encoding="utf-8") as fh:
            text = fh.read()
        sections = written_sections(text)
        items = [line[2:] for line in text.splitlines() if line.startswith("- ")]
        self.assertEqual(sum(len(found) for found in sections.values()), len(items))
        for item in items:
            self.assertLessEqual(len(plain(item)), MAX_ITEM_LEN, item)
            self.assertNotIn(";", item)
        for found in sections.values():
            self.assertLessEqual(len(found), MAX_ITEMS)

    def test_repo_footer_is_short_with_no_semicolons(self):
        with open(FOOTER_PATH, encoding="utf-8") as fh:
            footer = fh.read()
        self.assertNotIn(";", footer)
        self.assertNotIn("discord", footer.lower())
        self.assertIn("[Website](https://beta.jewguard.dev/tickets)", footer)
        self.assertLessEqual(len([line for line in footer.splitlines() if line.strip()]), 2)


if __name__ == "__main__":
    unittest.main()

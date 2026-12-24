
import os
import re
import subprocess
import sys

MAX_ITEMS = 3
MAX_ITEM_LEN = 60
FALLBACK = "Stability and playback improvements"

FIX_RE = re.compile(r"\b(fix(?:ed|es|ing)?|bug|patch|resolve[ds]?|correct(?:s|ed)?|prevent(?:s|ed)?|harden(?:s|ed)?)\b")
REMOVE_RE = re.compile(r"^(remove[ds]?|removing|drop(?:s|ped)?|strip(?:s|ped)?|deprecate[ds]?)\b")
HEADING_RE = re.compile(r"^#{2,3}\s+(Added|Fixed|Removed)\s*$")
WRITTEN = ".github/NEXT_RELEASE.md"
ADD_RE = re.compile(r"\b(add(?:s|ed|ing)?|introduce[ds]?|support(?:s|ed|ing)?|enable[ds]?|new)\b")
GENERIC_RE = re.compile(r"^(fix(?:ed|es)?\s+bugs?|bug\s*fix(?:es)?)$", re.IGNORECASE)
LEAD_WORD_RE = re.compile(r"^(fix(?:ed|es)?|add(?:s|ed)?|remove[ds]?)\s+", re.IGNORECASE)


def plain(text):
    clean = text.replace(";", ",")
    clean = re.sub(r"\s+", " ", clean).strip(" .,-")
    return clean


def short_item(text):
    clean = plain(text)
    clean = LEAD_WORD_RE.sub("", clean)
    if not clean:
        return ""
    if clean.split(" ", 1)[0].islower():
        clean = clean[0].upper() + clean[1:]
    if len(clean) > MAX_ITEM_LEN:
        cut = clean[:MAX_ITEM_LEN].rsplit(" ", 1)[0]
        clean = cut.rstrip(" ,-") + "..."
    return clean


def written_sections(text):
    sections = {"Added": [], "Fixed": [], "Removed": []}
    name = ""
    for line in text.splitlines():
        found = HEADING_RE.match(line.strip())
        if found:
            name = found.group(1)
        elif name and line.startswith("- ") and plain(line[2:]):
            sections[name].append(short_item(line[2:]))
    return {name: items[:MAX_ITEMS] for name, items in sections.items()} if any(sections.values()) else None


def build_notes(subjects, footer="", written=None):
    sections = written or {"Added": [], "Fixed": [], "Removed": []}
    if written:
        subjects = []

    def push(name, part):
        item = short_item(part)
        target = sections[name]
        if item and item not in target and len(target) < MAX_ITEMS:
            target.append(item)

    for subj in subjects:
        subj = subj.strip()
        if not subj or "[skip ci]" in subj.lower() or GENERIC_RE.match(plain(subj)):
            continue
        m = re.match(r"^Fixed bugs\s*\((.+)\)$", subj, re.IGNORECASE)
        parts = [p.strip() for p in m.group(1).split(",")] if m else [subj]
        for part in parts:
            low = part.lower()
            if FIX_RE.search(low):
                push("Fixed", part)
            elif REMOVE_RE.search(low):
                push("Removed", part)
            elif ADD_RE.search(low):
                push("Added", part)
            else:
                push("Fixed", part)

    if not any(sections.values()):
        sections["Fixed"].append(FALLBACK)

    lines = []
    for name in ("Added", "Fixed", "Removed"):
        if sections[name]:
            lines.append("### " + name)
            lines.extend("- " + item for item in sections[name])
            lines.append("")

    footer_lines = [plain(line) for line in footer.splitlines() if plain(line) and plain(line) != "---"]
    if footer_lines:
        lines.extend(footer_lines)

    return "\n".join(lines).strip() + "\n"


def previous_tag():
    try:
        return subprocess.check_output(
            ["git", "describe", "--tags", "--match", "v[0-9]*", "--abbrev=0", "HEAD~1"],
            stderr=subprocess.DEVNULL,
            text=True,
        ).strip()
    except Exception:
        return ""


def written_notes(prev_tag):
    if not prev_tag or not os.path.isfile(WRITTEN):
        return None
    same = subprocess.run(["git", "diff", "--quiet", prev_tag, "HEAD", "--", WRITTEN], stderr=subprocess.DEVNULL).returncode
    if same != 1:
        return None
    with open(WRITTEN, "r", encoding="utf-8") as fh:
        return written_sections(fh.read())


def commit_subjects(prev_tag):
    cmd = ["git", "log", "--no-merges", "--pretty=format:%s"]
    if prev_tag:
        cmd.append(f"{prev_tag}..HEAD")
    else:
        cmd.extend(["-n", "10"])
    return subprocess.check_output(cmd, text=True).splitlines()


def main(argv):
    footer_path = argv[1] if len(argv) > 1 else ".github/RELEASE_NOTES.md"
    out_path = argv[2] if len(argv) > 2 else "release-notes.md"
    try:
        with open(footer_path, "r", encoding="utf-8") as fh:
            footer = fh.read()
    except FileNotFoundError:
        footer = ""
    with open(out_path, "w", encoding="utf-8") as fh:
        prev_tag = previous_tag()
        fh.write(build_notes(commit_subjects(prev_tag), footer, written_notes(prev_tag)))


if __name__ == "__main__":
    main(sys.argv)

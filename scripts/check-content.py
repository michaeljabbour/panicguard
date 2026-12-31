#!/usr/bin/env python3
"""Check local documentation and the static site. Only known content can take the PR fast path."""
import json
import re
import subprocess
import sys
import tempfile
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[1]
CONTENT = re.compile(
    rb"(?:(?:README|CONTRIBUTING|CHANGELOG|SECURITY|portable/README|docs/[A-Za-z0-9_-]+)\.md"
    rb"|docs/pictures/[A-Za-z0-9_-]+\.png|site/(?:README\.md|access\.png|app\.js|favicon\.svg|index\.html|social\.png|style\.css))"
)


def focused(base):
    # The first parent of GitHub's PR merge commit must be the expected base.
    # Compare trees locally, including BOTH sides of renames and every file.
    if not re.fullmatch(r"[a-f0-9]{40}", base):
        return False
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=ROOT)
    try:
        if git("rev-parse", "HEAD^1").strip() != base.encode():
            return False
        diff = git("diff", "--no-renames", "--name-only", "-z", base, "HEAD", "--")
    except subprocess.CalledProcessError:
        return False
    return content_only(diff)


def content_only(diff):
    return bool(diff) and diff.endswith(b"\0") and all(
        CONTENT.fullmatch(path) for path in diff[:-1].split(b"\0"))


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check_docs():
    for folder in [ROOT, ROOT / "docs", ROOT / "portable", ROOT / "site"]:
        for file in folder.glob("*.md"):
            for href in re.findall(r"\]\(([^\s)]+)\)", file.read_text(encoding="utf-8")):
                link = urlsplit(href)
                if not link.scheme and not link.netloc and link.path:
                    target = (folder / unquote(link.path)).resolve()
                    require(target.is_relative_to(ROOT) and target.exists(), f"{file.name} has a broken link to {href}")


def check_promises(changes=None, promises=None, root=ROOT):
    """Every line of the newest release notes names tests that exist. What a test can't show is listed, to be tried by hand before publishing."""
    changes = (root / "CHANGELOG.md").read_text(encoding="utf-8") if changes is None else changes
    promises = json.loads((root / "scripts/promises.json").read_text(encoding="utf-8")) if promises is None else promises
    version, body = re.search(r"(?ms)^## ([0-9.]+|Unreleased)[^\n]*\n(.*?)(?=^## |\Z)", changes).groups()
    notes, kept = re.findall(r"(?m)^- (.+)", body), promises.get(version, [])
    require(notes, f"{version} has no notes")
    for note in notes:
        require(sum(note.startswith(p["note"]) for p in kept) == 1, f"No test is named in scripts/promises.json for: {note[:80]}")
    for p in kept:
        require(any(n.startswith(p["note"]) for n in notes), f"scripts/promises.json has a note that {version} doesn't: {p['note']}")
        require(p["tests"], f"No test for: {p['note']}")
        for test in p["tests"]:
            file, name = test.split(": ", 1)
            require(re.match(r"Tests/|portable/(src|tests)/|integrations/test_|Sources/TheGuard/Checks/|scripts/check-clients\.py$", file), f"{file} holds no tests")
            text = (root / file).read_text(encoding="utf-8") if (root / file).is_file() else ""
            found = re.search(r"(?:func|fn|def) " + name + r"\(", text) if re.fullmatch(r"\w+", name) else name in "".join(x for x in text.splitlines(True) if re.search(r"\b(say|check)\(", x))
            require(found, f"{file} has no test called {name}")
        if p.get("by_hand"):
            print(f"No test shows this in {version}: {p['note'].strip('*')}. {p['by_hand']}")


class Page(HTMLParser):
    def __init__(self):
        super().__init__()
        self.ids = set()
        self.anchors = set()
        self.assets = set()

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if "id" in attrs:
            require(attrs["id"] not in self.ids, "Duplicate HTML id")
            self.ids.add(attrs["id"])
        if tag == "a" and attrs.get("href", "").startswith("#"):
            self.anchors.add(attrs["href"][1:])
        if tag in ("img", "script", "link"):
            self.assets.add(attrs["href" if tag == "link" else "src"])


def check_site():
    subprocess.run(["node", "--check", "site/app.js"], cwd=ROOT, check=True)
    prefix = "https://github.com/michaeljabbour/theguard/releases/download/v1.2.3/"
    names = ["TheGuard-1.2.3.dmg", "theguard-1.2.3-linux-x64.tar.gz", "theguard-1.2.3-windows-x64-unsigned.exe"]
    release = {"tag_name": "v1.2.3", "assets": [
        {"name": n, "browser_download_url": prefix + n} for n in names]}
    with tempfile.TemporaryDirectory() as folder:
        for data, expected in [(release, 2), (dict(release, draft=True), 0), (dict(release, prerelease=True), 0), ({}, 0)]:
            subprocess.run([sys.executable, "scripts/build-site.py", folder], cwd=ROOT,
                           input=json.dumps(data), text=True, check=True)
            text = (Path(folder) / "index.html").read_text(encoding="utf-8")
            require(text.count(prefix) == expected and names[-1] not in text, "Unexpected downloads")
            if expected:
                require(all(prefix + n in text for n in names[:2]), "Missing public package")
            page = Page()
            page.feed(text)
            page.close()
            require(page.anchors <= page.ids, f"Missing targets {page.anchors - page.ids}")
            for asset in page.assets:
                path = (Path(folder) / asset).resolve()
                require(path.is_relative_to(Path(folder).resolve()) and path.is_file(), f"Missing local asset {asset}")


if __name__ == "__main__":
    if len(sys.argv) == 2:
        print("focused=" + str(focused(sys.argv[1])).lower())
    else:
        check_docs()
        check_promises()
        check_site()

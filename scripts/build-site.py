#!/usr/bin/env python3
"""Puts the homepage in a folder, ready to publish.

    gh api repos/michaeljabbour/theguard/releases/latest | scripts/build-site.py <folder>

Reads the newest published release, if there is one, and gives each system in it a download button in place of the commands.
A system without a download keeps its commands, so no link ever leads nowhere.
"""
import json, re, shutil, sys
from html import escape
from pathlib import Path

SITE = Path(__file__).resolve().parent.parent / "site"
FILES = "https://github.com/michaeljabbour/theguard/releases/download/"
SYSTEMS = {
    "Mac": (r"TheGuard-[\d.]+\.dmg", "Needs macOS 14 or later. Open it and drag TheGuard to Applications."),
    "Windows": (r"theguard-[\d.]+-windows-x64\.exe", "For 64-bit Windows. Open it, and it sits in the tray."),
    "Linux": (r"theguard-[\d.]+-linux-x64\.tar\.gz", "For 64-bit PCs with tray icons. Unpack it and run <code>./theguard --guard</code>. On GNOME, add the AppIndicator extension."),
}
COMMAND = re.compile(r'<div class="command">.*?</div>\s*<p class="quiet">.*?(?=<a |</p>)', re.S)


def fill(page, release):
    version = str(release.get("tag_name", "")).removeprefix("v")
    if release.get("draft") or release.get("prerelease") or not re.fullmatch(r"\d+\.\d+\.\d+", version):
        return page, []
    given = []
    for name, (file, note) in SYSTEMS.items():
        url = next((a["browser_download_url"] for a in release.get("assets", []) if re.fullmatch(file, a["name"]) and a["browser_download_url"].startswith(FILES)), None)
        start = page.index(f'data-system="{name}"')
        if not url:
            continue
        new = f'<p><a class="button" href="{escape(url)}">Download for {name}</a></p>\n      <p class="quiet">Version {version}. {note} '
        rest, n = COMMAND.subn(lambda _: new, page[start:], count=1)
        assert n == 1, f"{name} has no commands to replace"
        page = page[:start] + rest
        given.append(name)
    return page, given


if __name__ == "__main__":
    out = Path(sys.argv[1])
    text = sys.stdin.read().strip()
    page, given = fill((SITE / "index.html").read_text("utf-8"), json.loads(text) if text else {})
    out.mkdir(parents=True, exist_ok=True)
    for f in ("app.js", "style.css", "favicon.svg", "social.png"):
        shutil.copy(SITE / f, out / f)
    (out / "index.html").write_text(page, "utf-8")
    print("Downloads for " + ", ".join(given) if given else "No downloads yet, so every system shows its commands")

#!/usr/bin/env python3
"""Puts the homepage in a folder, ready to publish.

    gh api repos/michaeljabbour/theguard/releases/latest | scripts/build-site.py <folder>

Reads the newest published release, if there is one, and gives each system in it a download button above the commands for building it.
A system without one says it's coming shortly, above its commands, so no link ever leads nowhere.
"""
import json, re, shutil, sys
from html import escape
from pathlib import Path

SITE = Path(__file__).resolve().parent.parent / "site"
FILES = "https://github.com/michaeljabbour/theguard/releases/download/"
SYSTEMS = {      # the first file that is there is the one people get
    "Mac": [(r"TheGuard-[\d.]+\.dmg", "Needs macOS 14 or later. Open it and drag TheGuard to Applications.")],
    "Windows": [
        (r"theguard-[\d.]+-windows-x64\.exe", "For 64-bit Windows. Open it, and it sits in the tray."),
        (r"theguard-[\d.]+-windows-x64-unsigned\.exe", "For 64-bit Windows. It isn’t signed yet, so Windows says it doesn’t know who made it. Choose More info, then Run anyway, or build it yourself."),
    ],
    "Linux": [(r"theguard-[\d.]+-linux-x64\.tar\.gz", "For 64-bit PCs with tray icons. Unpack it and run <code>./theguard --guard</code>. On GNOME, add the AppIndicator extension.")],
}


def fill(page, release):
    version = str(release.get("tag_name", "")).removeprefix("v")
    if release.get("draft") or release.get("prerelease") or not re.fullmatch(r"\d+\.\d+\.\d+", version):
        return page, []
    given = []
    files = {a["name"]: a["browser_download_url"] for a in release.get("assets", []) if a["browser_download_url"].startswith(FILES)}
    for name, choices in SYSTEMS.items():
        found = next(((files[f], note) for pattern, note in choices for f in files if re.fullmatch(pattern, f)), None)
        at = page.index('<div class="command">', page.index(f'data-system="{name}"'))
        if not found:
            page = page[:at] + f'''<p>The {name} download is coming shortly.</p>
      <p class="source">Until then, build it from source</p>
      ''' + page[at:]
            continue
        url, note = found
        page = page[:at] + f'''<p><a class="button" href="{escape(url)}">Download for {name}</a></p>
      <p class="quiet">Version {version}. {note}</p>
      <p class="source">Or build it from source</p>
      ''' + page[at:]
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

#!/usr/bin/env python3
"""Puts the homepage in a folder, ready to publish.

    gh api repos/michaeljabbour/theguard/releases/latest | scripts/build-site.py <folder>

Reads the newest published release, if there is one, and gives each system in it a download button above the commands for building it.
Mac or Linux without one says it's coming shortly, above its commands. Windows builds from source for now, so no link ever leads nowhere.
"""
import json, re, shutil, sys
from html import escape
from pathlib import Path

SITE = Path(__file__).resolve().parent.parent / "site"
FILES = "https://github.com/michaeljabbour/theguard/releases/download/"
SYSTEMS = {
    "Mac": ("TheGuard-{version}.dmg", "Needs macOS 14 or later. Open it and drag TheGuard to Applications. With Homebrew: <code>brew install --cask michaeljabbour/tap/theguard</code>"),
    "Windows": ("theguard-{version}-windows-x64.exe", "For 64-bit Windows. Open it, and it sits in the tray."),
    "Linux": ("theguard-{version}-linux-x64.tar.gz", "For 64-bit PCs with tray icons. Unpack it and run <code>./theguard --guard</code>. On GNOME, add the AppIndicator extension."),
}


def fill(page, release):
    version = str(release.get("tag_name", "")).removeprefix("v")
    if release.get("draft") or release.get("prerelease") or not re.fullmatch(r"\d+\.\d+\.\d+", version):
        return page, []
    out = tuple(map(int, version.split(".")))
    page = re.sub(r"data-preview>(\d+)\.(\d+)\.(\d+) preview",
                  lambda m: "data-preview>New in " + ".".join(m.groups()) if tuple(map(int, m.groups())) <= out else m[0], page)
    given = []
    files = {a["name"]: a["browser_download_url"] for a in release.get("assets", []) if a["browser_download_url"].startswith(FILES)}
    for name, (template, note) in SYSTEMS.items():
        filename = template.format(version=version)
        url = f"{FILES}v{version}/{filename}"
        at = page.index('<div class="command">', page.index(f'data-system="{name}"'))
        if files.get(filename) != url:
            if name == "Windows":      # It builds from source until its downloads are signed, and the page says so.
                continue
            page = page[:at] + f'''<p>The {name} download is coming shortly.</p>
      <p class="source">Until then, build it from source</p>
      ''' + page[at:]
            continue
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
    for f in ("app.js", "style.css", "favicon.svg", "social.png", "agents.png", "workload.png", "computer.png", "bids.png"):
        shutil.copy(SITE / f, out / f)
    (out / "index.html").write_text(page, "utf-8")
    print("Downloads for " + ", ".join(given) if given else "No downloads yet, so every system shows its commands")

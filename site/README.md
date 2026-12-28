# The homepage

Three files and a favicon: `index.html`, `style.css` and `app.js`. No build, no libraries, no trackers, and nothing loaded from anywhere else. `social.png` is the picture other sites show for a link.

## Preview it

```sh
python3 -m http.server 8000 --directory site
```

Then open <http://localhost:8000>. Opening `index.html` straight from the folder works too.

## Change it

- **Finishes** are at the top of `style.css`. The lines read their colors from there.
- **The invented computer** is `APPS` in `app.js`. Never put a real person's there.
- **Downloads.** Nothing to do. When a release is published, `scripts/build-site.py` gives each system in it a download button, with the commands for building it underneath. A system without a download says it's coming shortly.
- **The address of `social.png`** is in full in `index.html`, because social sites need that. It works once this folder is on `main`. Change it if the page gets its own address.

## Where it is

<https://michaeljabbour.github.io/theguard/>. `.github/workflows/pages.yml` publishes it when this folder changes on `main`, and when a release is published, by putting the finished page on the `gh-pages` branch.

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
- **Downloads.** Once a release is published, replace a system's `.command` block in `index.html` with `<a class="button" href="https://github.com/michaeljabbour/theguard/releases/latest">Download for Mac</a>` and change the line under it. A system without a `.command` simply gets no copy button.
- **The address of `social.png`** is in full in `index.html`, because social sites need that. It works once this folder is on `main`. Change it if the page gets its own address.

It isn't published anywhere yet.

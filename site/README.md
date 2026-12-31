# The homepage

The homepage files are `index.html`, `style.css` and `app.js`. No build, no libraries, no trackers, and nothing loaded from anywhere else. `social.png` is the picture other sites show for a link.

## Preview it

```sh
python3 -m http.server 8000 --directory site
```

Then open <http://localhost:8000>. Opening `index.html` straight from the folder works too.

`agents.png`, `workload.png`, `computer.png` and `bids.png` are pictures of the Mac app with sample data, from its snapshot tool. `bids.png` stands in for the live table when JavaScript is off. `access.png` is used by `docs/DESIGN.md`. Run `gh api repos/michaeljabbour/theguard/releases/latest | python3 scripts/build-site.py dist/site` to preview the page with public download buttons. What is new in 0.6.3 is labelled a preview until a stable release reaches that version, then “New in 0.6.3”. Unsigned Windows artifacts stay off the homepage.

## Check the demos

Use the generated page at phone and desktop widths. At the table, watch a few turns, choose an agent to put it first, then pause it. Expand **2 apps active** and **Cool** in the menu. Click an agent that needs you, or the context and limit meters, to open **Agents**. Compare the CPU, memory, context and limit readings. In the console, open **Bids**, switch to **Timeline** and change a reservation. Test keyboard navigation and reduced motion: the table then stands still, and its button plays one move at a time.

All demo readings are invented. Keep resources on the same origin and preserve the content security policy. Exercising the demos should make no requests to analytics, agent services or the visitor’s machine.

## Change it

- **Finishes** are at the top of `style.css`. The lines read their colors from there.
- **The invented computer** is `APPS` in `app.js`, and the agents at the table are `PLAYERS`. The rules in `Table` follow `portable/src/turns.rs`. Never put a real person's there.
- **Downloads.** Nothing to do. When a release is published, `scripts/build-site.py` gives each system in it a download button, with the commands for building it underneath. Mac or Linux without a download says it's coming shortly. Windows shows only how to build it, until its downloads are signed.
- **The address of `social.png`** is in full in `index.html`, because social sites need that. It works once this folder is on `main`. Change it if the page gets its own address.

## Where it is

<https://michaeljabbour.github.io/theguard/>. `.github/workflows/pages.yml` publishes it when this folder changes on `main`, and when a release is published, by putting the finished page on the `gh-pages` branch.

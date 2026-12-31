# CI and release checks

## What runs

- **Pull requests** check relative Markdown file links, local site assets, anchor targets, JavaScript syntax and generated download links using local fixtures. Stable, draft, prerelease and missing-release scenarios cover Mac and Linux links and exclusion of unsigned Windows downloads.
- **Content-only PRs** finish there when every path matches the allowlist in [check-content.py](../scripts/check-content.py). The comparison uses both sides of renames and requires the expected base commit. Unknown files, mixed changes, missing history and failed checks keep the full suite. A failed content check still fails CI.
- **All other PRs, main pushes and release tags** run the Mac, Windows and Linux suites. The [release workflow](../.github/workflows/release.yml) checks the tagged revision again before packaging. The Mac suite also goes through a release's signing with a made-up certificate and a stand-in for Apple, so a broken step shows before a release. Signing and publication follow [Releasing](RELEASING.md).
- New commits supersede stale runs of the same PR. Main pushes and tags keep distinct run IDs.

## Why reuse Cargo's target directory?

The [baseline workflow](https://github.com/michaeljabbour/theguard/actions/runs/52412701116) spent 283 seconds rendering the Windows demo and 265 seconds opening and rendering Linux windows, including a second dependency build. Cargo can reuse dependencies inside each job while tracking feature changes. After the screenshots, CI builds with default features again before checking or uploading the normal executable. Release binaries come from separate clean jobs.

## Validate a change

Run these from the repository root with Python 3.11+, Node.js and actionlint installed.

```sh
python3 scripts/test_content.py
python3 scripts/check-content.py
actionlint .github/workflows/*.yml
```

Compare fresh runners with the same app source and tests. Record the time from run creation to completion separately from the sum of all job durations, including retries. Keep failed attempts in the comparison. When a job fails, inspect the first failing step before retrying.

If a scope error occurs, remove the two platform jobs’ conditional gates and their dependency on the content job. If a feature build interferes with a production check, restore the separate screenshot target directory and its corresponding executable paths. Neither change needs a shared cache purge.

# Releasing

Push a tag. Everything is tested and built, and a **draft** release waits for you to look it over. If any part fails, there is no draft.

The keys below are optional. Without the Mac's, make that download on your own Mac and add it to the draft. Without Azure's, the Windows download has "unsigned" in its name, and the homepage keeps it off the download list.

```sh
# Set the same number in portable/Cargo.toml, portable/Cargo.lock and scripts/build-app.sh.
# Date it in CHANGELOG.md, commit, then:
git tag v0.6.4 && git push origin v0.6.4
```

People hear about it when you press Publish, not before: the app only sees published releases.

Every line of the release notes names its tests in `scripts/promises.json`, or CI fails. `python3 scripts/check-content.py` prints what no test can show. Try each of those in the finished app before you press Publish, and take out or reword what doesn't work.

Before publishing, move completed preview items into the shipped section in [the roadmap](ROADMAP.md), update the README release status, date the changelog and check the [homepage](../site/README.md) against the release assets. Keep local preview packages and unsigned Windows files out of the public release.

## Before the first one

- The feedback forms in `.github/ISSUE_TEMPLATE/` must be on `main`, or Continue on GitHub opens an empty page.
- Turn on Private vulnerability reporting in the repository's security settings, so the link in [SECURITY.md](../SECURITY.md) works.
- Make two labels, `seen` and `in progress`. TheGuard shows both to the person who sent the report. A milestone such as `0.6` tells them which version has the fix.

## Set up once

In the repository's settings, make an environment called `release`. Allow only tags that start with `v`, and add yourself as a reviewer so nothing is signed without a yes. Then add these to it.

| Secret | What it is |
|---|---|
| `MAC_CERTIFICATE_P12` | A Developer ID Application certificate with its private key, exported from Keychain Access, then `base64 -i cert.p12` |
| `MAC_CERTIFICATE_PASSWORD` | The password you gave that export |
| `NOTARY_KEY_P8` | An App Store Connect team key with the Developer role: the whole `.p8` file |
| `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID` | Shown beside that key |
| `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID` | An app registration that trusts this repository's `release` environment, with the Artifact Signing Certificate Profile Signer role. There is no password to store |

| Variable | What it is |
|---|---|
| `SIGNING_ENDPOINT` | The Artifact Signing address for your region, such as `https://eus.codesigning.azure.net/` |
| `SIGNING_ACCOUNT`, `SIGNING_PROFILE` | The names of the account and its public-trust certificate profile |

The app registration's federated credential must name this repository and the `release` environment. Its issuer is `https://token.actions.githubusercontent.com`, its audience `api://AzureADTokenExchange` and its subject `repo:michaeljabbour@51451/theguard@1513183713:environment:release`. GitHub puts the owner's and the repository's numbers in the subject for [repositories made after July 15, 2026](https://github.blog/changelog/2026-04-23-immutable-subject-claims-for-github-actions-oidc-tokens). Add all of the Azure values at once: with only some of them, a release stops.

The Mac side needs an Apple Developer Program membership. The Windows side needs a paid Azure subscription and an identity check that takes a few days, so start that first.

## On your own Mac

`scripts/release-mac.sh` makes the same Mac download without GitHub. It says what it needs. Add it to the draft before you publish:

```sh
gh release upload v0.6.4 dist/TheGuard-0.6.4.dmg
```

Without a certificate, `scripts/install.sh` still builds TheGuard for your own Mac.

## Homebrew

The cask is in [michaeljabbour/homebrew-tap](https://github.com/michaeljabbour/homebrew-tap). Once a day it looks for a new release, tries it on a Mac and then offers it. To do that right after you press Publish:

```sh
gh workflow run cask.yml --repo michaeljabbour/homebrew-tap
```

It needs the published Mac download under its usual name. Homebrew's main collection asks for a repository at least 30 days old and, from its own author, 225 stars, 90 forks or 90 watchers. [Its rules](https://docs.brew.sh/Package-Acceptance-Policy) may change, so check them before submitting.

## In-app updates

Only publishing a stable release tagged `vX.Y.Z` makes it eligible. A push to main, a draft or a prerelease will not trigger an install. A running app checks about every four hours and when someone opens the menu or the console, at most once an hour. Versions up to 0.6.3 check at most once every 24 hours. Allow for operating system scheduling and offline time. No update replaces the running version until the person clicks.

Keep the exact filenames from release.yml and check GitHub supplies a SHA-256 digest for each. Mac requires the same signing team (the project's Team ID for an ad-hoc install), a valid app signature, the expected bundle identifier and version, and Gatekeeper acceptance. Windows requires the signed x64 filename and valid Authenticode signature. Linux takes only the program from the verified x64 tarball, so the agent scripts beside it stay as they were until the person unpacks a new download. All require a writable installation directory. A missing or unsigned asset requires a manual installation. Users of 0.5.0 need one manual upgrade to receive the installer.

To smoke-test a published Mac download without touching an installed app, run `TG_TEST_RELEASE=0.6.1 swift test --filter InstallTests` with the current latest version instead of 0.6.1. Test the actual restart on disposable installations of each supported OS before publishing.

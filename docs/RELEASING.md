# Releasing

Push a tag. Everything is tested, then GitHub waits for your yes. It signs the Mac app, has Apple check it, and leaves a **draft** release for you to look over. If any part fails, there is no draft.

```sh
# Set the same number in portable/Cargo.toml, portable/Cargo.lock and scripts/build-app.sh.
# Date it in CHANGELOG.md, commit, then:
git tag v0.6.4 && git push origin v0.6.4
```

GitHub emails you when the tests pass. Open the run, choose **Review deployments**, tick `release` and approve. Signing takes a few minutes more. Then download the Mac app from the draft and try it: those are the exact bytes people will get.

If something is wrong with it, delete the draft and the tag, fix it on `main` and tag again.

People hear about it when you press Publish, not before: the app only sees published releases.

Every line of the release notes names its tests in `scripts/promises.json`, or CI fails. `python3 scripts/check-content.py` prints what no test can show. Try each of those in the finished app before you press Publish, and take out or reword what doesn't work.

Before publishing, move completed preview items into the shipped section in [the roadmap](ROADMAP.md), update the README release status, date the changelog and check the [homepage](../site/README.md) against the release assets. Keep local preview packages out of the public release. An unsigned Windows build stays with the run and never reaches the draft.

## Before the first one

- The feedback forms in `.github/ISSUE_TEMPLATE/` must be on `main`, or Continue on GitHub opens an empty page.
- Turn on Private vulnerability reporting in the repository's security settings, so the link in [SECURITY.md](../SECURITY.md) works.
- Make two labels, `seen` and `in progress`. TheGuard shows both to the person who sent the report. A milestone such as `0.6` tells them which version has the fix.

## Set up once

The keys live in a GitHub environment called `release`. Only jobs that you approve can read them, and nobody can read them back, you included.

**1. Lock the environment first.** A key added before this could be used without asking. In [Settings → Environments](https://github.com/michaeljabbour/theguard/settings/environments), open `release`, or make it, then:

- Tick **Required reviewers**, add yourself and save. Leave **Prevent self-review** off, because you push the tags too.
- Untick **Allow administrators to bypass configured protection rules** and save.
- Under **Deployment branches and tags**, choose **Selected branches and tags**. Add a rule for the tag `v*` and one for the branch `main`, which trials use.

A release stops at once if the reviewer or the branch limit is missing.

**2. Export the certificate.** In Keychain Access, choose **login**, then **My Certificates**. Right-click **Developer ID Application**, choose **Export**, and save it as `theguard.p12` in Downloads with a new password.

**3. Make a key for Apple's check.** In App Store Connect, open [Users and Access → Integrations](https://appstoreconnect.apple.com/access/integrations/api), then **Team Keys**. Add one called `theguard GitHub` with the **Developer** role. Download its `.p8` file, which Apple offers only once. The page also shows the Key ID and, above the list, the Issuer ID.

**4. Put them in GitHub.** In Terminal, one line at a time. Those without a file ask for the value and don't show it:

```sh
base64 -i ~/Downloads/theguard.p12 | gh secret set MAC_CERTIFICATE_P12 --env release --repo michaeljabbour/theguard
gh secret set MAC_CERTIFICATE_PASSWORD --env release --repo michaeljabbour/theguard
gh secret set NOTARY_KEY_P8 --env release --repo michaeljabbour/theguard < ~/Downloads/AuthKey_KEYID.p8   # your file's name
gh secret set NOTARY_KEY_ID --env release --repo michaeljabbour/theguard
gh secret set NOTARY_ISSUER_ID --env release --repo michaeljabbour/theguard
```

**5. Try them.** On the [Release workflow](https://github.com/michaeljabbour/theguard/actions/workflows/release.yml), choose **Run workflow** on `main` and approve it. It signs and notarises with the real keys, throws the result away and releases nothing. When it's green, delete both files from Downloads and empty the Trash.

If a key leaks, revoke it in App Store Connect, or the certificate in your Apple Developer account, and set the new one the same way. Anything signed in to GitHub as you can also approve a run, so don't let an agent do that for you.

### Windows

These are optional. Without them the Windows program is built as a check, and the release has no Windows download. Add all of them at once: with only some, a release stops.

| Secret | What it is |
|---|---|
| `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID` | An app registration that trusts this repository's `release` environment, with the Artifact Signing Certificate Profile Signer role. There is no password to store |

| Variable | What it is |
|---|---|
| `SIGNING_ENDPOINT` | The Artifact Signing address for your region, such as `https://eus.codesigning.azure.net/` |
| `SIGNING_ACCOUNT`, `SIGNING_PROFILE` | The names of the account and its public-trust certificate profile |

The app registration's federated credential must name this repository and the `release` environment. Its issuer is `https://token.actions.githubusercontent.com`, its audience `api://AzureADTokenExchange` and its subject `repo:michaeljabbour@51451/theguard@1513183713:environment:release`. GitHub puts the owner's and the repository's numbers in the subject for [repositories made after July 15, 2026](https://github.blog/changelog/2026-04-23-immutable-subject-claims-for-github-actions-oidc-tokens). This needs a paid Azure subscription and an identity check that takes a few days.

## On your own Mac

`scripts/release-mac.sh` makes the same Mac download without GitHub, if GitHub is ever down. It says what it needs. Releases don't use it by hand any more.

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

# Releasing

Push a tag. Everything is tested and built, and a **draft** release waits for you to look it over. If any part fails, there is no draft.

The keys below are optional. Without the Mac's, make that download on your own Mac and add it to the draft. Without Azure's, the Windows download has "unsigned" in its name, and the homepage tells people what Windows will say about it.

```sh
# Set the same number in portable/Cargo.toml, portable/Cargo.lock and scripts/build-app.sh.
# Date it in CHANGELOG.md, commit, then:
git tag v0.5.0 && git push origin v0.5.0
```

People hear about it when you press Publish, not before: the app only sees published releases.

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

The Mac side needs an Apple Developer Program membership. The Windows side needs a paid Azure subscription and an identity check that takes a few days, so start that first.

## On your own Mac

`scripts/release-mac.sh` makes the same Mac download without GitHub. It says what it needs. Add it to the draft before you publish:

```sh
gh release upload v0.5.0 dist/TheGuard-0.5.0.dmg
```

Without a certificate, `scripts/install.sh` still builds TheGuard for your own Mac.

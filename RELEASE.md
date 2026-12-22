# Release

Commits written as [Conventional Commits](https://www.conventionalcommits.org) decide the version number and write
the changelog, one merge of a pull request is the decision "release now", and GitHub Actions builds the app and
attaches it to the release. Nobody types a version number, a tag or a changelog by hand.

```
commits on main ──> release-please keeps PR "chore(main): release x.y.z" up to date
                                         │
                                  you merge the PR
                                         │
                     tag vx.y.z + GitHub release with the notes
                                         │
              job "build": mac app (.dmg + .zip) attached to the release
```

## Files

| file | role |
| --- | --- |
| `.github/workflows/release.yml` | job `release-please` (pull request, tag, release) and job `build` (app files) |
| `.github/workflows/ci.yml` | tests + build on other branches and pull requests, releases nothing |
| `release-please-config.json` | what is released |
| `.release-please-manifest.json` | the last released version, release-please counts from it |
| `version.txt` | the version, `scripts/build-app.sh` writes it into the app. The window shows it next to the gear, local builds show the first 5 characters of the commit hash |
| `CHANGELOG.md` | created by the first release |

Only release-please changes `version.txt`, the manifest and `CHANGELOG.md`.

## Commit message = version bump

| commit | bump | in the changelog |
| --- | --- | --- |
| `feat(scope): ...` | minor | "Features" |
| `fix(scope): ...`, `perf(scope): ...` | patch | "Bug Fixes" / "Performance Improvements" |
| any type with `!` + footer `BREAKING CHANGE: ...` | major | "⚠ BREAKING CHANGES" |
| `docs`, `refactor`, `test`, `chore`, `ci`, `build`, `style` | none | not listed |

The biggest bump since the last release wins. The subject of a `feat` or `fix` is read by users of the app, so write
it as a sentence about the app, not about the code. To force a version, add the footer `Release-As: 1.0.0`.

## Everyday use

```sh
# is there something to release?
gh pr list --search "chore(main): release"

# release it
gh pr merge <number> --merge

# watch the build, then see the files
gh run watch
gh release view --web
```

Then `git pull`, because `main` has new commits. If job `build` fails, the release has no files: fix it on `main` and
release the fix as the next patch version.

## One-time setup of the repository

**Settings > Actions > General > Workflow permissions**: tick **Allow GitHub Actions to create and approve pull
requests**, or:

```sh
gh api -X PUT repos/stopsopa/clipboard/actions/permissions/workflow \
  -f default_workflow_permissions=read -F can_approve_pull_request_reviews=true
```

No secrets are needed.

## Signing

Released files are ad-hoc signed and not notarized. This has two effects:

- After downloading: `xattr -cr "/Applications/Clipboard.app"`.
- macOS ties permissions to the signature, and an ad-hoc signature changes with every version. After **every update**
  Accessibility and Paste from Other Apps have to be granted again (remove the old entry from the list if the switch
  has no effect).

A local build with `scripts/build-app.sh` uses the certificate from your keychain and keeps the permissions. To get
the same for releases, export a certificate to the secrets of the repository and pass it as `SIGN_IDENTITY`.

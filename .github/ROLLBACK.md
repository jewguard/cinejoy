# Taking back a stable release

Published releases never change. Their files and their tag stay, only which version the apps are offered can change.

## What each step reaches

- People still on an older version stop being offered the bad one within minutes.
- People who already installed the bad one keep it. Every app installs only a higher version, so only a new release helps them.
- AltStore and Feather read the source of the offered release, so iPhones go back with it.
- `v1.0.58` to `v1.0.104` have a store picture taken from the live site, with show titles in it. Offering one of them brings that picture back.

Do both steps, first the offer, then the new release.

## 1. Offer the last good version

GitHub, Actions, Offer a release, Run workflow on `main`.

1. Type the good version, for example `v1.0.87`, and leave the box empty. The run says what would change.
2. Run it again with the box ticked. It checks the signature and every app of that version, makes it the latest, marks every newer one as a pre-release, then does the same on the mirror site.

The same from a computer with `gh` signed in:

```
python3 .github/scripts/offer_release.py --tag v1.0.87
python3 .github/scripts/offer_release.py --tag v1.0.87 --apply
```

To undo it, run the same thing with the newer version.

## 2. Release the fix

1. Undo the bad change on a branch named `release/something`, with `git revert` of the bad commit.
2. Write what people get in `.github/NEXT_RELEASE.md`. Without new notes nothing is published.
3. Push the branch and wait until every check is green, the practice release too.
4. Move `main` to that commit. The new release gets a higher number and reaches everyone.

## What not to do

- Do not run old release runs again. Runs from before this page can remake a release of an old version.
- Do not delete a release or its tag. A tag name of a published release can never be used again.
- Do not move `main` back to an old commit. It would build a new version without saying what changed.

## The mirror site

The apps ask git.jewguard.dev only when GitHub can not be reached. It offers what GitHub offers, checked every day and after every release. By hand: GitHub, Actions, Mirror site, Run workflow.

- It copies only releases with a good signature.
- It never deletes its newest ten, even if GitHub loses its releases.
- If it says a file on the mirror is different, delete that file from the release in Gitea and run it again.

## Keys to keep somewhere safe

GitHub does not show a secret again, so a copy outside GitHub is the only way back.

- The Android keystore with its password, alias and key password. Without it no Android or Fire TV app can ever be updated again, people would have to uninstall first.
- The signing key for `SHA256SUMS.txt`. Without it the installed apps refuse every new release. See `RELEASE_SIGNING.md`.
- The Gitea token can be made again at any time.

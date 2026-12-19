# Security Policy

## Supported Versions

Security fixes are released for the latest release only. CineJoy checks
GitHub Releases for updates automatically with fallback to the official
`git.jewguard.dev` backup mirror (you can turn Auto Update on or off in
Settings), so staying on the latest release is the safest option. Download
CineJoy only from GitHub Releases or the official `git.jewguard.dev` backup
mirror.

| Version       | Supported          |
| ------------- | ------------------ |
| Latest release | :white_check_mark: |
| Older releases | :x:               |

Each release ships a signed `SHA256SUMS.txt`. The apps check its signature
against a pinned key before they trust any update, and refuse a missing,
changed or wrongly signed list. See `.github/RELEASE_SIGNING.md`.

If you are reporting an issue found in an older release, please update
first and confirm whether it still happens on the latest version.

## Reporting a Vulnerability

Please report vulnerabilities privately. Do not open a public issue with
details of the vulnerability.

Preferred route: use the **Security** tab on this repository and choose
**Report a vulnerability**, or go directly to
<https://github.com/jewguard/cinejoy/security/advisories/new>.

If that page is not available to you, open an issue titled
**Security report** containing no vulnerability details. A maintainer
will reply and move the details to a private channel.

Please include as much of the following as you can:

- App version and platform (Android, Fire TV, iOS, macOS, or Windows)
- Steps to reproduce the problem
- The impact you were able to demonstrate

Please never include anyone else's private data, account tokens, or
credentials in a report.

What to expect:

- Reports are acknowledged as soon as practical, with updates while the
  issue is investigated.
- Confirmed vulnerabilities are fixed in a new release. Release timing
  depends on severity and complexity.
- Reporters are credited in the release notes or security advisory
  unless they prefer to remain anonymous.
- Please give a reasonable amount of time for a fix to be released
  before publicly disclosing the details.

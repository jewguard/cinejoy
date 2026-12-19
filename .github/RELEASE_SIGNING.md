# Signed checksum list

Every stable release ships `SHA256SUMS.txt` and `SHA256SUMS.txt.sig`.
The signature is ECDSA P-256 with SHA-256, stored as one line of base64 DER.
The public key is in `.github/stable-sums-public-key.txt` and is pinned in the Android, iOS, macOS and Windows apps.

Apps built from this change refuse an update when the signature is missing, the list was changed or the signature comes from another key.
Apps released before this change still accept an unsigned list, so they keep updating.

The private key lives only in the `stable-release` GitHub environment, which only `main` can use.
The release job checks that the key matches the pinned public key, signs, verifies with the pinned key and deletes the key file.
With no key or a wrong key the release stops and nothing is published.

## Owner setup

Do this once, before `main` moves to this change, because a release without the key fails.
Run it on your own computer, in the folder that holds `stable-sums-private.pem`.

1. Check the private key matches the pinned key. The two lines must be the same.

```
openssl pkey -in stable-sums-private.pem -pubout -outform DER | openssl base64 -A; echo
cat .github/stable-sums-public-key.txt
```

2. Create the protected environment and allow only `main`.

```
gh api -X PUT repos/jewguard/cinejoy/environments/stable-release --input - <<'JSON'
{"can_admins_bypass": false, "deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}
JSON
gh api -X POST repos/jewguard/cinejoy/environments/stable-release/deployment-branch-policies -f name=main -f type=branch
```

3. Store the key as an environment secret. It is read from the file, so it never shows on screen or in shell history.

```
gh secret set STABLE_SUMS_SIGNING_KEY --env stable-release --repo jewguard/cinejoy < stable-sums-private.pem
```

4. Check it landed in the right place.

```
gh secret list --env stable-release --repo jewguard/cinejoy
gh secret list --repo jewguard/cinejoy
gh api repos/jewguard/cinejoy/environments/stable-release/deployment-branch-policies --jq '.branch_policies[].name'
```

The first list shows `STABLE_SUMS_SIGNING_KEY`.
The second list must not show it.
The last command prints only `main`.

5. Keep one encrypted offline copy and remove the plain file.

```
gpg --symmetric --cipher-algo AES256 stable-sums-private.pem
shred -u stable-sums-private.pem
```

On macOS use `rm -P stable-sums-private.pem` in place of `shred -u`.

## Check a release by hand

```
curl -fsSLO https://github.com/jewguard/cinejoy/releases/latest/download/SHA256SUMS.txt
curl -fsSLO https://github.com/jewguard/cinejoy/releases/latest/download/SHA256SUMS.txt.sig
tr -d '[:space:]' < .github/stable-sums-public-key.txt | openssl base64 -d -A > pub.der
openssl pkey -pubin -inform DER -in pub.der -out pub.pem
tr -d '[:space:]' < SHA256SUMS.txt.sig | openssl base64 -d -A > sig.der
openssl dgst -sha256 -verify pub.pem -signature sig.der SHA256SUMS.txt
```

The first check prints `Verified OK`.

## If the key is lost or leaked

Lost: make a new key pair, pin the new public key in all apps and in `.github/stable-sums-public-key.txt`, and tell users to install that build by hand once.
Leaked: do the same, delete the old secret with `gh secret delete STABLE_SUMS_SIGNING_KEY --env stable-release --repo jewguard/cinejoy`, and treat any release signed after the leak as untrusted.

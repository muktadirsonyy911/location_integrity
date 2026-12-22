# Security policy

## Reporting a vulnerability

If you find a way to bypass detection or attestation verification, please **do not open a public issue**. Report it privately through GitHub: open the repository's **Security** tab and choose **Report a vulnerability**.

Please include the package and version, what an attacker can do, and steps to reproduce. You will get a reply within 7 days, and a fix or mitigation plan within 30 days for confirmed issues. With your permission, you will be credited in the changelog.

## Scope

In scope: `location_integrity` and `location_integrity_server`, especially report binding, nonce handling, App Attest and Play Integrity verification.

Out of scope: known limits listed in the README, such as root hiding tools (for example Magisk DenyList) defeating client-side checks. Attestation verified on your server is the defence against those.

## Supported versions

Only the latest published version of each package receives security fixes.

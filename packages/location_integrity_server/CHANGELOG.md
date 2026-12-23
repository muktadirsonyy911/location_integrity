## 0.1.1

* README: link to the verifier Docker service for Node.js, PHP, Python, Java and Go backends.

## 0.1.0

* Initial release.
* `CheckInVerifier`: verifies `AttestedReport` check-ins and `DeviceRegistration`s from the `location_integrity` Flutter package, with single-use nonces bound to the user and a configurable `DecisionPolicy`.
* `PlayIntegrityVerifier`: decodes standard-request tokens with Google's API and checks request hash, package, signing certificate, token age, and app and device verdicts.
* `AppAttestVerifier`: verifies App Attest attestations (certificate chain, nonce, key id, app id, environment) and assertions (signature, app id, counter).
* In-memory nonce and key stores, and interfaces for database-backed ones.
* `PlayIntegrityVerifier.fromServiceAccount`: one-line setup from a service account JSON key.
* `verifyCheckIn` accepts `CheckIn.toJson()` bodies from devices that could not attest (`"platform": "none"`), decided by `DecisionPolicy.unattested`.
* `ServerChecks` and `CheckInHistoryStore`: impossible travel between a user's check-ins (across devices) and fix freshness by server time, reported in `CheckInResult.serverFindings`.

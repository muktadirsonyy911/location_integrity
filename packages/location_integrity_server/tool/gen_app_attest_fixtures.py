"""Generates App Attest test fixtures in Apple's format, signed by a test CA.

Real attestations can only come from Apple devices, so tests use a chain
that mirrors Apple's: P-384 root -> P-384 intermediate -> P-256 credential
certificate carrying the 1.2.840.113635.100.8.2 nonce extension.

Run from the package root:  python3 -I tool/gen_app_attest_fixtures.py
Writes test/fixtures/app_attest.json. Needs the openssl CLI.
"""
import base64
import hashlib
import json
import os
import subprocess
import sys
import tempfile

TEAM_ID = "TEAMID1234"
BUNDLE_ID = "dev.example.checkin"
RP_ID_HASH = hashlib.sha256(f"{TEAM_ID}.{BUNDLE_ID}".encode()).digest()
AAGUID = {"development": b"appattestdevelop", "production": b"appattest" + bytes(7)}


def run(*args, cwd):
    subprocess.run(["openssl", *args], cwd=cwd, check=True, capture_output=True)


def cbor(value):
    """Minimal CBOR encoder for str, bytes, int >= 0, list and dict."""
    def head(major, n):
        if n < 24:
            return bytes([major << 5 | n])
        for info, size in ((24, 1), (25, 2), (26, 4), (27, 8)):
            if n < 1 << (8 * size):
                return bytes([major << 5 | info]) + n.to_bytes(size, "big")
        raise ValueError(n)

    if isinstance(value, bool):
        raise TypeError("bool unsupported")
    if isinstance(value, int):
        return head(0, value)
    if isinstance(value, bytes):
        return head(2, len(value)) + value
    if isinstance(value, str):
        data = value.encode()
        return head(3, len(data)) + data
    if isinstance(value, list):
        return head(4, len(value)) + b"".join(cbor(v) for v in value)
    if isinstance(value, dict):
        return head(5, len(value)) + b"".join(cbor(k) + cbor(v) for k, v in value.items())
    raise TypeError(type(value))


def make_ca(d, name, parent=None):
    run("ecparam", "-name", "secp384r1", "-genkey", "-noout", "-out", f"{name}.key", cwd=d)
    with open(os.path.join(d, "ca.cnf"), "w") as f:
        f.write("[req]\ndistinguished_name=dn\n[dn]\n"
                "[v3]\nbasicConstraints=critical,CA:true\nkeyUsage=critical,keyCertSign,cRLSign\n")
    if parent is None:
        run("req", "-new", "-x509", "-key", f"{name}.key", "-subj", f"/CN={name}",
            "-days", "3650", "-sha384", "-out", f"{name}.pem",
            "-config", "ca.cnf", "-extensions", "v3", cwd=d)
    else:
        run("req", "-new", "-key", f"{name}.key", "-subj", f"/CN={name}", "-out", f"{name}.csr", cwd=d)
        run("x509", "-req", "-in", f"{name}.csr", "-CA", f"{parent}.pem", "-CAkey", f"{parent}.key",
            "-set_serial", "2", "-days", "3650", "-sha384", "-extfile", "ca.cnf",
            "-extensions", "v3", "-out", f"{name}.pem", cwd=d)


def der(d, pem_name):
    out = subprocess.run(["openssl", "x509", "-in", pem_name, "-outform", "DER"],
                         cwd=d, check=True, capture_output=True)
    return out.stdout


def ec_point(d, key_name):
    out = subprocess.run(["openssl", "ec", "-in", key_name, "-pubout", "-outform", "DER"],
                         cwd=d, check=True, capture_output=True)
    return out.stdout[-65:]  # uncompressed P-256 point at the end of SPKI


def sign(d, key_name, data):
    path = os.path.join(d, "msg.bin")
    with open(path, "wb") as f:
        f.write(data)
    out = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key_name, "msg.bin"],
                         cwd=d, check=True, capture_output=True)
    return out.stdout


def attestation(d, env, challenge, serial):
    key = f"leaf_{env}.key"
    run("ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", key, cwd=d)
    point = ec_point(d, key)
    key_id = hashlib.sha256(point).digest()
    cose_key = cbor({"kty": 2})  # contents are not checked by the server
    auth_data = (RP_ID_HASH + bytes([0x40]) + (0).to_bytes(4, "big") + AAGUID[env]
                 + len(key_id).to_bytes(2, "big") + key_id + cose_key)
    nonce = hashlib.sha256(auth_data + hashlib.sha256(challenge.encode()).digest()).digest()
    ext_value = bytes([0x30, 0x24, 0xA1, 0x22, 0x04, 0x20]) + nonce
    with open(os.path.join(d, "leaf.cnf"), "w") as f:
        f.write(f"[v3]\n1.2.840.113635.100.8.2=DER:{ext_value.hex()}\n")
    run("req", "-new", "-key", key, "-subj", f"/CN={key_id.hex()}", "-out", "leaf.csr", cwd=d)
    run("x509", "-req", "-in", "leaf.csr", "-CA", "intermediate.pem", "-CAkey", "intermediate.key",
        "-set_serial", str(serial), "-days", "3650", "-sha256", "-extfile", "leaf.cnf",
        "-extensions", "v3", "-out", f"leaf_{env}.pem", cwd=d)
    obj = {"fmt": "apple-appattest",
           "attStmt": {"x5c": [der(d, f"leaf_{env}.pem"), der(d, "intermediate.pem")],
                       "receipt": b"test-receipt"},
           "authData": auth_data}
    return key, base64.b64encode(key_id).decode(), base64.b64encode(cbor(obj)).decode()


def assertion(d, key, payload, counter):
    auth_data = RP_ID_HASH + bytes([0x40]) + counter.to_bytes(4, "big")
    nonce = hashlib.sha256(auth_data + hashlib.sha256(payload.encode()).digest()).digest()
    obj = {"signature": sign(d, key, nonce), "authenticatorData": auth_data}
    return base64.b64encode(cbor(obj)).decode()


def main():
    out_path = os.path.join("test", "fixtures", "app_attest.json")
    with tempfile.TemporaryDirectory() as d:
        make_ca(d, "root")
        make_ca(d, "intermediate", parent="root")
        challenge = "registration-challenge-1"
        key_dev, key_id_dev, att_dev = attestation(d, "development", challenge, 10)
        _, key_id_prod, att_prod = attestation(d, "production", challenge, 11)

        payload1 = json.dumps({"nonce": "NONCE_1", "report": {"schemaVersion": 1}},
                              separators=(",", ":"))
        payload2 = json.dumps({"nonce": "NONCE_2", "report": {"schemaVersion": 1}},
                              separators=(",", ":"))
        fixtures = {
            "teamId": TEAM_ID,
            "bundleId": BUNDLE_ID,
            "rootPem": open(os.path.join(d, "root.pem")).read(),
            "challenge": challenge,
            "development": {"keyId": key_id_dev, "attestation": att_dev},
            "production": {"keyId": key_id_prod, "attestation": att_prod},
            "assertions": [
                {"payload": payload1, "counter": 1,
                 "assertion": assertion(d, key_dev, payload1, 1)},
                {"payload": payload2, "counter": 2,
                 "assertion": assertion(d, key_dev, payload2, 2)},
            ],
            # Signs arbitrary payloads for end-to-end tests.
            "developmentPrivateKeyPem": open(os.path.join(d, key_dev)).read(),
        }
        make_ca(d, "other_root")
        fixtures["untrustedRootPem"] = open(os.path.join(d, "other_root.pem")).read()

    with open(out_path, "w") as f:
        json.dump(fixtures, f, indent=2)
    print(f"Wrote {out_path}")


if __name__ == "__main__":
    sys.exit(main())

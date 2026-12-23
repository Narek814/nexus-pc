"""Revokes the Apple Development certificate that this TestFlight build has just created.

Every archive on a fresh runner makes Xcode create a new Development certificate. Its private key is lost
with the runner, and after ten such certificates Apple refuses to sign (run 15, 2026-12-23).

stdin: the certificates of the runner's keychain (`security find-certificate -a -c "Apple Development" -p`).
Only a certificate with the same serial number AND a Development type is revoked; distribution
certificates are never touched. Standard library and the openssl command only.
"""
import base64
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request

DEVELOPMENT_TYPES = {"DEVELOPMENT", "IOS_DEVELOPMENT"}
PEM = re.compile(r"-----BEGIN CERTIFICATE-----.+?-----END CERTIFICATE-----", re.S)


def normalize(serial):
    return serial.strip().replace(":", "").upper().lstrip("0")


def local_serials(pem_text):
    """Serial numbers of the "Apple Development" certificates in the keychain dump."""
    found = set()
    for pem in PEM.findall(pem_text):
        out = subprocess.run(["openssl", "x509", "-noout", "-serial", "-subject"], input=pem,
                             capture_output=True, text=True, check=True).stdout
        if re.search(r"CN\s*=\s*Apple Development", out):
            found.add(normalize(re.search(r"serial=([0-9A-Fa-f]+)", out).group(1)))
    return found


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def raw_signature(der):
    """ECDSA P-256 signature: DER (openssl) to the 64 bytes that a JWT needs."""
    def integer(at):
        if der[at] != 2:
            raise ValueError("unexpected signature format")
        end = at + 2 + der[at + 1]
        return int.from_bytes(der[at + 2:end], "big").to_bytes(32, "big"), end
    if der[0] != 0x30:
        raise ValueError("unexpected signature format")
    r, at = integer(2)
    s, _ = integer(at)
    return r + s


def make_token(key_path, key_id, issuer, now):
    head = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    body = {"iss": issuer, "iat": now, "exp": now + 300, "aud": "appstoreconnect-v1"}
    text = ".".join(b64url(json.dumps(part).encode()) for part in (head, body))
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key_path], input=text.encode(),
                         capture_output=True, check=True).stdout
    return f"{text}.{b64url(raw_signature(der))}"


def call(base, token, method, path):
    request = urllib.request.Request(base + path, method=method, headers={"Authorization": f"Bearer {token}"})
    with urllib.request.urlopen(request, timeout=30) as response:
        data = response.read()
    return json.loads(data) if data else {}


def revoke(serials, base, token):
    """Returns the number of revoked certificates."""
    if len(serials) > 1:
        raise RuntimeError("more than one Development certificate in the keychain; nothing revoked")
    certificates = call(base, token, "GET", "/v1/certificates?limit=200")["data"]
    revoked = 0
    for item in certificates:
        attributes = item["attributes"]
        if (attributes.get("certificateType") in DEVELOPMENT_TYPES
                and normalize(attributes.get("serialNumber") or "") in serials):
            call(base, token, "DELETE", f"/v1/certificates/{item['id']}")
            revoked += 1
    return revoked


def main():
    serials = local_serials(sys.stdin.read())
    if not serials:
        print("No Development certificate was created by this build.")
        return 0
    token = make_token(os.environ["ASC_KEY_PATH"], os.environ["ASC_KEY_ID"], os.environ["ASC_ISSUER_ID"],
                       int(time.time()))
    if revoke(serials, "https://api.appstoreconnect.apple.com", token) != 1:
        raise RuntimeError("the certificate of this build was not found in the account")
    print("The Development certificate of this build is revoked.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except urllib.error.HTTPError as error:
        sys.exit(f"App Store Connect answered {error.code}")
    except (OSError, KeyError, ValueError, RuntimeError, subprocess.CalledProcessError) as error:
        sys.exit(f"{type(error).__name__}: {error}")

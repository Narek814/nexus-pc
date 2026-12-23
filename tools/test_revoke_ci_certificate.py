"""Tests of revoke_ci_certificate.py against a local fake of the App Store Connect API."""
import http.server
import json
import os
import subprocess
import sys
import tempfile
import threading
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import revoke_ci_certificate as tool


def openssl(*args, **kwargs):
    return subprocess.run(["openssl", *args], check=True, capture_output=True, **kwargs).stdout


def certificate(folder, name, serial):
    return openssl("req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-nodes",
                   "-keyout", os.path.join(folder, "unused.pem"), "-subj", f"/CN={name}/O=Test",
                   "-set_serial", f"0x{serial}", "-days", "1").decode()


class RevokeTests(unittest.TestCase):
    def setUp(self):
        self.certificates = [
            {"id": "own", "attributes": {"certificateType": "DEVELOPMENT", "serialNumber": "0A1B2C"}},
            {"id": "other", "attributes": {"certificateType": "DEVELOPMENT", "serialNumber": "77AA"}},
            {"id": "dist", "attributes": {"certificateType": "DISTRIBUTION", "serialNumber": "D157"}},
        ]
        self.deleted = deleted = []
        certificates = self.certificates

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                data = json.dumps({"data": certificates}).encode()
                self.send_response(200)
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

            def do_DELETE(self):
                deleted.append(self.path)
                self.send_response(204)
                self.end_headers()

            def log_message(self, *args):
                pass

        self.server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.base = f"http://127.0.0.1:{self.server.server_port}"
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def test_only_the_certificate_of_this_build_is_revoked(self):
        self.assertEqual(tool.revoke({"A1B2C"}, self.base, "t"), 1)
        self.assertEqual(self.deleted, ["/v1/certificates/own"])

    def test_a_distribution_certificate_is_never_revoked(self):
        self.assertEqual(tool.revoke({"D157"}, self.base, "t"), 0)
        self.assertEqual(self.deleted, [])

    def test_two_local_certificates_revoke_nothing(self):
        with self.assertRaises(RuntimeError):
            tool.revoke({"A1B2C", "77AA"}, self.base, "t")
        self.assertEqual(self.deleted, [])

    def test_serials_come_only_from_development_certificates(self):
        with tempfile.TemporaryDirectory() as folder:
            dump = (certificate(folder, "Apple Development: Created via API (X)", "0a1b2c")
                    + certificate(folder, "Apple Distribution: Someone (X)", "d157"))
        self.assertEqual(tool.local_serials(dump), {"A1B2C"})
        self.assertEqual(tool.local_serials(""), set())

    def test_token_signature_is_valid(self):
        with tempfile.TemporaryDirectory() as folder:
            key, public, sig = (os.path.join(folder, n) for n in ("k.p8", "pub.pem", "sig.der"))
            openssl("genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-out", key)
            openssl("pkey", "-in", key, "-pubout", "-out", public)
            for now in range(20):  # different signatures: leading zeros and sign bytes in DER
                text, signature = tool.make_token(key, "KID", "ISS", now).rsplit(".", 1)
                raw = tool.base64.urlsafe_b64decode(signature + "==")
                self.assertEqual(len(raw), 64)

                def integer(part):
                    part = part.lstrip(b"\0")
                    part = b"\0" + part if part[0] > 127 else part
                    return bytes([2, len(part)]) + part
                body = integer(raw[:32]) + integer(raw[32:])
                with open(sig, "wb") as file:
                    file.write(bytes([0x30, len(body)]) + body)
                openssl("dgst", "-sha256", "-verify", public, "-signature", sig, input=text.encode())


if __name__ == "__main__":
    unittest.main()

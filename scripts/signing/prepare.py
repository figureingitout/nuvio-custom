#!/usr/bin/env python3
"""Creates what is needed to sign the app for your own registered iPhones.

Uses the App Store Connect API with a DEVELOPMENT certificate, so it never
touches the distribution certificates that App Store apps depend on. It never
revokes a certificate, and only replaces profiles whose names it owns.
"""
import base64
import json
import os
import pathlib
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = os.environ.get("ASC_API_URL", "https://api.appstoreconnect.apple.com")
PROFILE_PREFIX = "Nuvio Custom Dev"


def openssl(*args, data=None):
    return subprocess.run(["openssl", *args], input=data, check=True, capture_output=True).stdout


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def raw_signature(der):
    """Converts openssl's DER ECDSA signature to the 64 bytes a JWT needs."""
    def integer(at):
        assert der[at] == 2
        end = at + 2 + der[at + 1]
        return der[at + 2:end].lstrip(b"\0").rjust(32, b"\0"), end
    r, end = integer(2)
    s, _ = integer(end)
    return r + s


class Client:
    def __init__(self, key_id, issuer, key_path):
        now = int(time.time())
        head = b64url(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}).encode())
        body = b64url(json.dumps({
            "iss": issuer, "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1",
        }).encode())
        signature = openssl("dgst", "-sha256", "-sign", str(key_path), data=f"{head}.{body}".encode())
        self.token = f"{head}.{body}.{b64url(raw_signature(signature))}"

    def call(self, method, path, body=None):
        request = urllib.request.Request(
            API + path, method=method,
            data=json.dumps(body).encode() if body else None,
            headers={"Authorization": f"Bearer {self.token}", "Content-Type": "application/json"},
        )
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                text = response.read()
                return json.loads(text) if text else {}
        except urllib.error.HTTPError as error:
            try:
                errors = json.loads(error.read())["errors"]
                detail = "; ".join(e.get("detail") or e.get("title", "") for e in errors)
            except (ValueError, KeyError):
                detail = error.reason
            sys.exit(f"Apple refused {method} {path.split('?')[0]} ({error.code}): {detail}")

    def list(self, resource, **filters):
        query = urllib.parse.urlencode({"limit": 200, **{f"filter[{k}]": v for k, v in filters.items()}})
        return self.call("GET", f"/v1/{resource}?{query}")["data"]

    def create(self, resource, attributes, relationships=None):
        data = {"type": resource, "attributes": attributes}
        if relationships:
            data["relationships"] = relationships
        return self.call("POST", f"/v1/{resource}", {"data": data})["data"]


def link(resource, item_id):
    return {"type": resource, "id": item_id}


def devices(client):
    udid = os.environ.get("IPHONE_UDID", "").strip()
    found = client.list("devices", platform="IOS")
    if udid and not any(d["attributes"]["udid"].lower() == udid.lower() for d in found):
        found.append(client.create("devices", {"name": "Nuvio iPhone", "platform": "IOS", "udid": udid}))
    usable = [
        d for d in found
        if d["attributes"].get("status", "ENABLED") == "ENABLED"
        and d["attributes"].get("deviceClass", "IPHONE") == "IPHONE"
    ]
    if not usable:
        sys.exit("No iPhone is registered on this Apple account. Add the IPHONE_UDID secret and run again.")
    return usable


def certificate(client, out):
    """Reuses the saved certificate while Apple still lists it, otherwise makes one."""
    key, cert, saved_id = out / "dev.key", out / "dev.cer", out / "certificate-id"
    if key.exists() and cert.exists() and saved_id.exists():
        current = {c["id"] for c in client.list("certificates")}
        still_valid = subprocess.run(
            ["openssl", "x509", "-inform", "DER", "-in", str(cert), "-noout", "-checkend", "604800"],
            capture_output=True,
        ).returncode == 0
        if saved_id.read_text().strip() in current and still_valid:
            return saved_id.read_text().strip()
    openssl("genrsa", "-out", str(key), "2048")
    csr = openssl("req", "-new", "-key", str(key), "-subj", "/CN=Nuvio Custom/C=US").decode()
    made = client.create("certificates", {"certificateType": "DEVELOPMENT", "csrContent": csr})
    cert.write_bytes(base64.b64decode(made["attributes"]["certificateContent"]))
    saved_id.write_text(made["id"])
    return made["id"]


def bundle_id(client, identifier):
    for item in client.list("bundleIds", identifier=identifier):
        if item["attributes"]["identifier"] == identifier:
            return item["id"]
    name = identifier.replace(".", " ")
    return client.create("bundleIds", {"identifier": identifier, "name": name, "platform": "IOS"})["id"]


def profile(client, identifier, certificate_id, usable, target):
    name = f"{PROFILE_PREFIX} {identifier}"
    for old in client.list("profiles", name=name):
        if old["attributes"]["name"] == name:
            client.call("DELETE", f"/v1/profiles/{old['id']}")
    made = client.create("profiles", {"name": name, "profileType": "IOS_APP_DEVELOPMENT"}, {
        "bundleId": {"data": link("bundleIds", bundle_id(client, identifier))},
        "certificates": {"data": [link("certificates", certificate_id)]},
        "devices": {"data": [link("devices", d["id"]) for d in usable]},
    })
    target.write_bytes(base64.b64decode(made["attributes"]["profileContent"]))


def main():
    os.umask(0o077)
    out = pathlib.Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    key_path = out / "api.p8"
    key_path.write_text(os.environ["ASC_PRIVATE_KEY"].strip() + "\n")
    client = Client(os.environ["ASC_KEY_ID"].strip(), os.environ["ASC_ISSUER_ID"].strip(), key_path)
    usable = devices(client)
    certificate_id = certificate(client, out)
    for identifier, file_name in zip(sys.argv[2::2], sys.argv[3::2]):
        profile(client, identifier, certificate_id, usable, out / file_name)
    key_path.unlink()
    print(f"Ready to sign for {len(usable)} registered iPhone(s).")


if __name__ == "__main__":
    main()

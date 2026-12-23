#!/usr/bin/env python3
"""App Store Connect steps around a TestFlight upload.

  appstore.py setup               registers the app's bundle IDs
  appstore.py team                prints the Apple team ID
  appstore.py testers <build>     waits for a build, then gives it to the account owner
  appstore.py status              prints what Apple says about each upload

Never revokes or creates certificates; Xcode signs with Apple's managed one.
"""
import base64
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

from private_key import normalize

API = os.environ.get("ASC_API_URL", "https://api.appstoreconnect.apple.com")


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
        self.key_id, self.issuer, self.key_path = key_id, issuer, key_path
        self.sign_in()

    def sign_in(self):
        now = int(time.time())
        head = b64url(json.dumps({"alg": "ES256", "kid": self.key_id, "typ": "JWT"}).encode())
        body = b64url(json.dumps({
            "iss": self.issuer, "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1",
        }).encode())
        signature = openssl("dgst", "-sha256", "-sign", str(self.key_path), data=f"{head}.{body}".encode())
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


APP_ID = "com.figureingitout.nuviocustom"
BUNDLES = {APP_ID: "Nuvio Custom", f"{APP_ID}.DownloadsWidgetExtension": "Nuvio Custom Downloads"}
GROUP = "Nuvio Custom"


def link(resource, item_id):
    return {"type": resource, "id": item_id}


def find_bundle(client, identifier):
    # Apple's filter also returns longer identifiers with the same start.
    return next((b for b in client.list("bundleIds", identifier=identifier)
                 if b["attributes"]["identifier"] == identifier), None)


def setup(client):
    for identifier, name in BUNDLES.items():
        if not find_bundle(client, identifier):
            client.create("bundleIds", {"identifier": identifier, "name": name, "platform": "IOS"})
        print(f"Registered {identifier}")


def find_app(client):
    app = next((a for a in client.list("apps", bundleId=APP_ID) if a["attributes"]["bundleId"] == APP_ID), None)
    if not app:
        sys.exit(f"No App Store Connect app uses {APP_ID} yet. Create it, then run this again.")
    return app


def team(client):
    find_app(client)
    bundle = find_bundle(client, APP_ID)
    if not bundle:
        sys.exit("Run the setup step first.")
    print(bundle["attributes"]["seedId"])


def testers(client, build_number):
    app = find_app(client)
    wait = float(os.environ.get("ASC_POLL_SECONDS", "30"))
    for _ in range(80):
        # A key's token lasts 15 minutes, so each wait uses a fresh one.
        client.sign_in()
        builds = client.list("builds", app=app["id"], version=build_number)
        state = builds[0]["attributes"]["processingState"] if builds else "PROCESSING"
        if state == "VALID":
            break
        # A build that fails Apple's checks never shows up in the list of builds.
        for upload in client.call("GET", f"/v1/apps/{app['id']}/buildUploads?limit=20")["data"]:
            a = upload["attributes"]
            if a["cfBundleVersion"] == build_number and a["state"]["state"] == "FAILED":
                reasons = "\n".join(e["description"] for e in a["state"]["errors"])
                sys.exit(f"Apple rejected build {build_number}:\n{reasons}")
        if state != "PROCESSING":
            sys.exit(f"Apple rejected build {build_number} ({state}). Check the email from App Store Connect.")
        time.sleep(wait)
    else:
        sys.exit("Apple is still processing the build.")

    group = next((g for g in client.list("betaGroups", app=app["id"]) if g["attributes"]["name"] == GROUP), None)
    if not group:
        group = client.create(
            "betaGroups",
            {"name": GROUP, "isInternalGroup": True, "hasAccessToAllBuilds": True},
            {"app": {"data": link("apps", app["id"])}},
        )
    owner = next((u for u in client.list("users") if "ACCOUNT_HOLDER" in u["attributes"]["roles"]), None)
    if not owner:
        sys.exit("The build is ready, but the account owner wasn't found. Add a tester in App Store Connect.")
    person = owner["attributes"]
    email = person["username"]
    if not client.list("betaTesters", email=email, betaGroups=group["id"]):
        client.create(
            "betaTesters",
            {"email": email, "firstName": person["firstName"], "lastName": person["lastName"]},
            {"betaGroups": {"data": [link("betaGroups", group["id"])]}},
        )
    print(f"Build {build_number} is available to the account owner in TestFlight.")


def status(client):
    app = find_app(client)
    for build in client.list("builds", app=app["id"]):
        a = build["attributes"]
        detail = client.call("GET", f"/v1/builds/{build['id']}/buildBetaDetail")["data"]["attributes"]
        print("Build", a["version"], a["processingState"], a["uploadedDate"],
              "encryption answer:", a["usesNonExemptEncryption"], "testing:", detail["internalBuildState"])
    for upload in client.call("GET", f"/v1/apps/{app['id']}/buildUploads?limit=20")["data"]:
        print("Upload", json.dumps(upload["attributes"]))


def main():
    command, *arguments = sys.argv[1:]
    os.umask(0o077)
    with tempfile.TemporaryDirectory() as folder:
        key_path = pathlib.Path(folder) / "api.p8"
        key = normalize(os.environ["ASC_PRIVATE_KEY"])
        if not key:
            sys.exit("ASC_PRIVATE_KEY isn't a valid App Store Connect key.")
        key_path.write_text(key)
        client = Client(os.environ["ASC_KEY_ID"].strip(), os.environ["ASC_ISSUER_ID"].strip(), key_path)
        {"setup": setup, "team": team, "testers": testers, "status": status}[command](client, *arguments)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Says which Apple key secrets are missing or malformed, never their values."""
import os
import re
import sys

from private_key import normalize

UUID = r"[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}"


def kind(value):
    if not value:
        return "missing"
    if normalize(value):
        return "a valid private key"
    if "PRIVATE KEY" in value:
        return "a damaged or incomplete private key"
    if re.fullmatch(UUID, value):
        return "an Issuer ID"
    if re.fullmatch(r"[A-Z0-9]{10}", value):
        return "a Key ID"
    if re.match(r"(gh[a-z]_|github_pat_)", value):
        return "a GitHub token"
    if re.match(r"https?://", value):
        return "a web address"
    if value.endswith(".p8"):
        return "the key's file name, not its contents"
    return "something else"


expected = {
    "ASC_KEY_ID": "a Key ID",
    "ASC_ISSUER_ID": "an Issuer ID",
    "ASC_PRIVATE_KEY": "a valid private key",
}
problems = False
for name, wanted in expected.items():
    found = kind(os.environ.get(name, "").strip())
    problems |= found != wanted
    print(f"{name}: {found}" + ("" if found == wanted else f" (needs {wanted})"))
if os.environ.get("SAVED_AS_VARIABLE") == "true":
    print("Custom_Nuvio is saved as a variable, which isn't hidden. Delete it and save it as a secret.")
sys.exit(1 if problems else 0)

#!/usr/bin/env python3
"""Repairs a pasted .p8 key that lost its line breaks or BEGIN/END lines.

As a command, writes the repaired ASC_PRIVATE_KEY to the given file.
"""
import base64
import binascii
import os
import re
import subprocess
import sys
import textwrap


def normalize(value):
    """Returns a valid P-256 private key in PEM form, or None."""
    body = re.sub(r"-----[^-]*-----|\\n|[\s\"']", "", value)
    try:
        base64.b64decode(body, validate=True)
    except (binascii.Error, ValueError):
        return None
    pem = "-----BEGIN PRIVATE KEY-----\n" + "\n".join(textwrap.wrap(body, 64)) + "\n-----END PRIVATE KEY-----\n"
    result = subprocess.run(["openssl", "pkey", "-noout", "-text"], input=pem, capture_output=True, text=True)
    return pem if "prime256v1" in result.stdout else None


if __name__ == "__main__":
    key = normalize(os.environ.get("ASC_PRIVATE_KEY", ""))
    if not key:
        sys.exit("ASC_PRIVATE_KEY isn't a valid App Store Connect key.")
    with open(os.open(sys.argv[1], os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as file:
        file.write(key)

#!/usr/bin/env python3
"""App Store signing for one CI run, through the App Store Connect API.

  asc_signing.py setup BUNDLE_ID OUT_DIR   makes a distribution certificate
      from a private key made on this runner (it never leaves the runner),
      and an App Store provisioning profile for BUNDLE_ID; writes
      OUT_DIR/cert.cer, OUT_DIR/profile.mobileprovision and OUT_DIR/state.json
  asc_signing.py cleanup OUT_DIR            deletes that profile and revokes
      that certificate, by the ids in state.json only, so nothing else in the
      Apple account is ever touched

Why: the team has no registered iPhone, so Xcode's automatic signing can't
make the development profile it wants at archive time, and an unsigned
archive leaves Google's ad frameworks unsigned for the upload. A real
App Store certificate per run avoids both. Revoking it afterwards doesn't
affect builds already uploaded (Apple re-signs those).

Needs KEY_PATH, KEY_ID, ISSUER_ID in the environment, and openssl.
"""
import base64
import json
import os
import subprocess
import sys
import time

import jwt  # PyJWT
import requests

API = "https://api.appstoreconnect.apple.com/v1"


def token():
    key = open(os.environ["KEY_PATH"]).read()
    now = int(time.time())
    return jwt.encode(
        {"iss": os.environ["ISSUER_ID"], "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"},
        key,
        algorithm="ES256",
        headers={"kid": os.environ["KEY_ID"], "typ": "JWT"},
    )


def call(method, path, body=None, ok=(200, 201, 204)):
    r = requests.request(
        method,
        API + path,
        headers={"Authorization": f"Bearer {token()}", "Content-Type": "application/json"},
        data=json.dumps(body) if body is not None else None,
        timeout=60,
    )
    if r.status_code not in ok:
        # Apple's error text only: never the request, which holds the JWT.
        try:
            errs = [e.get("detail") or e.get("title") for e in r.json().get("errors", [])]
        except ValueError:
            errs = [r.text[:300]]
        raise SystemExit(f"App Store Connect said {r.status_code} to {method} {path}: {errs}")
    return r.json() if r.content else {}


def setup(bundle, out):
    os.makedirs(out, exist_ok=True)
    key, csr = os.path.join(out, "dist.key"), os.path.join(out, "dist.csr")
    subprocess.run(["openssl", "genrsa", "-out", key, "2048"], check=True, capture_output=True)
    os.chmod(key, 0o600)
    subprocess.run(
        ["openssl", "req", "-new", "-key", key, "-out", csr, "-subj", "/CN=GitHub build robot/O=Widdle Studios"],
        check=True,
        capture_output=True,
    )
    state = {}
    state_path = os.path.join(out, "state.json")
    try:
        cert = call(
            "POST",
            "/certificates",
            {"data": {"type": "certificates", "attributes": {"certificateType": "DISTRIBUTION", "csrContent": open(csr).read()}}},
        )["data"]
        state["certificate"] = cert["id"]
        json.dump(state, open(state_path, "w"))
        open(os.path.join(out, "cert.cer"), "wb").write(base64.b64decode(cert["attributes"]["certificateContent"]))

        found = call("GET", f"/bundleIds?filter[identifier]={bundle}&filter[platform]=IOS&limit=5")["data"]
        match = [b for b in found if b["attributes"]["identifier"] == bundle]
        if not match:
            raise SystemExit(f"No registered app id {bundle} in this Apple account")
        name = f"CI App Store {bundle} {os.environ.get('GITHUB_RUN_ID', int(time.time()))}"
        prof = call(
            "POST",
            "/profiles",
            {
                "data": {
                    "type": "profiles",
                    "attributes": {"name": name, "profileType": "IOS_APP_STORE"},
                    "relationships": {
                        "bundleId": {"data": {"type": "bundleIds", "id": match[0]["id"]}},
                        "certificates": {"data": [{"type": "certificates", "id": cert["id"]}]},
                    },
                }
            },
        )["data"]
        state["profile"] = prof["id"]
        state["profile_name"] = name
        state["profile_uuid"] = prof["attributes"]["uuid"]
        json.dump(state, open(state_path, "w"))
        open(os.path.join(out, "profile.mobileprovision"), "wb").write(
            base64.b64decode(prof["attributes"]["profileContent"])
        )
    except BaseException:
        json.dump(state, open(state_path, "w"))
        raise
    print(f"Made certificate {state['certificate']} and profile '{name}' for {bundle}")


def cleanup(out):
    state_path = os.path.join(out, "state.json")
    if not os.path.exists(state_path):
        print("Nothing was made, nothing to clean up")
        return
    state = json.load(open(state_path))
    if state.get("profile"):
        call("DELETE", f"/profiles/{state['profile']}", ok=(204, 404))
        print(f"Deleted profile {state['profile']}")
    if state.get("certificate"):
        call("DELETE", f"/certificates/{state['certificate']}", ok=(204, 404))
        print(f"Revoked certificate {state['certificate']}")


if __name__ == "__main__":
    if sys.argv[1:2] == ["setup"] and len(sys.argv) == 4:
        setup(sys.argv[2], sys.argv[3])
    elif sys.argv[1:2] == ["cleanup"] and len(sys.argv) == 3:
        cleanup(sys.argv[2])
    else:
        raise SystemExit(__doc__)

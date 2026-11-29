#!/usr/bin/env python3
"""Uploads an .aab to a Google Play track and rolls it out (stdlib + openssl).

  tool/play_upload.py <file.aab> [--track internal] [--name "0.31.0 (39)"]
                      [--notes "Was ist neu"]

Credentials: ~/Keys/XCSki_Coach/play-service-account.json (service account
xcski-play-upload, Play Console permission "Apps in Test-Tracks
veröffentlichen" for XC Ski Coach only), or $PLAY_SERVICE_ACCOUNT.
"""
import argparse
import base64
import json
import os
import subprocess
import tempfile
import time
import urllib.parse
import urllib.request

PACKAGE = "at.skybase.xc_ski_coach"
API = "https://androidpublisher.googleapis.com/androidpublisher/v3/applications/" + PACKAGE
UPLOAD = "https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications/" + PACKAGE
KEY = os.environ.get(
    "PLAY_SERVICE_ACCOUNT",
    os.path.expanduser("~/Keys/XCSki_Coach/play-service-account.json"),
)


def b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def access_token() -> str:
    sa = json.load(open(KEY))
    now = int(time.time())
    header = b64(json.dumps({"alg": "RS256", "typ": "JWT"}).encode())
    claims = b64(json.dumps({
        "iss": sa["client_email"],
        "scope": "https://www.googleapis.com/auth/androidpublisher",
        "aud": sa["token_uri"],
        "iat": now,
        "exp": now + 3600,
    }).encode())
    unsigned = f"{header}.{claims}".encode()
    with tempfile.NamedTemporaryFile("w", delete=False) as f:
        f.write(sa["private_key"])
        pem = f.name
    try:
        os.chmod(pem, 0o600)
        sig = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", pem],
            input=unsigned, capture_output=True, check=True,
        ).stdout
    finally:
        os.unlink(pem)
    body = urllib.parse.urlencode({
        "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
        "assertion": f"{unsigned.decode()}.{b64(sig)}",
    }).encode()
    with urllib.request.urlopen(sa["token_uri"], body) as r:
        return json.load(r)["access_token"]


def call(token, method, url, body=None, data=None, ctype="application/json"):
    if body is not None:
        data = json.dumps(body).encode()
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Authorization", f"Bearer {token}")
    if data is not None:
        req.add_header("Content-Type", ctype)
    try:
        with urllib.request.urlopen(req, timeout=600) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        raise SystemExit(f"{method} {url} -> {e.code}: {e.read().decode()}")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("aab")
    p.add_argument("--track", default="internal")
    p.add_argument("--name")
    p.add_argument("--notes")
    a = p.parse_args()

    token = access_token()
    edit = call(token, "POST", f"{API}/edits", {})["id"]
    bundle = call(
        token, "POST", f"{UPLOAD}/edits/{edit}/bundles?uploadType=media",
        data=open(a.aab, "rb").read(), ctype="application/octet-stream",
    )
    code = bundle["versionCode"]
    release = {"versionCodes": [str(code)], "status": "completed"}
    if a.name:
        release["name"] = a.name
    if a.notes:
        release["releaseNotes"] = [{"language": "de-DE", "text": a.notes}]
    call(token, "PUT", f"{API}/edits/{edit}/tracks/{a.track}",
         {"track": a.track, "releases": [release]})
    call(token, "POST", f"{API}/edits/{edit}:commit")
    print(f"versionCode {code} ist im Track '{a.track}' veröffentlicht.")


if __name__ == "__main__":
    main()

#!/usr/bin/env bash
# Mint a GitHub App installation token for pushing to 17-of-12/wavetheorem.
#
# Facts (from ~/projects/fleet-filter/gh.md, verified against api.github.com):
#   App Pragma-17of12, App ID 5922290, installation 185802080, org 17-of-12,
#   installation scope = all repositories, permissions include contents:write and workflows:write.
#   Private key: [user-home]/.config/fleet-filter/pragma-17of12.pem (0600, PKCS#1).
#
# The token is printed to stdout ONLY. Do not echo it into a shell variable that a wrapper
# might log, and do not put it in a URL on a command line (it shows up in ps and in shell history).
# Use it through a credential helper that reads the environment:
#
#   GH_TOKEN=$(scripts/mint-gh-token.sh) \
#     git -c credential.helper='!f() { echo username=x-access-token; echo "password=$GH_TOKEN"; }; f' \
#     push origin public:main
#
# Tokens are valid for one hour. The App cannot rotate its own key: only the app settings page can,
# and doing so invalidates every token in flight.
set -euo pipefail
KEY="${GH_APP_KEY:-[user-home]/.config/fleet-filter/pragma-17of12.pem}"
APP_ID="${GH_APP_ID:-5922290}"
INSTALL="${GH_INSTALL_ID:-185802080}"

[ -r "$KEY" ] || { echo "mint-gh-token: no readable key at $KEY" >&2; exit 1; }

exec python3 - "$KEY" "$APP_ID" "$INSTALL" <<'PY'
import base64, json, subprocess, sys, time, urllib.request

key, app_id, install = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])

def b64(b):
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()

now = int(time.time())
header = b64(json.dumps({"alg": "RS256", "typ": "JWT"}, separators=(",", ":")).encode())
payload = b64(json.dumps({"iat": now - 60, "exp": now + 540, "iss": app_id},
                         separators=(",", ":")).encode())
signing_input = f"{header}.{payload}".encode()

# dgst -sha256 -sign works for both PKCS#1 and PKCS#8 keys; `openssl rsa -sign` does not exist
# in OpenSSL 3, which is the trap that cost the first attempt here.
signed = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key],
                        input=signing_input, capture_output=True)
if signed.returncode != 0:
    sys.exit("mint-gh-token: openssl failed: " + signed.stderr.decode()[:300])

jwt = f"{header}.{payload}.{b64(signed.stdout)}"
req = urllib.request.Request(
    f"https://api.github.com/app/installations/{install}/access_tokens",
    data=b"{}", method="POST",
    headers={"Authorization": f"Bearer {jwt}",
             "Accept": "application/vnd.github+json",
             "User-Agent": "wavetheorem-publish"})
try:
    with urllib.request.urlopen(req, timeout=30) as r:
        print(json.load(r)["token"])
except Exception as exc:                                   # noqa: BLE001
    sys.exit(f"mint-gh-token: token request failed: {exc}")
PY

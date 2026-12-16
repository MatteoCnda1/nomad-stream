"""Enregistre sur le compte développeur les appareils de APPLE_DEVICES ("Nom=UDID;Nom=UDID"),
s'ils n'y sont pas : la signature automatique exige au moins un appareil (profil de développement)."""
import json, os, time, urllib.parse, urllib.request
import jwt  # PyJWT

token = jwt.encode(
    {"iss": os.environ["ISSUER"], "iat": int(time.time()), "exp": int(time.time()) + 600, "aud": "appstoreconnect-v1"},
    open(os.environ["KEY_PATH"]).read(), algorithm="ES256", headers={"kid": os.environ["KEY_ID"]},
)

def call(method, path, body=None):
    req = urllib.request.Request("https://api.appstoreconnect.apple.com" + path, method=method,
                                 data=json.dumps(body).encode() if body else None,
                                 headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"})
    with urllib.request.urlopen(req) as r:
        return json.load(r)

for entry in filter(None, os.environ.get("DEVICES", "").split(";")):
    name, udid = (x.strip() for x in entry.split("=", 1))
    if call("GET", "/v1/devices?" + urllib.parse.urlencode({"filter[udid]": udid}))["data"]:
        print(f"{name} : déjà enregistré")
        continue
    call("POST", "/v1/devices", {"data": {"type": "devices", "attributes": {"name": name, "udid": udid, "platform": "IOS"}}})
    print(f"{name} : enregistré")

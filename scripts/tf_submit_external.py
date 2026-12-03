#!/usr/bin/env python3
"""Farvater iOS 2.0 (92+, notes for 96): wait VALID -> export compliance -> What to Test -> RU cohort group -> Beta App Review."""
import sys, time
sys.path.insert(0, "/path/redacted")
from asc_meta import call

KID = "LUKM9ZFYP5"
APP = "6819430252"
VER = sys.argv[1] if len(sys.argv) > 1 else "92"
DRY = "--dry" in sys.argv
NOTES = {
    "ru": 'Главный экран стал проще. На нём остались компас, состояние и карточка с кодом и остатком трафика. Остальное мы убрали в меню ⋮: там пути, Фарватер, проверка сайтов, сайты мимо VPN, автоподключение, трафик, код, ключ, подписка и журнал. Откройте каждый пункт и вернитесь кнопкой «Назад», а потом свайпом от левого края. И подключитесь с главного экрана, как обычно.',
    "en-US": 'The home screen is simpler now. It keeps the compass, the connection state and the card with your code and remaining traffic. Everything else moved to the ⋮ menu: paths, Fairway, site check, sites outside VPN, auto-connect, traffic, code, key, subscription and the log. Open each item and go back with the Back button, then with a swipe from the left edge. And connect from the home screen as usual.',
}

def build():
    st, b = call("GET", f"/v1/builds?filter[app]={APP}&filter[version]={VER}&include=preReleaseVersion&limit=5", KID)
    for d in b.get("data", []):
        return d
    return None

for i in range(90):
    d = build()
    s = d["attributes"]["processingState"] if d else "NOT_FOUND"
    print(time.strftime("%H:%M:%S"), "build", VER, s, flush=True)
    if s == "VALID":
        break
    if s in ("FAILED", "INVALID"):
        sys.exit(1)
    time.sleep(30)
else:
    sys.exit("timeout")
bid = d["id"]
if not DRY and d["attributes"].get("usesNonExemptEncryption") is None:
    st, _ = call("PATCH", f"/v1/builds/{bid}", KID,
                 {"data": {"type": "builds", "id": bid, "attributes": {"usesNonExemptEncryption": False}}})
    print("export compliance false", st)

st, loc = call("GET", f"/v1/builds/{bid}/betaBuildLocalizations", KID)
have = {x["attributes"]["locale"]: x["id"] for x in loc.get("data", [])}
for lc, txt in NOTES.items():
    if DRY:
        print("dry whatsNew", lc); continue
    if lc in have:
        st, _ = call("PATCH", f"/v1/betaBuildLocalizations/{have[lc]}", KID,
                     {"data": {"type": "betaBuildLocalizations", "id": have[lc], "attributes": {"whatsNew": txt}}})
    else:
        st, _ = call("POST", "/v1/betaBuildLocalizations", KID,
                     {"data": {"type": "betaBuildLocalizations", "attributes": {"locale": lc, "whatsNew": txt},
                               "relationships": {"build": {"data": {"type": "builds", "id": bid}}}}})
    print("whatsNew", lc, st)

st, g = call("GET", f"/v1/apps/{APP}/betaGroups?limit=50", KID)
ext = [x for x in g["data"] if not x["attributes"].get("isInternalGroup")]
for x in g["data"]:
    print("group", x["attributes"]["name"], "internal" if x["attributes"].get("isInternalGroup") else "external", x["id"][:8])
grp = [x for x in ext if x["attributes"]["name"].lower().startswith("ru")]
if not grp:
    sys.exit("RU group not found")
gid = grp[0]["id"]
if not DRY:
    st, r = call("POST", f"/v1/betaGroups/{gid}/relationships/builds", KID, {"data": [{"type": "builds", "id": bid}]})
    print("add to group", st, r if st >= 300 else "")
    st, r = call("POST", "/v1/betaAppReviewSubmissions", KID,
                 {"data": {"type": "betaAppReviewSubmissions",
                           "relationships": {"build": {"data": {"type": "builds", "id": bid}}}}})
    print("beta review submit", st, r.get("data", {}).get("attributes") if st < 300 else r)
st, r = call("GET", f"/v1/builds/{bid}/buildBetaDetail", KID)
print("betaDetail", r.get("data", {}).get("attributes"))

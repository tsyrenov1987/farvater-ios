#!/usr/bin/env python3
"""Farvater iOS 2.0 (92+, notes for 102): wait VALID -> export compliance -> What to Test -> RU cohort group -> Beta App Review.
--no-submit stops after What to Test: no group, no Beta App Review."""
import sys, time
sys.path.insert(0, "/path/redacted")
from asc_meta import call

KID = "LUKM9ZFYP5"
APP = "6819430252"
VER = sys.argv[1] if len(sys.argv) > 1 else "92"
DRY = "--dry" in sys.argv
NOSUB = "--no-submit" in sys.argv
NOTES = {
    "ru": 'Подключение на мобильном интернете в зоне белых списков стало быстрее. Раньше, если один из входов в сеть молчал, приложение ждало его до победного, и VPN включался долго или не включался вовсе. Теперь оно пробует соседние входы через полторы секунды и поднимается за пару секунд. Что проверить. На мобильном интернете, особенно там, где пускают только по белому списку, выключите и снова включите VPN несколько раз, откройте сайты и видео. Если подключение стало дольше, чем на прошлой сборке, или связь пропадает, напишите нам в поддержку.',
    "en-US": 'Connecting on mobile internet in whitelist zones is faster now. Before, if one of the network entries stayed silent, the app kept waiting for it, and the VPN took a long time to turn on or never did. Now it tries the next entries after a second and a half and comes up in a couple of seconds. What to test: on mobile internet, especially where only allow-listed sites get through, turn the VPN off and on a few times, open sites and video. If connecting takes longer than on the previous build, or the connection drops, let us know through support.',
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

if NOSUB:
    st, r = call("GET", f"/v1/builds/{bid}/buildBetaDetail", KID)
    sys.exit(print("no-submit; betaDetail", r.get("data", {}).get("attributes")))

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

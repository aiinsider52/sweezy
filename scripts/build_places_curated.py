"""Builds places_curated_{ch,de,at}.json from places_curated_source.json: shops, cafés, second-hand
shops, sights and doctors in Switzerland, Germany and Austria, each checked on the page in `source`.

Swiss coordinates come from the federal address register (geo.admin.ch), German and Austrian ones from
OpenStreetMap; the German Mix Markt stores carry the point the chain publishes itself, compared with
OpenStreetMap. A place that is already in the app is skipped, so nothing shows up twice. Re-run after
editing the source; do not hand-edit the output:

    python3 -I scripts/build_places_curated.py sweezy/sweezy/Resources/AppContent/seeds
"""
import json, math, pathlib, re, sys, unicodedata, uuid

NS = uuid.UUID("6f1c2b1e-9a57-4d3e-8c11-5a0a7a3c2e01")
SEEDS = pathlib.Path(sys.argv[1])
SOURCE = pathlib.Path(__file__).with_name("places_curated_source.json")
EXISTING = {
    "CH": ["places.json", "places_extra.json", "places_osm_ch.json", "places_ukrainian_ch.json"],
    "DE": ["places-DE.json", "places_ukrainian_de.json"],
    "AT": ["places-AT.json", "places_ukrainian_at.json"],
}


def words(name):
    plain = unicodedata.normalize("NFKD", name.lower())
    return {w for w in re.findall(r"\w{4,}", "".join(c for c in plain if not unicodedata.combining(c)))}


def metres(a, b):
    dy = (a["latitude"] - b["latitude"]) * 111_320
    dx = (a["longitude"] - b["longitude"]) * 111_320 * math.cos(math.radians(a["latitude"]))
    return math.hypot(dx, dy)


def time(text):
    hour, minute = map(int, text.split(":"))
    return {"hour": hour, "minute": minute}


def place(e):
    result = {
        "id": str(uuid.uuid5(NS, e["key"])),
        "name": e["name"], "type": e["type"], "category": e["category"],
        "description": e["uk"], "descriptions": {"uk": e["uk"], "en": e["en"], "de": e["de"]},
        "address": {"street": e["street"], "houseNumber": e["number"], "postalCode": e["zip"], "city": e["city"],
                    "canton": e["region"] if e["country"] == "CH" else "ZH"},
        "coordinate": {"latitude": e["lat"], "longitude": e["lon"]},
        "countryCode": e["country"], "subdivisionCode": e["region"],
        "openingHours": [{"weekday": d, "openTime": time(a), "closeTime": time(b), "isClosed": False} for d, a, b in e["hours"]],
        "languages": e["languages"], "services": [], "isAccessible": False, "reviewCount": 0,
        "source": e["source"], "verifiedAt": f"{e['checked']}T00:00:00Z",
    }
    if e["country"] == "CH":
        result["canton"] = e["region"]
    if e["ukrainian"]:
        result["audience"] = "ukrainian"
    if e["website"]:
        result["website"] = e["website"]
    if e.get("phone"):
        result["phoneNumber"] = e["phone"]
    if e["closed"]:
        result["closedPeriods"] = [{"from": a, "to": b} for a, b in e["closed"]]
    return result


entries = [place(e) for e in json.loads(SOURCE.read_text())]
for country, files in EXISTING.items():
    known = [p for f in files for p in json.loads((SEEDS / f).read_text())]
    kept = []
    for p in (p for p in entries if p["countryCode"] == country):
        twin = next((k for k in known + kept if metres(k["coordinate"], p["coordinate"]) < 80
                     and words(k["name"]) & words(p["name"])), None)
        if twin:
            print(f"skipped, already there: {p['name']}, {p['address']['city']} = {twin['name']}")
        else:
            kept.append(p)
    path = SEEDS / f"places_curated_{country.lower()}.json"
    path.write_text(json.dumps(kept, ensure_ascii=False, indent=1) + "\n")
    print(f"wrote {len(kept)} places to {path}")

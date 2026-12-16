"""Merge /tb share submissions into the community vendor database.

Sources (any mix):
  --issues            open GitHub issues labelled "vendor-data" (needs the gh CLI); merged issues
                      are listed so they can be closed
  --file PATH         a text file with one or more pasted shares (starting with TBV1, or packed
                      /tb export strings starting with TBX1)
  --d1                pending submissions from tradebook.cc/contribute/ (Cloudflare D1, through its
                      REST API). Needs TB_D1_ACCOUNT_ID, TB_D1_DATABASE_ID and TB_D1_TOKEN (a token
                      with D1 Edit) in the repo's .env file (git-ignored) or the environment.
                      Website submissions are anonymous, so a vendor or trainer from them is only
                      merged once a second source reports it too: another submission, or a share
                      from another source in the same run (--file, --issues). The rest wait; a
                      submission is marked merged when nothing in it is waiting any more.
Stored databases: docs/research/community_vendors.json and community_trainers.json (in git).
Generated: Tradebook/Data/CommunityVendors.lua and CommunityTrainers.lua (what the addon loads).

Confirmations (C and CT lines): a player's scan still matched the shipped data, so only the
date is sent; it moves the NPC's "last seen" date forward and counts as a report.

Trainers (T and S lines): a trainer's name, profession and location come from its newest
report (except the name: see below); each service (recipe or rank) keeps its newest fields, with the highest cost reported
(the price before reputation discounts).

Merge rules, per vendor and item:
  - a vendor's location comes from its newest report; its name is kept once known (players
    with a non-English game client report translated names: fix a name by hand);
  - an item's stock and token cost come from its newest report;
  - the gold price is the highest price reported (players with a reputation discount report less;
    the highest is the price before discounts);
  - items aren't removed when a later report lacks them (limited stock can be sold out), but each
    keeps the date it was last seen.
Every field is checked (numbers in range, names without markup); bad lines are skipped.

    python -I scripts/merge_vendor_shares.py --issues
    python -I scripts/merge_vendor_shares.py --file shares.txt
"""
import argparse, json, os, re, subprocess, sys, urllib.request, zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DB = os.path.join(ROOT, "docs", "research", "community_vendors.json")
OUT = os.path.join(ROOT, "Tradebook", "Data", "CommunityVendors.lua")
TDB = os.path.join(ROOT, "docs", "research", "community_trainers.json")
TOUT = os.path.join(ROOT, "Tradebook", "Data", "CommunityTrainers.lua")
SERVICE_OK = re.compile(r"^[^\x00-\x1f|~\\\"]{0,80}$")

NAME_OK = re.compile(r"^[^\x00-\x1f|~\\\"]{1,64}$")
COST_OK = re.compile(r"^((currency|item):\d{1,7}:\d{1,7};?)+$")

# Trainer services are keyed by their name, and players on other-language clients share translated
# names ("Leinengürtel" for Linen Belt), which would list every service twice. A service is kept
# only when its name is an English recipe or item name from the game data, or a rank
# ("Journeyman Tailoring", "Expert Cook").
GAME_DATA = os.path.join(ROOT, "docs", "research", "site_game_data.json")
RANK = re.compile(r"^(Apprentice|Journeyman|Expert|Artisan|Master) [A-Z][A-Za-z ]+$")
_english = None


def english_service(name):
    global _english
    if _english is None:
        g = json.load(open(GAME_DATA, encoding="utf-8"))
        _english = {r[0] for r in g.get("recipes", {}).values() if r and r[0]}
        for part in ("items", "extra"):
            _english.update(r[0] for r in g.get(part, {}).values() if r and r[0])
    return name in _english or bool(RANK.match(name))


B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
MAX_TEXT = 2_000_000


def unpack(packed):
    """The share text in an /tb export string (TBX1, see Tradebook/Core/Share.lua), or None."""
    s = re.sub(r"\s+", "", packed)
    m = re.match(r"^TBX1\.([0-9a-fA-F]{8})\.([A-Za-z0-9+/]*)$", s)
    if not m:
        return None
    entries, out, prev, next_code = {}, bytearray(), None, 256
    acc = nbits = count = 0
    for ch in m.group(2):
        acc = (acc << 6) | B64.index(ch)
        nbits += 6
        w = min(16, (256 + count).bit_length())
        if nbits < w:
            continue
        nbits -= w
        code = acc >> nbits
        acc &= (1 << nbits) - 1
        count += 1
        if code < 256:
            entry = bytes([code])
        elif code in entries:
            entry = entries[code]
        elif prev is not None and code == next_code:
            entry = prev + prev[:1]
        else:
            return None
        if prev is not None and next_code <= 65535:
            entries[next_code] = prev + entry[:1]
            next_code += 1
        out += entry
        if len(out) > MAX_TEXT:
            return None
        prev = entry
    if "%08x" % zlib.adler32(bytes(out)) != m.group(1).lower():
        return None
    return out.decode("utf-8", errors="replace")


def shares_in(text):
    """The share texts in a paste: plain TBV1 shares and packed TBX1 strings, in order."""
    out = []
    for part in re.split(r"(?=TBX1\.)", text):
        if part.startswith("TBX1."):
            # The string ends where the paste's other words start: drop trailing words until it reads.
            head = re.match(r"TBX1\.[0-9a-fA-F]{8}\.[A-Za-z0-9+/\s]*", part).group(0)
            words = list(re.finditer(r"\S+", head))
            got = None
            for end in range(len(words), max(0, len(words) - 20), -1):
                got = unpack("".join(w.group(0) for w in words[:end]))
                if got is not None:
                    rest = part[words[end - 1].end():]
                    break
            if got is None:
                print("  skipped a damaged TBX1 string", file=sys.stderr)
                continue
            part = got + "\n" + rest
        out += [c for c in re.split(r"(?=TBV1~)", part) if c.startswith("TBV1~")]
    return out


def load_env():
    """KEY=value lines from the repo's .env (git-ignored), under what's already in the environment."""
    path = os.path.join(ROOT, ".env")
    env = {}
    if os.path.exists(path):
        for line in open(path, encoding="utf-8"):
            k, sep, v = line.strip().partition("=")
            if sep and not k.startswith("#"):
                env[k.strip()] = v.strip().strip("'\"")
    env.update({k: v for k, v in os.environ.items() if k.startswith("TB_D1_")})
    return env


class D1:
    """The contribute page's D1 database, through Cloudflare's REST API."""

    def __init__(self):
        env = load_env()
        missing = [k for k in ("TB_D1_ACCOUNT_ID", "TB_D1_DATABASE_ID", "TB_D1_TOKEN") if not env.get(k)]
        if missing:
            sys.exit("--d1 needs %s in .env (see site/DEPLOY.md)" % ", ".join(missing))
        self.url = "https://api.cloudflare.com/client/v4/accounts/%s/d1/database/%s/query" % (
            env["TB_D1_ACCOUNT_ID"], env["TB_D1_DATABASE_ID"])
        self.token = env["TB_D1_TOKEN"]

    def query(self, sql, params=()):
        req = urllib.request.Request(self.url, data=json.dumps({"sql": sql, "params": list(params)}).encode(),
                                     headers={"Authorization": "Bearer " + self.token,
                                              "Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=30) as res:
            out = json.load(res)
        if not out.get("success"):
            sys.exit("D1 error: %s" % out.get("errors"))
        return out["result"][0].get("results", [])


def parse(text):
    """Vendors and trainers from share text: ({ npc: { name, loc, seenAt, items } },
    { npc: { name, skill, loc, seenAt, services: { key: fields } } })."""
    vendors, cur, ok = {}, None, False
    trainers, tcur = {}, None
    confirmed = []
    for raw in text.splitlines():
        line = raw.strip().strip("`")
        f = line.split("~")
        if f[0] == "TBV1":
            ok = True
        elif f[0] == "V" and len(f) >= 7 and f[1].isdigit():
            npc = int(f[1])
            name = f[2].strip()
            if not (0 < npc < 10_000_000 and NAME_OK.match(name)):
                cur = None
                continue
            loc = None
            try:
                m, x, y = int(f[3]), float(f[4]), float(f[5])
                if 0 < m < 100_000 and 0 <= x <= 100 and 0 <= y <= 100:
                    loc = {"m": m, "x": round(x, 1), "y": round(y, 1)}
            except ValueError:
                pass
            seen = int(f[6]) if f[6].isdigit() else 0
            cur = vendors.setdefault(npc, {"name": name, "loc": loc, "seenAt": seen, "items": {}})
        elif f[0] in ("C", "CT") and len(f) >= 3 and f[1].isdigit():
            cur, tcur = None, None
            if 0 < int(f[1]) < 10_000_000 and f[2].isdigit():
                confirmed.append(("vendor" if f[0] == "C" else "trainer", int(f[1]), int(f[2])))
        elif f[0] == "T" and len(f) >= 8 and f[1].isdigit():
            npc, name = int(f[1]), f[2].strip()
            cur = None
            if not (0 < npc < 10_000_000 and NAME_OK.match(name)):
                tcur = None
                continue
            loc = None
            try:
                m, x, y = int(f[4]), float(f[5]), float(f[6])
                if 0 < m < 100_000 and 0 <= x <= 100 and 0 <= y <= 100:
                    loc = {"m": m, "x": round(x, 1), "y": round(y, 1)}
            except ValueError:
                pass
            tcur = trainers.setdefault(npc, {"name": name, "skill": int(f[3]) if f[3].isdigit() else None,
                                             "loc": loc, "seenAt": int(f[7]) if f[7].isdigit() else 0, "services": {}})
        elif f[0] == "S" and tcur is not None and len(f) >= 7:
            fields = [x.strip() for x in f[1:8]]
            while len(fields) < 7:
                fields.append("")
            if not all(SERVICE_OK.match(x) for x in fields):
                continue
            if fields[5] and not fields[5].isdigit():
                continue
            tcur["services"][fields[0] + "|" + fields[1]] = fields
        elif f[0] == "I" and cur is not None and len(f) >= 5 and f[1].isdigit():
            item = int(f[1])
            if not 0 < item < 10_000_000:
                continue
            p = int(f[2]) if f[2].isdigit() and 0 < int(f[2]) < 100_000_000 else None
            s = int(f[3]) if re.match(r"^-?\d+$", f[3]) and -1 <= int(f[3]) < 100_000 else -1
            c = f[4].strip() if COST_OK.match(f[4].strip()) else None
            q = int(f[5]) if len(f) > 5 and f[5].isdigit() and 1 < int(f[5]) <= 1000 else None
            cur["items"][item] = {"p": p, "s": s, "c": c, "seenAt": cur["seenAt"]}
            if q:
                cur["items"][item]["q"] = q  # the price is for this many (a vendor stack)
    return (vendors, trainers, confirmed) if ok else ({}, {}, [])


def merge(db, vendors):
    added = 0
    for npc, v in vendors.items():
        key = str(npc)
        old = db.setdefault(key, {"name": v["name"], "loc": v["loc"], "seenAt": 0, "reports": 0, "items": {}})
        old["reports"] = old.get("reports", 0) + 1
        if v["seenAt"] >= old.get("seenAt", 0):
            old["loc"] = v["loc"] or old.get("loc")
            old["seenAt"] = v["seenAt"]
        for item, it in v["items"].items():
            ik = str(item)
            o = old["items"].get(ik)
            if not o:
                old["items"][ik] = it
                added += 1
                continue
            if it["p"] and (not o.get("p") or it["p"] > o["p"]):
                o["p"] = it["p"]
            if it.get("q"):
                o["q"] = it["q"]
            if it["seenAt"] >= o.get("seenAt", 0):
                o["s"], o["c"], o["seenAt"] = it["s"], it["c"] or o.get("c"), it["seenAt"]
    return added


def apply_confirmations(db, tdb, confirmed):
    """Move the last-seen date of NPCs a player confirmed unchanged. Unknown NPCs are ignored."""
    n = 0
    for kind, npc, seen in confirmed:
        target = (db if kind == "vendor" else tdb).get(str(npc))
        if target is None:
            continue
        target["reports"] = target.get("reports", 0) + 1
        target["confirmations"] = target.get("confirmations", 0) + 1
        if seen > target.get("seenAt", 0):
            target["seenAt"] = seen
        n += 1
    return n


SKIPPED = set()  # translated service names left out (reported once)


def drop_translated(tdb):
    """Remove services already in the database whose name isn't English (see english_service)."""
    n = 0
    for t in tdb.values():
        for skey in [k for k, f in t.get("services", {}).items() if not english_service(f[0])]:
            SKIPPED.add(t["services"].pop(skey)[0])
            n += 1
    return n


def merge_trainers(db, trainers):
    added = 0
    for npc, t in trainers.items():
        key = str(npc)
        old = db.setdefault(key, {"name": t["name"], "skill": t["skill"], "loc": t["loc"], "seenAt": 0,
                                  "reports": 0, "services": {}})
        old["reports"] = old.get("reports", 0) + 1
        if t["seenAt"] >= old.get("seenAt", 0):
            old["skill"] = t["skill"] or old.get("skill")
            old["loc"] = t["loc"] or old.get("loc")
            old["seenAt"] = t["seenAt"]
        for skey, fields in t["services"].items():
            if not english_service(fields[0]):
                SKIPPED.add(fields[0])
                continue
            o = old["services"].get(skey)
            if not o:
                old["services"][skey] = fields
                added += 1
                continue
            cost = max(int(fields[5] or 0), int(o[5] or 0))
            if t["seenAt"] >= old.get("seenAt", 0):
                o[:] = fields
            o[5] = str(cost) if cost else o[5]
    return added


def write_trainers_lua(db):
    out = [
        "-- Data/CommunityTrainers.lua",
        "-- PURE. GENERATED by scripts/merge_vendor_shares.py from docs/research/community_trainers.json",
        "-- (trainer windows players shared with /tb share). Do not hand-edit.",
        "--",
        "-- [npcID] = { name, skill = skillLineID, loc = { m = uiMapID, x, y }, seenAt,",
        "-- services = { \"name|subText|type|level|skill req|cost|prof\" } } (as Core/Trainers.lua saves them)",
        "",
        "local _, ns = ...",
        "",
        "ns.CommunityTrainers = {",
    ]
    for key in sorted(db, key=int):
        t = db[key]
        loc = t.get("loc")
        locs = "loc={m=%d,x=%s,y=%s}," % (loc["m"], loc["x"], loc["y"]) if loc else ""
        services = ",".join(lua_str("|".join(f)) for _, f in sorted(t["services"].items()))
        out.append("[%s]={name=%s,skill=%s,%sseenAt=%d,services={%s}}," % (
            key, lua_str(t["name"]), t.get("skill") or "nil", locs, t.get("seenAt", 0), services))
    out += ["}", ""]
    open(TOUT, "w", encoding="utf-8", newline="\n").write("\n".join(out))


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def write_lua(db):
    out = [
        "-- Data/CommunityVendors.lua",
        "-- PURE. GENERATED by scripts/merge_vendor_shares.py from docs/research/community_vendors.json",
        "-- (vendor scans players shared with /tb share). Do not hand-edit.",
        "--",
        "-- [npcID] = { name, loc = { m = uiMapID, x, y }, seenAt, items = { [itemID] = { p = gold price",
        "-- (highest reported, i.e. before reputation discounts; for the whole stack), s = stock (-1 unlimited),",
        "-- c = token cost, q = how many one purchase gives (when more than 1 and a window reported it) } } }",
        "",
        "local _, ns = ...",
        "",
        "ns.CommunityVendors = {",
    ]
    for key in sorted(db, key=int):
        v = db[key]
        loc = v.get("loc")
        locs = "loc={m=%d,x=%s,y=%s}," % (loc["m"], loc["x"], loc["y"]) if loc else ""
        items = []
        for ik in sorted(v["items"], key=int):
            it = v["items"][ik]
            parts = []
            if it.get("p"): parts.append("p=%d" % it["p"])
            parts.append("s=%d" % it.get("s", -1))
            if it.get("c"): parts.append("c=%s" % lua_str(it["c"]))
            if it.get("q"): parts.append("q=%d" % it["q"])
            items.append("[%s]={%s}" % (ik, ",".join(parts)))
        out.append("[%s]={name=%s,%sseenAt=%d,items={%s}}," % (key, lua_str(v["name"]), locs, v.get("seenAt", 0), ",".join(items)))
    out += ["}", ""]
    open(OUT, "w", encoding="utf-8", newline="\n").write("\n".join(out))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--issues", action="store_true")
    ap.add_argument("--file", action="append", default=[])
    ap.add_argument("--d1", action="store_true")
    args = ap.parse_args()
    db = json.load(open(DB, encoding="utf-8")) if os.path.exists(DB) else {}
    tdb = json.load(open(TDB, encoding="utf-8")) if os.path.exists(TDB) else {}
    texts = []
    for path in args.file:
        texts.append(("file " + path, open(path, encoding="utf-8").read()))
    if args.issues:
        raw = subprocess.run(["gh", "issue", "list", "--label", "vendor-data", "--state", "open", "--limit", "200",
                              "--json", "number,body"], capture_output=True, text=True, check=True).stdout
        for issue in json.loads(raw):
            texts.append(("issue #%d" % issue["number"], issue["body"]))
    # Parsed shares: (label, vendors, trainers, confirmed). One paste can hold several shares.
    shares = []
    for label, text in texts:
        for chunk in shares_in(text):
            shares.append((label,) + parse(chunk))
    d1, waiting = None, 0
    if args.d1:
        d1 = D1()
        # Every submission counts towards a second report; only pending ones are merged.
        rows = d1.query("SELECT id, status, merged, share FROM submissions WHERE status != 'rejected' ORDER BY id")
        subs = []
        for row in rows:
            parsed = [parse(c) for c in shares_in(row["share"])]
            subs.append((row, parsed))
        reporters = {}  # "V:npc" / "T:npc" -> set of sources
        for row, parsed in subs:
            for vendors, trainers, _ in parsed:
                for npc in vendors:
                    reporters.setdefault("V:%d" % npc, set()).add(row["id"])
                for npc in trainers:
                    reporters.setdefault("T:%d" % npc, set()).add(row["id"])
        for _, vendors, trainers, _ in shares:
            for npc in vendors:
                reporters.setdefault("V:%d" % npc, set()).add("run")
            for npc in trainers:
                reporters.setdefault("T:%d" % npc, set()).add("run")
        for row, parsed in subs:
            if row["status"] != "pending":
                continue
            done = set(row["merged"].split())
            for vendors, trainers, confirmed in parsed:
                ready_v = {n: v for n, v in vendors.items()
                           if "V:%d" % n not in done and len(reporters["V:%d" % n]) >= 2}
                ready_t = {n: t for n, t in trainers.items()
                           if "T:%d" % n not in done and len(reporters["T:%d" % n]) >= 2}
                done |= {"V:%d" % n for n in ready_v} | {"T:%d" % n for n in ready_t}
                # Confirmations only move dates of NPCs already in the database: applied once.
                shares.append(("submission #%d" % row["id"], ready_v, ready_t,
                               confirmed if "C" not in done else []))
                done.add("C")
            left = sum(1 for vendors, trainers, _ in parsed for key in
                       ["V:%d" % n for n in vendors] + ["T:%d" % n for n in trainers] if key not in done)
            waiting += left
            row["done"], row["left"] = " ".join(sorted(done)), left
        d1.rows = [row for row, _ in subs if row["status"] == "pending"]
    for label, vendors, trainers, confirmed in shares:
        if vendors or trainers or confirmed:
            added = merge(db, vendors)
            tadded = merge_trainers(tdb, trainers)
            conf = apply_confirmations(db, tdb, confirmed)
            print("%s: %d vendors (%d new items), %d trainers (%d new services), %d confirmed unchanged" % (
                label, len(vendors), added, len(trainers), tadded, conf))
    dropped = drop_translated(tdb)
    if SKIPPED:
        print("trainer services left out, not English: %d names%s" % (
            len(SKIPPED), " (%d removed from the database)" % dropped if dropped else ""))
    os.makedirs(os.path.dirname(DB), exist_ok=True)
    json.dump(db, open(DB, "w", encoding="utf-8", newline="\n"), indent=1, sort_keys=True)
    write_lua(db)
    json.dump(tdb, open(TDB, "w", encoding="utf-8", newline="\n"), indent=1, sort_keys=True)
    write_trainers_lua(tdb)
    print("community database: %d vendors, %d items; %d trainers, %d services" % (
        len(db), sum(len(v["items"]) for v in db.values()), len(tdb), sum(len(t["services"]) for t in tdb.values())))
    if d1:
        # Only after the files are written: what's merged is recorded so it isn't merged twice.
        merged = 0
        for row in d1.rows:
            status = "merged" if row["left"] == 0 else "pending"
            merged += status == "merged"
            d1.query("UPDATE submissions SET merged = ?, status = ?, processed_at = CASE WHEN ? = 'merged' "
                     "THEN unixepoch() ELSE processed_at END WHERE id = ?",
                     (row["done"], status, status, row["id"]))
        print("website submissions: %d pending looked at, %d fully merged; %d NPC reports wait for a second "
              "report" % (len(d1.rows), merged, waiting))


if __name__ == "__main__":
    main()

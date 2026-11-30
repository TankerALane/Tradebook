"""Build the Tradebook website (docs/SITE_PLAN.md) into site/dist/.

Reads only data that ships with the release (never anyone's SavedVariables):
  docs/research/community_vendors.json   vendors (2+ players or the maintainer's scans)
  docs/research/site_game_data.json      item/map/currency names (scripts/update_game_data.py)
  docs/research/npc_factions.json        which factions opened each NPC (optional)
  CHANGELOG.md                           the release version

usage: python -I scripts/build_site.py [--out site/dist]

Privacy check: the build fails if any output file contains a word from the private list: the
TB_PRIVATE_WORDS environment variable (comma separated; a GitHub secret in Actions) and/or the
git-ignored file site/.private_words (one per line). The failure names the file, never the word.
"""
import datetime
import html
import json
import os
import re
import shutil
import string
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RESEARCH = ROOT / "docs" / "research"
SITE = ROOT / "site"
SIZE_BUDGET = 40 * 1024 * 1024  # bytes; a much bigger site means a bad data export

QUALITY_NAMES = ["Poor", "Common", "Uncommon", "Rare", "Epic", "Legendary", "Artifact", "Heirloom"]
WARCRAFTDB = "https://forever.warcraftdb.com/data"


def load_json(path, default=None):
    if not path.exists():
        if default is not None:
            return default
        sys.exit("missing %s" % path)
    return json.loads(path.read_text(encoding="utf-8"))


def esc(s):
    return html.escape(str(s), quote=True)


def release_info():
    """Version from the newest '## vX.Y.Z' heading in CHANGELOG.md, and its tag date (today when
    the tag isn't there, e.g. a preview build)."""
    text = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    m = re.search(r"^## (v\d[^\s]*)", text, re.M)
    version = m.group(1) if m else "unreleased"
    date = None
    try:
        date = subprocess.run(["git", "log", "-1", "--format=%cs", version], cwd=ROOT, capture_output=True,
                              text=True, timeout=30).stdout.strip() or None
    except (OSError, subprocess.SubprocessError):
        pass
    return version, date or datetime.date.today().isoformat()


class Names:
    """Item, map and currency names from site_game_data.json."""

    def __init__(self, data):
        self.items = {int(k): v for k, v in data.get("items", {}).items()}
        self.items.update({int(k): v for k, v in data.get("extra", {}).items()})
        self.maps = {int(k): v for k, v in data.get("maps", {}).items()}
        self.currencies = {int(k): v for k, v in data.get("currencies", {}).items()}

    def item(self, item_id):
        """(name, quality, required level); unknown items get a placeholder name."""
        row = self.items.get(item_id)
        if not row:
            return "Item %d" % item_id, 1, 0
        return row[0], row[1], row[2] if len(row) > 2 else 0

    def zone(self, map_id):
        return self.maps.get(map_id) or ("Map %d" % map_id if map_id else "Unknown zone")


def money_html(copper):
    """Gold/silver/copper with coin dots (CSS, no game art)."""
    if copper is None:
        return ""
    g, s, c = copper // 10000, (copper // 100) % 100, copper % 100
    parts = []
    if g:
        parts.append('<span class="coin gold">%d</span>' % g)
    if s:
        parts.append('<span class="coin silver">%d</span>' % s)
    if c or not parts:
        parts.append('<span class="coin copper">%d</span>' % c)
    return '<span class="money">%s</span>' % "".join(parts)


def cost_html(cost, names):
    """A token/currency cost string ("currency:3402:60;item:1234:2") as text."""
    out = []
    for part in (cost or "").split(";"):
        bits = part.split(":")
        if len(bits) != 3:
            continue
        kind, ident, amount = bits[0], int(bits[1]), bits[2]
        if kind == "currency":
            out.append('<span class="token">%s %s</span>' % (esc(amount), esc(names.currencies.get(ident, "currency %d" % ident))))
        elif kind == "item":
            name, quality, _ = names.item(ident)
            out.append('<span class="token">%s &times; <span class="q%d">%s</span></span>' % (esc(amount), quality, esc(name)))
    return " + ".join(out)


def date_text(t):
    return datetime.datetime.fromtimestamp(t, datetime.timezone.utc).strftime("%b %d, %Y") if t else ""


def way_text(name, loc, names):
    if not loc or loc.get("x") is None:
        return None
    zone = names.maps.get(loc.get("m"))
    where = zone if zone else "#%d" % loc.get("m", 0)
    return "/way %s %.1f %.1f %s" % (where, loc["x"], loc["y"], name)


FACTION_TEXT = {"Both": ("neutral", "Both factions"), "Alliance": ("alliance", "Alliance"),
                "Horde": ("horde", "Horde")}


def faction_html(npc_id, factions):
    f = factions.get(str(npc_id))
    if not f:
        return '<span class="tag unknown" title="No faction recorded yet">Faction not recorded</span>'
    cls, text = FACTION_TEXT.get(f.get("side"), ("unknown", "Unknown"))
    title = "Opened from both an Alliance and a Horde character" if f.get("side") == "Both" else \
        "Only %s characters have opened it so far" % text
    return '<span class="tag %s" title="%s">%s</span>' % (cls, esc(title), esc(text))


class Site:
    def __init__(self, out):
        self.out = out
        self.base = string.Template((SITE / "templates" / "base.html").read_text(encoding="utf-8"))
        self.version, self.date = release_info()
        self.pages = 0

    def write(self, rel, title, body, description=""):
        """Write one page at rel (e.g. 'vendor/3413/index.html'); links are relative so the
        site also works opened from disk."""
        depth = rel.count("/")
        root = "../" * depth if depth else "./"
        page = self.base.substitute(title=esc(title), description=esc(description), root=root, body=body,
                                    version=esc(self.version), date=esc(self.date))
        path = self.out / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(page, encoding="utf-8", newline="\n")
        self.pages += 1


def vendor_page(site, npc_id, v, names, factions):
    name = v.get("name") or "NPC %s" % npc_id
    loc = v.get("loc") or {}
    rows = []
    items = v.get("items") or {}
    for item_id, it in sorted(items.items(), key=lambda kv: names.item(int(kv[0]))[0].lower()):
        item_id = int(item_id)
        iname, quality, level = names.item(item_id)
        price = money_html(it.get("p")) if it.get("p") else ""
        token = cost_html(it.get("c"), names)
        cost = " + ".join(x for x in (price, token) if x) or '<span class="muted">free</span>'
        stock = it.get("s")
        stock_tag = ""
        if stock is not None and stock >= 0:
            stock_tag = '<span class="tag limited" title="Limited supply: %d in stock when last seen">Limited</span>' % stock
        level_text = '<span class="muted">Requires level %d</span>' % level if level and level > 1 else ""
        rows.append(
            '<li class="ware">'
            '<a class="ware-name q%d" href="%s/item/%d" rel="noopener">%s</a>'
            '<span class="ware-cost">%s</span>'
            '<span class="ware-meta">%s %s</span>'
            '</li>' % (quality, WARCRAFTDB, item_id, esc(iname), cost, stock_tag, level_text))
    way = way_text(name, loc, names)
    where = ""
    if loc.get("x") is not None:
        where = '%s <span class="muted">%.1f, %.1f</span>' % (esc(names.zone(loc.get("m"))), loc["x"], loc["y"])
    copy = ('<button class="copy" data-copy="%s" title="Copy a TomTom waypoint command">Copy /way</button>' % esc(way)
            if way else "")
    body = """
<nav class="crumbs"><a href="{root}vendors/">Vendors</a> &rsaquo; {name}</nav>
<section class="merchant">
  <header class="merchant-head">
    <div>
      <h1>{name}</h1>
      <p class="where">{where} {copy}</p>
    </div>
    <div class="merchant-tags">{faction}</div>
  </header>
  <ul class="wares">{rows}</ul>
  <footer class="merchant-foot">
    <span>{count} items</span>
    <span>Last seen {seen}</span>
    <span>Confirmed {conf} times</span>
    <a href="{wdb}/npc/{id}" rel="noopener">Map and details on warcraftdb</a>
  </footer>
</section>
""".format(root="$ROOT$", name=esc(name), where=where, copy=copy, faction=faction_html(npc_id, factions),
           rows="".join(rows), count=len(items), seen=esc(date_text(v.get("seenAt"))),
           conf=int(v.get("confirmations") or 0), wdb=WARCRAFTDB, id=esc(npc_id))
    rel = "vendor/%s/index.html" % npc_id
    root = "../" * rel.count("/")
    site.write(rel, "%s - Vendor" % name, body.replace("$ROOT$", root),
               "What %s sells in WoW Forever, from Tradebook's community data." % name)


def vendors_index(site, vendors, names, factions):
    rows = []
    for npc_id, v in sorted(vendors.items(), key=lambda kv: (kv[1].get("name") or "").lower()):
        loc = v.get("loc") or {}
        f = factions.get(str(npc_id), {}).get("side", "")
        rows.append('<tr data-search="%s" data-faction="%s"><td><a href="../vendor/%s/">%s</a></td><td>%s</td><td class="num">%d</td></tr>' % (
            esc(((v.get("name") or "") + " " + names.zone(loc.get("m"))).lower()), esc(f), esc(npc_id),
            esc(v.get("name") or npc_id), esc(names.zone(loc.get("m")) if loc else ""), len(v.get("items") or {})))
    body = """
<h1>Vendors</h1>
<p class="lead">{n} vendors scanned in game by Tradebook players. Type to filter.</p>
<input class="filter" type="search" placeholder="Vendor or zone" aria-label="Filter vendors" data-filter="#vendor-table">
<table class="list" id="vendor-table">
  <thead><tr><th>Vendor</th><th>Zone</th><th class="num">Items</th></tr></thead>
  <tbody>{rows}</tbody>
</table>
""".format(n=len(vendors), rows="".join(rows))
    site.write("vendors/index.html", "Vendors", body, "Every vendor in Tradebook's community data.")


def home(site, vendors):
    items = sum(len(v.get("items") or {}) for v in vendors.values())
    body = """
<section class="hero">
  <img src="./static/tradebook-icon.png" alt="" width="96" height="96">
  <div>
    <h1>Tradebook</h1>
    <p class="lead">A profession companion for WoW Forever. Search the vendors Tradebook players have scanned in game.</p>
  </div>
</section>
<section class="stats">
  <div><strong>{v:,}</strong><span>vendors</span></div>
  <div><strong>{i:,}</strong><span>items for sale</span></div>
</section>
<p><a class="button" href="./vendors/">Browse vendors</a></p>
""".format(v=len(vendors), i=items)
    site.write("index.html", "Tradebook", body, "Tradebook: a profession companion for WoW Forever.")


def private_words():
    words = [w.strip() for w in os.environ.get("TB_PRIVATE_WORDS", "").split(",") if w.strip()]
    f = SITE / ".private_words"
    if f.exists():
        words += [w.strip() for w in f.read_text(encoding="utf-8").splitlines() if w.strip()]
    return [w.lower() for w in words]


def check_output(out):
    words = private_words()
    if not words:
        print("warning: no private word list (TB_PRIVATE_WORDS or site/.private_words); privacy check skipped")
    total, bad = 0, []
    for path in out.rglob("*"):
        if not path.is_file():
            continue
        total += path.stat().st_size
        if path.suffix in (".html", ".json", ".js", ".css", ".txt"):
            text = path.read_text(encoding="utf-8").lower()
            if any(w in text for w in words):
                bad.append(path.relative_to(out))
    if bad:
        sys.exit("privacy check failed: a private word appears in %d file(s), e.g. %s" % (len(bad), bad[0]))
    if total > SIZE_BUDGET:
        sys.exit("site is %.1f MB, over the %.0f MB budget" % (total / 1048576, SIZE_BUDGET / 1048576))
    return total


def main():
    out = SITE / "dist"
    if "--out" in sys.argv:
        out = Path(sys.argv[sys.argv.index("--out") + 1]).resolve()
    vendors = {k: v for k, v in load_json(RESEARCH / "community_vendors.json").items() if isinstance(v, dict)}
    names = Names(load_json(RESEARCH / "site_game_data.json"))
    factions = load_json(RESEARCH / "npc_factions.json", {})

    if out.exists():
        shutil.rmtree(out)
    shutil.copytree(SITE / "static", out / "static")
    shutil.copyfile(ROOT / "Tradebook" / "Media" / "icon.png", out / "static" / "tradebook-icon.png")
    site = Site(out)
    home(site, vendors)
    vendors_index(site, vendors, names, factions)
    for npc_id, v in vendors.items():
        vendor_page(site, npc_id, v, names, factions)
    total = check_output(out)
    print("site: %d pages, %.1f MB, release %s (%s) -> %s" % (site.pages, total / 1048576, site.version, site.date, out))


if __name__ == "__main__":
    main()

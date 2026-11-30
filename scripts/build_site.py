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

    def write(self, rel, title, body, description="", root=None):
        """Write one page at rel (e.g. 'vendor/3413/index.html'); links are relative so the
        site also works opened from disk (root: override, e.g. "/" for the 404 page, which the
        server shows at any address)."""
        depth = rel.count("/")
        if root is None:
            root = "../" * depth if depth else "./"
        body = body.replace("$ROOT$", root)
        page = self.base.substitute(title=esc(title), description=esc(description), root=root, body=body,
                                    version=esc(self.version), date=esc(self.date))
        path = self.out / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(page, encoding="utf-8", newline="\n")
        self.pages += 1




CURSEFORGE = "https://www.curseforge.com/projects/1803120"


def where_html(name, loc, names):
    """Zone and coordinates with a Copy /way button, or ''."""
    if not loc or loc.get("x") is None:
        return ""
    way = way_text(name, loc, names)
    return ('%s <span class="muted">%.1f, %.1f</span> '
            '<button class="copy" data-copy="%s" title="Copy a TomTom waypoint command">Copy /way</button>'
            % (esc(names.zone(loc.get("m"))), loc["x"], loc["y"], esc(way)))


def item_cost_html(it, names):
    price = money_html(it.get("p")) if it.get("p") else ""
    token = cost_html(it.get("c"), names)
    return " + ".join(x for x in (price, token) if x) or '<span class="muted">free</span>'


def limited_tag(it):
    stock = it.get("s")
    if stock is not None and stock >= 0:
        return '<span class="tag limited" title="Limited supply: %d in stock when last seen">Limited</span>' % stock
    return ""


def vendor_page(site, npc_id, v, names, factions):
    name = v.get("name") or "NPC %s" % npc_id
    rows = []
    items = v.get("items") or {}
    for item_id, it in sorted(items.items(), key=lambda kv: names.item(int(kv[0]))[0].lower()):
        item_id = int(item_id)
        iname, quality, level = names.item(item_id)
        level_text = '<span class="muted">Requires level %d</span>' % level if level and level > 1 else ""
        rows.append(
            '<li class="ware">'
            '<a class="ware-name q%d" href="$ROOT$item/%d/">%s</a>'
            '<span class="ware-cost">%s</span>'
            '<span class="ware-meta">%s %s</span>'
            '</li>' % (quality, item_id, esc(iname), item_cost_html(it, names), limited_tag(it), level_text))
    body = """
<nav class="crumbs"><a href="$ROOT$vendors/">Vendors</a> &rsaquo; {name}</nav>
<section class="merchant">
  <header class="merchant-head">
    <div>
      <h1>{name}</h1>
      <p class="where">{where}</p>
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
""".format(name=esc(name), where=where_html(name, v.get("loc"), names), faction=faction_html(npc_id, factions),
           rows="".join(rows), count=len(items), seen=esc(date_text(v.get("seenAt"))),
           conf=int(v.get("confirmations") or 0), wdb=WARCRAFTDB, id=esc(npc_id))
    site.write("vendor/%s/index.html" % npc_id, "%s - Vendor" % name, body,
               "What %s sells in WoW Forever, from Tradebook's community data." % name)


def vendors_index(site, vendors, names, factions):
    rows = []
    for npc_id, v in sorted(vendors.items(), key=lambda kv: (kv[1].get("name") or "").lower()):
        loc = v.get("loc") or {}
        zone = names.zone(loc.get("m")) if loc else ""
        rows.append('<tr data-search="%s"><td><a href="$ROOT$vendor/%s/">%s</a></td><td>%s</td><td>%s</td>'
                    '<td class="num">%d</td></tr>' % (
                        esc(((v.get("name") or "") + " " + zone).lower()), esc(npc_id), esc(v.get("name") or npc_id),
                        esc(zone), faction_html(npc_id, factions), len(v.get("items") or {})))
    body = """
<h1>Vendors</h1>
<p class="lead">{n} vendors scanned in game by Tradebook players. Type to filter.</p>
<input class="filter" type="search" placeholder="Vendor or zone" aria-label="Filter vendors" data-filter="#vendor-table">
<table class="list" id="vendor-table">
  <thead><tr><th>Vendor</th><th>Zone</th><th>Faction</th><th class="num">Items</th></tr></thead>
  <tbody>{rows}</tbody>
</table>
""".format(n=len(vendors), rows="".join(rows))
    site.write("vendors/index.html", "Vendors", body, "Every vendor in Tradebook's community data.")


def sold_by(vendors):
    """{ itemID: [(npcID, vendor, item entry)] }."""
    out = {}
    for npc_id, v in vendors.items():
        for item_id, it in (v.get("items") or {}).items():
            out.setdefault(int(item_id), []).append((npc_id, v, it))
    return out


def item_page(site, item_id, sellers, names, factions):
    iname, quality, level = names.item(item_id)
    rows = []
    for npc_id, v, it in sorted(sellers, key=lambda s: ((s[2].get("p") or 0), (s[1].get("name") or ""))):
        vname = v.get("name") or "NPC %s" % npc_id
        where = where_html(vname, v.get("loc"), names) or '<span class="muted">Location not recorded</span>'
        rows.append(
            '<li class="seller">'
            '<div class="seller-head"><a href="$ROOT$vendor/%s/">%s</a> %s</div>'
            '<div class="seller-cost">%s %s</div>'
            '<div class="seller-where">%s</div>'
            '<div class="muted small">Last seen %s</div>'
            '</li>' % (esc(npc_id), esc(vname), faction_html(npc_id, factions), item_cost_html(it, names),
                       limited_tag(it), where, esc(date_text(it.get("seenAt") or v.get("seenAt")))))
    facts = ['<span class="q%d">%s</span>' % (quality, esc(QUALITY_NAMES[quality] if quality < len(QUALITY_NAMES) else ""))]
    if level and level > 1:
        facts.append("Requires level %d" % level)
    body = """
<nav class="crumbs"><a href="$ROOT$search/">Search</a> &rsaquo; {name}</nav>
<h1 class="q{q}">{name}</h1>
<p class="lead">{facts} &middot; <a href="{wdb}/item/{id}" rel="noopener">Details on warcraftdb</a></p>
<h2>Sold by {n} vendor{s}</h2>
<ul class="sellers">{rows}</ul>
""".format(name=esc(iname), q=quality, facts=" &middot; ".join(facts), wdb=WARCRAFTDB, id=item_id,
           n=len(sellers), s="" if len(sellers) == 1 else "s", rows="".join(rows))
    site.write("item/%d/index.html" % item_id, "%s - Where to buy" % iname, body,
               "Where to buy %s in WoW Forever: vendors, prices and locations." % iname)


def search_index(out, vendors, items_sold, names):
    """data/search-index.js: window.TB_INDEX = [[kind, id, name, detail, quality], ...]. A script
    (not JSON) so search also works with the site opened from disk."""
    rows = []
    for npc_id, v in vendors.items():
        loc = v.get("loc") or {}
        rows.append(["v", int(npc_id), v.get("name") or "", names.zone(loc.get("m")) if loc else "", -1])
    for item_id, sellers in items_sold.items():
        iname, quality, _ = names.item(item_id)
        rows.append(["i", item_id, iname, "%d vendor%s" % (len(sellers), "" if len(sellers) == 1 else "s"), quality])
    rows.sort(key=lambda r: (r[2].lower(), r[0]))
    path = out / "data" / "search-index.js"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("window.TB_INDEX=" + json.dumps(rows, ensure_ascii=False, separators=(",", ":")) + ";\n",
                    encoding="utf-8", newline="\n")


def search_page(site):
    body = """
<h1>Search</h1>
<p class="lead">Vendors and everything they sell. Type an item or vendor name.</p>
<input id="search-box" class="filter" type="search" placeholder="e.g. Thorium Widget, Sovik, Simple Flour"
  aria-label="Search" autofocus>
<p id="search-count" class="muted"></p>
<ul id="search-results" class="results"></ul>
<noscript><p>Search needs JavaScript. You can still browse the <a href="$ROOT$vendors/">vendor list</a>.</p></noscript>
<script src="$ROOT$data/search-index.js" defer></script>
"""
    site.write("search/index.html", "Search", body, "Search Tradebook's community vendor data.")


def changelog_section(version):
    """The CHANGELOG section of `version` as simple HTML (### headings, - bullets, **bold**, `code`)."""
    text = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    m = re.search(r"^## %s\s*$(.*?)(?=^## )" % re.escape(version), text, re.M | re.S)
    if not m:
        return ""
    out, in_list = [], False
    for line in m.group(1).strip().splitlines():
        h = esc(line.strip())
        h = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", h)
        h = re.sub(r"`(.+?)`", r"<code>\1</code>", h)
        if h.startswith("### "):
            if in_list:
                out.append("</ul>")
                in_list = False
            out.append("<h3>%s</h3>" % h[4:])
        elif h.startswith("- "):
            if not in_list:
                out.append("<ul>")
                in_list = True
            out.append("<li>%s</li>" % h[2:])
    if in_list:
        out.append("</ul>")
    return "\n".join(out)


def trainer_counts():
    t = load_json(RESEARCH / "community_trainers.json")
    t = {k: v for k, v in t.items() if isinstance(v, dict)}
    return len(t), sum(len(v.get("services") or []) for v in t.values())


def disenchant_count():
    text = (ROOT / "Tradebook" / "Data" / "CommunityDisenchants.lua").read_text(encoding="utf-8")
    return sum(int(n) for n in re.findall(r"^\[\d+\]=\{n=(\d+)", text, re.M))


def home(site, vendors, items_sold):
    item_rows = sum(len(v.get("items") or {}) for v in vendors.values())
    trainers, services = trainer_counts()
    new = changelog_section(site.version)
    whatsnew = ('<section class="whatsnew"><h2>New in %s</h2>%s</section>' % (esc(site.version), new)) if new else ""
    body = """
<section class="hero">
  <img src="$ROOT$static/tradebook-icon.png" alt="" width="96" height="96">
  <div>
    <h1>Tradebook</h1>
    <p class="lead">A profession companion for WoW Forever: a better Professions window, every character's
    recipes, leveling plans, and a vendor and trainer database built by its players.</p>
    <p class="actions"><a class="button" href="{cf}" rel="noopener">Download on CurseForge</a>
       <a class="button ghost" href="$ROOT$search/">Search vendors and items</a></p>
  </div>
</section>
<section class="stats">
  <div><strong>{v:,}</strong><span>vendors</span></div>
  <div><strong>{distinct:,}</strong><span>different items for sale</span></div>
  <div><strong>{t:,}</strong><span>trainers</span></div>
  <div><strong>{s:,}</strong><span>trainer services</span></div>
  <div><strong>{d:,}</strong><span>disenchants recorded</span></div>
</section>
<p class="muted small">{rows:,} vendor listings in all, every one scanned in game by Tradebook players and
confirmed by at least two of them or by the maintainer. <a href="$ROOT$about/">How it works</a></p>
{whatsnew}
""".format(cf=CURSEFORGE, v=len(vendors), distinct=len(items_sold), t=trainers, s=services, d=disenchant_count(),
           rows=item_rows, whatsnew=whatsnew)
    site.write("index.html", "Tradebook - Profession companion for WoW Forever", body,
               "Tradebook: a profession companion for WoW Forever, with a vendor and trainer database built by its players.")


def about_page(site):
    body = """
<h1>About Tradebook</h1>
<p class="lead">Tradebook is a free profession addon for WoW Forever, made by Decoupled Lane Studio.</p>

<h2>Where this data comes from</h2>
<p>Every vendor and trainer a Tradebook player opens in game is scanned: what it sells or teaches, the prices,
and where it stands. Tradebook shares those scans with other Tradebook players on a hidden in-game channel.
An NPC goes into Tradebook's database once <strong>two different players agree</strong> on it (or the
maintainer has checked it in game), and each release brings the new data to everyone. This website shows
exactly the data of the current release.</p>

<h2>What is shared, and what isn't</h2>
<ul>
  <li>Shared: NPC IDs and names, where they stand, what they sell or teach and for how much, disenchanting
  results, and whether an Alliance or Horde character opened the NPC (so neutral vendors can be told apart).</li>
  <li>Never shared: your character names, levels, professions, bags or anything else about you. Players are
  only told apart by a short code (a hash), which never leaves the game.</li>
  <li>Sharing can be turned off in Tradebook's options.</li>
</ul>

<h2>This website</h2>
<p>No accounts, no forms and no cookies. It is rebuilt with every Tradebook release.</p>

<h2>Help fill the gaps</h2>
<p>Install Tradebook and play: every vendor and trainer you open helps. Faction tags fill in as players of
both factions open the same NPCs.</p>

<h2>Credits</h2>
<ul>
  <li>Recipe source data adapted from LibProfessionDB (MIT license).</li>
  <li>Item, zone and currency names from WoW Forever's own game data.</li>
  <li>Maps and item details: links to <a href="https://forever.warcraftdb.com" rel="noopener">forever.warcraftdb.com</a>.</li>
</ul>

<h2>Contact</h2>
<p>Questions, wrong data or ideas: <a href="mailto:support@decoupledlane.com">support@decoupledlane.com</a>,
or open an issue on <a href="https://github.com/TankerALane/Tradebook" rel="noopener">GitHub</a>.</p>
"""
    site.write("about/index.html", "About", body, "How Tradebook's community data is collected and shared.")


def private_words():
    words = [w.strip() for w in os.environ.get("TB_PRIVATE_WORDS", "").split(",") if w.strip()]
    f = SITE / ".private_words"
    if f.exists():
        words += [w.strip() for w in f.read_text(encoding="utf-8").splitlines() if w.strip()]
    return [w.lower() for w in words]


def check_output(out):
    words = private_words()
    if not words:
        if os.environ.get("GITHUB_ACTIONS"):
            sys.exit("no private word list: add the TB_PRIVATE_WORDS secret (the site is never published unchecked)")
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
    items_sold = sold_by(vendors)
    home(site, vendors, items_sold)
    site.write("404.html", "Not found", """
<h1>Not found</h1>
<p class="lead">There's no page at this address. It may be an NPC or item Tradebook hasn't seen yet.</p>
<p class="actions"><a class="button" href="$ROOT$search/">Search vendors and items</a>
<a class="button ghost" href="$ROOT$">Home</a></p>
""", root="/")
    about_page(site)
    search_page(site)
    search_index(out, vendors, items_sold, names)
    vendors_index(site, vendors, names, factions)
    for npc_id, v in vendors.items():
        vendor_page(site, npc_id, v, names, factions)
    for item_id, sellers in items_sold.items():
        item_page(site, item_id, sellers, names, factions)
    total = check_output(out)
    print("site: %d pages, %.1f MB, release %s (%s) -> %s" % (site.pages, total / 1048576, site.version, site.date, out))


if __name__ == "__main__":
    main()

"""Build the Tradebook website (docs/SITE_PLAN.md) into site/dist/.

Reads only data that ships with the release (never anyone's SavedVariables):
  docs/research/community_vendors.json   vendors (2+ players or the maintainer's scans)
  docs/research/site_game_data.json      item/map/currency names (scripts/update_game_data.py)
  docs/research/npc_factions.json        which factions opened each NPC (optional)
  CHANGELOG.md                           the release version

usage: python -I scripts/build_site.py [--out site/dist] [--api URL] [--sample]

--sample (local work only): every list page, but only a handful of the 13,000 item, recipe, vendor and
trainer pages, in seconds. Never publish it: most links lead nowhere.

Privacy check: the build fails if any output file contains a word from the private list: the
TB_PRIVATE_WORDS environment variable (comma separated; a GitHub secret in Actions) and/or the
git-ignored file site/.private_words (one per line). The failure names the file, never the word.
"""
import datetime
import hashlib
import html
import json
import os
import re
import shutil
import string
import subprocess
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RESEARCH = ROOT / "docs" / "research"
SITE = ROOT / "site"
SIZE_BUDGET = 180 * 1024 * 1024  # bytes; a much bigger site means a bad data export
FILE_BUDGET = 19000  # Cloudflare Pages takes at most 20,000 files per deployment

QUALITY_NAMES = ["Poor", "Common", "Uncommon", "Rare", "Epic", "Legendary", "Artifact", "Heirloom"]
WARCRAFTDB = "https://forever.warcraftdb.com/data"
SITE_URL = "https://tradebook.cc"  # absolute addresses for link previews and the sitemap
SAMPLE = "--sample" in sys.argv
SAMPLE_IDS = {"2589", "13446", "3928", "3577", "2329", "2330", "17635", "3413", "1215", "5157"}
API_META = ""  # --api <url>: point a local build at another price server (site/src/api.ts)

# Item icons: loaded straight from Blizzard's own icon server (the one its game data API uses),
# never copied onto this site. Blizzard's Legal FAQ allows its images on web pages "within certain
# limits" (non-commercial, unmodified, copyright notice kept, revocable). SHOW_ICONS = False takes
# every icon off the site in one place, if Blizzard ever asks. Items whose icon Blizzard's server
# doesn't have yet (new Forever icons) show the game's question-mark icon.
SHOW_ICONS = True
ICON_URL = "https://render.worldofwarcraft.com/us/icons/%d/%s.jpg"
ICON_UNKNOWN = "inv_misc_questionmark"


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

    def icon(self, item_id):
        """The item's icon name, or the question mark when its icon isn't known."""
        row = self.items.get(item_id)
        return (row[3] if row and len(row) > 3 and row[3] else ICON_UNKNOWN)

    def zone(self, map_id):
        return self.maps.get(map_id) or ("Map %d" % map_id if map_id else "Unknown zone")


def icon_html(names, item_id, size=36):
    """An item's icon (unmodified, from Blizzard's server), or '' with icons turned off."""
    if not SHOW_ICONS:
        return ""
    _, quality, _ = names.item(item_id)
    src = ICON_URL % (56 if size > 36 else 36 if size > 18 else 18, names.icon(item_id))
    return '<img class="icon i%d q%d-edge" src="%s" width="%d" height="%d" alt="" loading="lazy" decoding="async">' % (
        size, quality, src, size, size)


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


# Likely faction from where an NPC stands, until it's confirmed in game (shown with a *): every NPC
# in a capital city or a starting zone is taken to serve only that faction. Towns inside shared
# zones (the Crossroads in The Barrens) can't be told apart: our locations are per zone.
LIKELY_ZONES = {
    "Horde": ("Orgrimmar", "Thunder Bluff", "Undercity", "Durotar", "Mulgore", "Tirisfal Glades"),
    "Alliance": ("Stormwind City", "Ironforge", "Darnassus", "Elwynn Forest", "Dun Morogh", "Teldrassil"),
}
LIKELY = {}  # str(npcID) -> "Horde" / "Alliance", filled by set_likely_factions


def set_likely_factions(npcs, names):
    zone_side = {zone: side for side, zones in LIKELY_ZONES.items() for zone in zones}
    for npc_id, e in npcs.items():
        side = zone_side.get(names.maps.get((e.get("loc") or {}).get("m")))
        if side:
            LIKELY[str(npc_id)] = side


def info(key, label, text):
    """An info button and its note (site/src/info.ts opens it on a tap, click or Enter). text is HTML."""
    return ('<button type="button" class="info" aria-expanded="false" aria-controls="inf-%s" aria-label="%s">i</button>'
            '<span class="info-pop" id="inf-%s" role="note" hidden>%s</span>' % (key, esc(label), key, text))


FACTION_INFO = info("faction", "What the faction tags mean",
                    '<span>Alliance or Horde: only that faction&rsquo;s characters have opened it so far.</span>'
                    '<span>Both factions: it&rsquo;s neutral.</span>'
                    '<span>* Likely, from where it stands; not confirmed in game yet.</span>'
                    '<a href="$ROOT$about/#factions">More</a>')
SKILL_INFO = info("skill", "What the skill-up colours mean",
                  '<span><b class="d0">Orange</b>: every craft gives a skill-up.</span>'
                  '<span><b class="d1">Yellow</b>: usually.</span><span><b class="d2">Green</b>: sometimes.</span>'
                  '<span><b class="d3">Grey</b>: no more skill-ups.</span>')
LEARN_INFO = info("learn", "What the skill number means", "The profession skill you need to learn the recipe.")


class Col:
    """A column of table(): its label, how it sorts ("text", "num" or None) and its place on phones:
    c-name (first line), c-key (first line, right), c-sub and c-key2 (second line), c-full (a line of
    its own), or "" (not shown there: the number matters less, or the row's page has it)."""

    def __init__(self, label, sort="text", phone="", num=None, info="", lab=False):
        self.label, self.sort, self.info, self.lab = label, sort, info, lab
        self.cls = " ".join(x for x in ("num" if (sort == "num" if num is None else num) else "", phone,
                                        "lab" if lab else "") if x)


def table(tid, cols, rows, unit="row", sorted_by=0, page=50, tools="", empty="None.", label=""):
    """The site's one table (site/src/table.ts adds sorting, filters, the count and pages). rows:
    (data-search or None, data-kinds or "", [cell or (cell, sort value)]), already in order: sorted_by is
    that column. tools: filters(...) for its bar."""
    # A column with nothing in any row is left out (a vendor whose wares need no level).
    plain = [[cell[0] if isinstance(cell, tuple) else cell for cell in cells] for _, _, cells in rows]
    keep = [i for i in range(len(cols)) if i == sorted_by or not rows or any(r[i] != "" for r in plain)]
    if len(keep) < len(cols):
        cols = [cols[i] for i in keep]
        rows = [(search, kinds, [cells[i] for i in keep]) for search, kinds, cells in rows]
        sorted_by = keep.index(sorted_by)
    head = "".join('<th scope="col"%s%s%s><span class="th-t">%s</span>%s</th>' % (
        ' class="%s"' % c.cls if c.cls else "", ' data-sort="%s"' % c.sort if c.sort else "",
        ' aria-sort="ascending"' if i == sorted_by else "", esc(c.label), c.info) for i, c in enumerate(cols))
    body = []
    for search, kinds, cells in rows:
        tds = []
        for c, cell in zip(cols, cells):
            value = None
            if isinstance(cell, tuple):
                cell, value = cell
            tds.append("<td%s%s%s>%s</td>" % (
                ' class="%s"' % c.cls if c.cls else "",
                ' data-l="%s"' % esc(c.label) if c.lab or ("num" in c.cls and ("c-sub" in c.cls or "c-key2" in c.cls)) else "",
                "" if value is None else ' data-v="%s"' % esc(value), cell))
        body.append("<tr%s%s>%s</tr>" % ("" if search is None else ' data-search="%s"' % esc(search.lower()),
                                         ' data-kinds="%s"' % kinds if kinds else "", "".join(tds)))
    if not body:
        body = ['<tr><td colspan="%d" class="muted">%s</td></tr>' % (len(cols), empty)]
    bar = ""
    if rows and (tools or len(rows) > page):
        bar = '<div class="tb-tools" data-table="%s">%s<span class="tb-count" role="status">%s</span></div>\n' % (
            tid, tools, plural(len(rows), unit))
    return '%s<table class="tbl" id="%s" data-unit="%s"%s>%s<thead><tr>%s</tr></thead>\n<tbody>%s</tbody></table>\n' % (
        bar, tid, unit, ' data-page="%d"' % page if len(rows) > page else "",
        '<caption class="visually-hidden">%s</caption>' % esc(label) if label else "", head, "\n".join(body))


def name_filter(placeholder):
    return '<input class="filter" type="search" placeholder="%s" aria-label="%s">' % (esc(placeholder), esc(placeholder))


def kind_select(label, options):
    """A filter list: options [(kind, text)]; the address can pick one (#kind)."""
    return '<select data-group aria-label="%s"><option value="">%s</option>%s</select>' % (
        esc(label), esc(label), "".join('<option value="%s">%s</option>' % (k, esc(v)) for k, v in options))


def faction_buttons():
    """My faction: hides the other faction's NPCs; remembered for every list."""
    return ('<span class="seg" role="group" aria-label="Faction" data-group data-remember="faction">'
            '<button type="button" data-kind="alliance" aria-pressed="false">Alliance</button>'
            '<button type="button" data-kind="horde" aria-pressed="false">Horde</button></span>')


def plural(n, one, many=None):
    return "%s %s" % (format(n, ","), one if n == 1 else many or one + "s")


def confirmed_text(n):
    return "Confirmed once" if n == 1 else "Confirmed %d times" % n


def is_likely(npc_id, factions):
    return str(npc_id) not in factions and str(npc_id) in LIKELY


def faction_html(npc_id, factions):
    f = factions.get(str(npc_id))
    if not f and str(npc_id) in LIKELY:
        side = LIKELY[str(npc_id)]
        return ('<span class="tag %s likely" title="Likely %s only: it stands in %s %s city or starting zone. '
                '* = not yet confirmed in game.">%s*</span>' % (side.lower(), side, "an" if side == "Alliance" else "a", side, side))
    if not f:
        return '<span class="tag unknown" title="No faction recorded yet">Not recorded</span>'
    cls, text = FACTION_TEXT.get(f.get("side"), ("unknown", "Unknown"))
    title = "Opened from both an Alliance and a Horde character" if f.get("side") == "Both" else \
        "Only %s characters have opened it so far" % text
    return '<span class="tag %s" title="%s">%s</span>' % (cls, esc(title), esc(text))


def faction_kinds(npc_id, factions):
    """data-kinds for the faction filter: which factions can use an NPC (confirmed, else likely;
    neutral and not-yet-known NPCs count for both, so the filter only hides the other faction's)."""
    f = factions.get(str(npc_id))
    side = f.get("side") if f else LIKELY.get(str(npc_id))
    return {"Alliance": "alliance", "Horde": "horde"}.get(side, "alliance horde")





class Site:
    def __init__(self, out):
        self.out = out
        self.base = string.Template((SITE / "templates" / "base.html").read_text(encoding="utf-8"))
        self.version, self.date = release_info()
        self.nav = nav_html()
        self.pages = 0
        self.urls = []  # public addresses, for sitemap.xml
        # Our CSS and JS links carry ?v=<hash of the file>: browsers keep static files for hours, so
        # without it a returning visitor gets new pages with an old stylesheet.
        self.stamps = {}
        for f in sorted((out / "static").glob("*")):
            if f.suffix in (".css", ".js"):
                self.stamps[f.name] = hashlib.sha256(f.read_bytes()).hexdigest()[:10]
        self.stamp_re = re.compile(r'(static/(%s))"' % "|".join(re.escape(n) for n in self.stamps)) if self.stamps else None
        # Data files are written later in the build: they carry this build's id instead (also in
        # <meta name="tb-build"> for the JSON the scripts fetch, site/src/build.ts).
        self.build = hashlib.sha256(("%s %s" % (self.version, datetime.datetime.now(datetime.timezone.utc)))
                                    .encode()).hexdigest()[:10]

    def write(self, rel, title, body, description="", root=None, image=None, listed=True):
        """Write one page at rel (e.g. 'vendor/3413/index.html'); links are relative so the
        site also works opened from disk (root: override, e.g. "/" for the 404 page, which the
        server shows at any address)."""
        if SAMPLE and re.match(r"(item|recipe|vendor|trainer)/(\d+)/", rel) and int(rel.split("/")[1]) % 97 \
                and rel.split("/")[1] not in SAMPLE_IDS:
            return
        depth = rel.count("/")
        if root is None:
            root = "../" * depth if depth else "./"
        body = body.replace("$ROOT$", root)
        path_url = rel[:-len("index.html")] if rel.endswith("index.html") else rel
        # The current page and its section, in the menu.
        nav = self.nav.replace('href="$ROOT$%s"' % path_url, 'href="$ROOT$%s" aria-current="page"' % path_url) if path_url else self.nav
        section = SECTION_OF.get(path_url.split("/")[0])
        if section:
            nav = nav.replace('class="sec" data-s="%s"' % section, 'class="sec on" data-s="%s"' % section)
        nav = nav.replace("$ROOT$", root)
        url = SITE_URL + "/" + path_url
        if listed:
            self.urls.append(url)
        page = self.base.substitute(title=esc(title), description=esc(description), root=root, body=body,
                                    url=esc(url), image=esc(image or SITE_URL + "/static/tradebook-icon.png"),
                                    mainclass="", nav=nav, searchicon=SEARCH_ICON, arrow=ARROW,
                                    version=esc(self.version), date=esc(self.date), apimeta=API_META)
        if self.stamp_re:
            page = self.stamp_re.sub(lambda m: '%s?v=%s"' % (m.group(1), self.stamps[m.group(2)]), page)
        page = re.sub(r'(data/[\w-]+\.js)"', r'\1?v=%s"' % self.build, page)
        page = page.replace("</head>", '<meta name="tb-build" content="%s">\n</head>' % self.build, 1)
        path = self.out / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(page, encoding="utf-8", newline="\n")
        self.pages += 1




CURSEFORGE = "https://www.curseforge.com/projects/1803120"


def icon_url(names, item_id, size=56):
    """The address of an item's icon on Blizzard's server (link previews), or None with icons off."""
    return ICON_URL % (size, names.icon(item_id)) if SHOW_ICONS else None


def write_sitemap(site):
    """sitemap.xml (every page, dated by the release) and robots.txt pointing at it."""
    rows = "".join("<url><loc>%s</loc><lastmod>%s</lastmod></url>\n" % (esc(u), site.date) for u in site.urls)
    (site.out / "sitemap.xml").write_text('<?xml version="1.0" encoding="UTF-8"?>\n'
                                          '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n%s</urlset>\n'
                                          % rows, encoding="utf-8", newline="\n")
    (site.out / "robots.txt").write_text("User-agent: *\nAllow: /\n\nSitemap: %s/sitemap.xml\n" % SITE_URL,
                                         encoding="utf-8", newline="\n")


_MAP_IDS = None


def map_ids():
    """The maps on /map/ (uiMapIDs as text): the continents, the zones on them and MAP_EXTRA."""
    global _MAP_IDS
    if _MAP_IDS is None:
        geo = load_json(ROOT / "data" / "maps.json", {}).get("maps", {})
        _MAP_IDS = {k for k, m in geo.items() if int(k) in MAP_KEEP or int(k) in MAP_EXTRA
                    or (m["type"] == 3 and m.get("continent") in MAP_KEEP)}
    return _MAP_IDS


def on_map(loc):
    """Does an NPC with this location show on /map/?"""
    return bool(loc) and loc.get("x") is not None and str(loc.get("m")) in map_ids()


def where_html(name, loc, names, npc_id=None):
    """Zone and coordinates with a Copy /way button (and a Map link for npc_id), or ''."""
    if not loc or loc.get("x") is None:
        return ""
    way = way_text(name, loc, names)
    link = (' <a class="map-link" href="$ROOT$map/?npc=%s">Map</a>' % esc(str(npc_id))
            if npc_id is not None and on_map(loc) else "")
    return ('%s <span class="muted">%.1f, %.1f</span> '
            '<button class="copy" data-copy="%s" title="Copy a TomTom waypoint command">Copy /way</button>%s'
            % (esc(names.zone(loc.get("m"))), loc["x"], loc["y"], esc(way), link))


def add_vendor_stacks(vendors):
    """A vendor's price is for a whole stack (Empty Vial: 20c for 5). Items without the count from a
    vendor window ("q") get it from the game data (Data/VendorStacks.lua)."""
    stacks = {int(k): int(v) for k, v in lua_table_rows("VendorStacks.lua", r"^\[(\d+)\]=(\d+),")}
    for v in vendors.values():
        for item_id, it in (v.get("items") or {}).items():
            if not it.get("q") and stacks.get(int(item_id), 1) > 1:
                it["q"] = stacks[int(item_id)]


def item_cost_html(it, names):
    price = money_html(it.get("p")) if it.get("p") else ""
    if price and (it.get("q") or 1) > 1:
        price += ' <span class="muted">for %d</span>' % it["q"]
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
        rows.append((iname, "", [
            (item_cell(names, item_id), iname), (item_cost_html(it, names), it.get("p") or ""),
            limited_tag(it) or '<span class="muted">Unlimited</span>', level if level and level > 1 else ""]))
    body = """
<nav class="crumbs"><a href="$ROOT$vendors/">Vendors</a> &rsaquo; {name}</nav>
<h1>{name}</h1>
<div class="npc-facts">{faction}<span>{where}</span></div>
{table}
<p class="muted small">Last seen {seen} &middot; {conf} &middot; <a href="{wdb}/npc/{id}" rel="noopener">Details on warcraftdb</a></p>
""".format(name=esc(name), where=where_html(name, v.get("loc"), names, npc_id), faction=faction_html(npc_id, factions) + FACTION_INFO,
           table=table("wares", [Col("Item", phone="c-name"), Col("Price", "num", "c-key"), Col("Stock", phone="c-sub"),
                                 Col("Required level", "num", "c-key2")], rows, "item",
                       tools=name_filter("Filter items") if len(rows) > 12 else "", label="What %s sells" % name),
           seen=esc(date_text(v.get("seenAt"))), conf=confirmed_text(int(v.get("confirmations") or 0)), wdb=WARCRAFTDB, id=esc(npc_id))
    site.write("vendor/%s/index.html" % npc_id, "%s - Vendor" % name, body,
               "What %s sells in WoW Forever, from Tradebook's community data." % name)


def vendors_index(site, vendors, names, factions):
    rows = []
    for npc_id, v in sorted(vendors.items(), key=lambda kv: (kv[1].get("name") or "").lower()):
        loc = v.get("loc") or {}
        zone = names.zone(loc.get("m")) if loc else ""
        name = v.get("name") or npc_id
        rows.append(("%s %s" % (name, zone), faction_kinds(npc_id, factions), [
            '<a href="$ROOT$vendor/%s/">%s</a>' % (esc(npc_id), esc(name)), esc(zone), faction_html(npc_id, factions),
            len(v.get("items") or {})]))
    body = """
<h1>Vendors</h1>
<p class="lead">What every vendor sells, and where they stand.</p>
%s""" % table("vendor-table", [Col("Vendor", phone="c-name"), Col("Zone", phone="c-sub"), Col("Faction", phone="c-key", info=FACTION_INFO),
                               Col("Items", "num", "c-key2")], rows, "vendor", tools=name_filter("Vendor or zone") + faction_buttons(), label="Vendors")
    site.write("vendors/index.html", "Vendors", body, "Every vendor in Tradebook's community data.")


def sold_by(vendors):
    """{ itemID: [(npcID, vendor, item entry)] }."""
    out = {}
    for npc_id, v in vendors.items():
        for item_id, it in (v.get("items") or {}).items():
            out.setdefault(int(item_id), []).append((npc_id, v, it))
    return out


def item_page(site, item_id, sellers, names, factions, rd=None):
    iname, quality, level = names.item(item_id)
    rows = []
    for npc_id, v, it in sorted(sellers, key=lambda s: ((s[2].get("p") or 0), (s[1].get("name") or ""))):
        vname = v.get("name") or "NPC %s" % npc_id
        where = where_html(vname, v.get("loc"), names, npc_id) or '<span class="muted">Not recorded</span>'
        seen = it.get("seenAt") or v.get("seenAt")
        rows.append((None, "", [
            ('<a href="$ROOT$vendor/%s/">%s</a>' % (esc(npc_id), esc(vname)), vname),
            ("%s %s" % (item_cost_html(it, names), limited_tag(it)), it.get("p") or ""),
            (where, names.zone((v.get("loc") or {}).get("m"))), faction_html(npc_id, factions), (esc(date_text(seen)), seen or "")]))
    facts = ['<span class="q%d">%s</span>' % (quality, esc(QUALITY_NAMES[quality] if quality < len(QUALITY_NAMES) else ""))]
    if level and level > 1:
        facts.append("Requires level %d" % level)
    sold = ""
    if sellers:
        on = any(on_map(v.get("loc")) for _, v, _ in sellers)
        sold = '<h2>Sold by %s</h2>\n%s%s' % (
            plural(len(sellers), "vendor"), '<p><a href="$ROOT$map/?item=%d">Show on the map</a></p>\n' % item_id if on else "",
            table("sellers", [Col("Vendor", phone="c-name"), Col("Price", "num", "c-key"), Col("Where", phone="c-full"),
                              Col("Faction", phone="c-sub", info=FACTION_INFO), Col("Last seen", "num", "", num=False)], rows, "vendor",
                  sorted_by=1, label="Vendors that sell it"))
    body = """
<nav class="crumbs"><a href="$ROOT$auction-house/">Auction House</a> &rsaquo; {name}</nav>
<div class="item-head">{icon}<div><h1 class="q{q}">{name}</h1>
<p class="lead">{facts} &middot; <a href="{wdb}/item/{id}" rel="noopener">Details on warcraftdb</a></p></div></div>
{prices}
{sold}
{crafting}
""".format(crafting=item_crafting(rd, item_id) if rd else "", prices=price_box_html(item_id), sold=sold,
           name=esc(iname), q=quality, facts=" &middot; ".join(facts), wdb=WARCRAFTDB, id=item_id,
           icon=icon_html(names, item_id, 56))
    if sellers:
        title, desc = "%s - Where to buy" % iname, "Where to buy %s in WoW Forever: %s, with prices and locations." % (
            iname, "1 vendor" if len(sellers) == 1 else "%d vendors" % len(sellers))
    elif rd and (rd.made_by.get(item_id) or rd.used_in.get(item_id)):
        title, desc = "%s - Prices and recipes" % iname, (
            "Auction house prices for %s in WoW Forever, and the recipes that make or use it." % iname)
    else:
        title, desc = "%s - Auction house prices" % iname, (
            "Auction house prices and price history for %s in WoW Forever: Alliance, Horde and Blackwater." % iname)
    site.write("item/%d/index.html" % item_id, title, body, desc, image=icon_url(names, item_id))


def price_box_html(item_id):
    """The live price box; site/src/pricebox.ts fills it in (prices from api.tradebook.cc)."""
    return ('<section class="price-box" data-item="%d" aria-labelledby="pb-h">'
            '<div class="pb-top"><h2 id="pb-h">Auction house</h2><div class="pb-controls"></div></div>'
            '<p class="market-label" role="status"></p>'
            '<div class="pb-body"><p class="muted">Live prices need JavaScript.</p></div>'
            '</section>' % item_id)


API_URL = os.environ.get("TB_API_URL", "").rstrip("/") or "https://api.tradebook.cc"
# "required": the build fails when the price server's item list can't be read (the Website
# workflow), so a live site never loses the auction house pages; otherwise it goes on without them.
AH_ITEMS = os.environ.get("TB_AH_ITEMS", "").strip().lower()


def auction_items():
    """Items listed at any auction house, in any region, in the last 30 days (the price server's /v1/items: ids
    only), each of which gets a page. An empty set when it can't be read (and TB_AH_ITEMS isn't
    "required") or TB_AH_ITEMS is "off"."""
    if AH_ITEMS == "off":
        return set()
    try:
        req = urllib.request.Request(API_URL + "/v1/items?region=all", headers={"User-Agent": "tradebook-site-build"})
        with urllib.request.urlopen(req, timeout=30) as r:
            ids = {int(i) for i in json.load(r)["items"]}
        if len(ids) < 100:
            raise ValueError("only %d items" % len(ids))
        return ids
    except Exception as e:  # noqa: BLE001 - any failure means no list
        if AH_ITEMS == "required":
            sys.exit("auction house item list (%s/v1/items): %s" % (API_URL, e))
        print("warning: no auction house item list (%s); item pages for professions only" % e, file=sys.stderr)
        return set()


def priced_items(rd, items_sold, auction=()):
    """Items with a page: sold by a vendor, made or used by a profession recipe, or listed at an
    auction house (auction: from auction_items())."""
    ids = set(items_sold) | set(auction)
    for rid, r in rd.recipes.items():
        if rd.skill_line(rid) not in PROFESSIONS:
            continue
        if r[1]:
            ids.add(r[1])
        ids.update(r[4][i] for i in range(0, len(r[4]), 2))
    return {i for i in ids if i in rd.names.items}


def search_index(out, vendors, items_sold, names, trainers=None, rd=None):
    """data/search-index.js: window.TB_INDEX = [[kind, id, name, detail, quality], ...]. A script
    (not JSON) so search also works with the site opened from disk. Also data/items/<id mod 50>.json:
    names for the few items a short live list shows, without loading the whole index."""
    rows = []
    shards = [{} for _ in range(50)]
    recipe_items = {i for r, i in rd.recipe_item.items() if rd.skill_line(r) in PROFESSIONS} if rd else set()
    for npc_id, v in vendors.items():
        loc = v.get("loc") or {}
        rows.append(["v", int(npc_id), v.get("name") or "", names.zone(loc.get("m")) if loc else "", -1])
    for npc_id, t in (trainers or {}).items():
        loc = t.get("loc") or {}
        rows.append(["t", int(npc_id), t.get("name") or "", "%s trainer%s" % (
            PROFESSIONS.get(t.get("skill"), ""), (" · " + names.zone(loc.get("m"))) if loc else ""), -1])
    for item_id in sorted(rd.paged if rd else items_sold):
        iname, quality, _ = names.item(item_id)
        sellers = items_sold.get(item_id, [])
        if sellers:
            detail = "%d vendor%s" % (len(sellers), "" if len(sellers) == 1 else "s")
        elif rd.made_by.get(item_id):
            detail = "Crafted"
        elif rd.used_in.get(item_id):
            detail = "Reagent"
        else:
            detail = "Auction house"
        flags = 0  # for the auction house page's item types (site/src/browse.ts)
        if rd:
            if any(rd.skill_line(r) in PROFESSIONS for r in rd.used_in.get(item_id, [])):
                flags |= 1
            if any(rd.skill_line(r) in PROFESSIONS for r in rd.made_by.get(item_id, [])):
                flags |= 2
            if item_id in recipe_items:
                flags |= 4
        row = ["i", item_id, iname, detail, quality, names.icon(item_id) if SHOW_ICONS else ""]
        rows.append(row + [flags] if flags else row)
        shards[item_id % 50][item_id] = [iname, quality, names.icon(item_id) if SHOW_ICONS else ""]
    for rid, r in (rd.recipes.items() if rd else []):
        sk = rd.skill_line(rid)
        if sk in PROFESSIONS:
            q = names.item(r[1])[1] if r[1] else 1
            rows.append(["r", rid, r[0], "%s recipe" % PROFESSIONS[sk], q,
                         names.icon(r[1]) if (SHOW_ICONS and r[1]) else ""])
    rows.sort(key=lambda r: (r[2].lower(), r[0]))
    path = out / "data" / "search-index.js"
    path.parent.mkdir(parents=True, exist_ok=True)
    (out / "data" / "items").mkdir(exist_ok=True)
    for k, shard in enumerate(shards):
        (out / "data" / "items" / ("%d.json" % k)).write_text(json.dumps(shard, ensure_ascii=False, separators=(",", ":")),
                                                              encoding="utf-8", newline="\n")
    path.write_text("window.TB_INDEX=" + json.dumps(rows, ensure_ascii=False, separators=(",", ":")) + ";\n",
                    encoding="utf-8", newline="\n")


def base36(n):
    digits = "0123456789abcdefghijklmnopqrstuvwxyz"
    out = ""
    while True:
        n, r = divmod(n, 36)
        out = digits[r] + out
        if not n:
            return out


def addon_items(items, auction):
    """Tradebook/Data/WebItems.lua: the IDs of the items with a page here, for the addon (it shows
    its price history link only for them; Core/Web.lua Web.HasPage). Written with --addon-items
    when a release is prepared, and only with the auction house list, so a build without it
    never ships a short list."""
    if not auction:
        sys.exit("--addon-items needs the price server's item list (TB_AH_ITEMS=required)")
    ids = sorted(items)
    gaps, last = [], 0
    for i in ids:
        gaps.append(base36(i - last))
        last = i
    path = ROOT / "Tradebook" / "Data" / "WebItems.lua"
    path.write_text(
        "-- Tradebook/Data/WebItems.lua\n"
        "-- PURE. GENERATED by scripts/build_site.py --addon-items; do not edit by hand.\n"
        "-- The %d items with a page on tradebook.cc on %s (UTC): sorted item IDs,\n"
        "-- each the gap from the one before in base 36. Core/Web.lua Web.HasPage reads it.\n"
        "local _, ns = ...\n"
        "ns.WebItems = \"%s\"\n" % (len(ids), datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d"),
                                         ",".join(gaps)),
        encoding="utf-8", newline="\n")
    print("addon: %d items with a page -> %s" % (len(ids), path.relative_to(ROOT)))


def item_links(site, out, items):
    """/i/<id>: the short address Tradebook (in game) links to for an item's prices. It forwards to
    the item's page, keeping ?h=<house>; items without a page (no profession, vendor or auction house listing) get a
    note and the search. Cloudflare Pages serves i/index.html for every /i/<id> (the _redirects
    rewrite); data/item-links.js maps item IDs to pages."""
    links = {item_id: "item/%d/" % item_id for item_id in items}
    path = out / "data" / "item-links.js"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("window.TB_ITEM_LINKS=" + json.dumps({str(k): v for k, v in sorted(links.items())},
                                                          separators=(",", ":")) + ";\n",
                    encoding="utf-8", newline="\n")
    site.write("i/index.html", "Item prices", """
<h1>Item prices</h1>
<p class="lead" id="i-note">Looking up this item&hellip;</p>
<p class="actions"><a class="button ghost" href="$ROOT$">Home</a></p>
<script src="$ROOT$data/item-links.js"></script>
<script>
(function () {
  var m = window.location.pathname.match(/[/]i[/]([0-9]+)/);
  var to = m && window.TB_ITEM_LINKS && window.TB_ITEM_LINKS[m[1]];
  if (to) { window.location.replace("$ROOT$" + to + window.location.search); return; }
  document.getElementById("i-note").textContent = m
    ? "Tradebook has pages for items that professions use, vendors sell or the auction house lists, and this isn't one of them yet."
    : "Add an item number to the address, like /i/2589.";
})();
</script>
""", root="/", listed=False)
    (out / "_redirects").write_text("/i/:id /i/ 200\n", encoding="utf-8", newline="\n")
    return len(links)


def item_crafting(rd, item_id):
    """'Made by' and 'Used in' recipe lists for an item page."""
    out = []
    for title, ids in (("Made by", rd.made_by.get(item_id, [])), ("Used in", rd.used_in.get(item_id, []))):
        ids = [r for r in ids if rd.skill_line(r) in PROFESSIONS]
        if ids:
            out.append('<h2>%s %s</h2><ul class="plain-list">%s</ul>' % (
                title, plural(len(ids), "recipe"), "".join(
                    '<li><a href="$ROOT$recipe/%d/">%s</a> <span class="muted">%s</span></li>' % (
                        r, esc(rd.recipes[r][0]), esc(PROFESSIONS[rd.skill_line(r)]))
                    for r in sorted(ids, key=lambda r: rd.recipes[r][0])[:60])))
    return "".join(out)


def search_page(site):
    """/search/: site/src/search.ts lists what the header's search box finds."""
    body = """
<div class="search-page">
<h1>Search</h1>
<p class="tb-count muted" role="status"></p>
<div class="search-out"></div>
</div>
<noscript><p>Search needs JavaScript. You can still browse the <a href="$ROOT$vendors/">vendors</a> and
<a href="$ROOT$recipes/">professions</a>.</p></noscript>
"""
    site.write("search/index.html", "Search", body, "Search WoW Forever's items, vendors, trainers and recipes, with auction prices.")


def browse_page(site):
    """/auction-house/: everything one house has listed (site/src/browse.ts, the server's /v1/browse)."""
    body = """
<h1>Auction House</h1>
<p class="lead">Every item listed right now.</p>
<div class="browse">
<p class="market-label" role="status"></p>
<div class="tb-tools" data-table="browse-table">
%s
<select aria-label="Item type"><option value="">All items</option><option value="reagents">Reagents</option>
<option value="crafted">Crafted items</option><option value="recipes">Recipes</option></select>
<div class="browse-houses"></div>
<span class="tb-count" role="status"></span></div>
<p class="browse-msg muted" hidden></p>
<div class="browse-out"><noscript><p>Live prices need JavaScript.</p></noscript></div>
</div>
""" % name_filter("Item name")
    site.write("auction-house/index.html", "Auction House", body,
               "Every item on WoW Forever's auction houses: market price, lowest price, amount listed and 24-hour change.")


def changelog_inline(text):
    """One line of CHANGELOG Markdown as HTML: **bold**, `code` and [text](https://...) links."""
    h = esc(text)
    codes = []
    h = re.sub(r"`(.+?)`", lambda m: codes.append(m.group(1)) or "\0%d\0" % (len(codes) - 1), h)
    h = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", h)
    h = re.sub(r"\[([^\]]+)\]\((https?://[^)\s]+)\)", r'<a href="\2" rel="noopener">\1</a>', h)
    return re.sub(r"\0(\d+)\0", lambda m: "<code>%s</code>" % codes[int(m.group(1))], h)


def changelog_section(version):
    """The CHANGELOG section of `version` as simple HTML: ### headings, a line that is only
    **bold** as a sub-heading, - bullets (indented ones nested), paragraphs, and inline Markdown."""
    text = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    m = re.search(r"^## %s\s*$(.*?)(?=^## |\Z)" % re.escape(version), text, re.M | re.S)
    if not m:
        return ""
    out, depth, para = [], 0, []

    def close_para():
        if para:
            out.append("<p>%s</p>" % changelog_inline(" ".join(para)))
            para.clear()

    def set_depth(d):
        nonlocal depth
        while depth < d:
            out.append("<ul>")
            depth += 1
        while depth > d:
            out.append("</li></ul>")
            depth -= 1

    for raw in m.group(1).strip().splitlines():
        line = raw.rstrip()
        stripped = line.strip()
        bullet = re.match(r"^(\s*)[-*] (.*)$", line)
        if not stripped:
            close_para()
            continue
        if bullet:
            close_para()
            level = 1 + len(bullet.group(1).expandtabs(2)) // 2
            level = min(level, depth + 1)
            if level > depth:
                set_depth(level)
            else:
                set_depth(level)
                out.append("</li>")
            out.append("<li>%s" % changelog_inline(bullet.group(2)))
            continue
        if depth and line.startswith(" "):
            out.append(" " + changelog_inline(stripped))  # a bullet's continuation line
            continue
        set_depth(0)
        if stripped.startswith("#"):
            close_para()
            out.append("<h3>%s</h3>" % changelog_inline(stripped.lstrip("#").strip()))
        elif re.fullmatch(r"\*\*[^*]+\*\*", stripped):
            close_para()
            out.append('<h4>%s</h4>' % changelog_inline(stripped[2:-2]))
        else:
            para.append(stripped)
    close_para()
    set_depth(0)
    return "\n".join(out)


def trainer_counts():
    t = load_json(RESEARCH / "community_trainers.json")
    t = {k: v for k, v in t.items() if isinstance(v, dict)}
    return len(t), sum(len(v.get("services") or []) for v in t.values())


def disenchant_count():
    text = (ROOT / "Tradebook" / "Data" / "CommunityDisenchants.lua").read_text(encoding="utf-8")
    return sum(int(n) for n in re.findall(r"^\[\d+\]=\{n=(\d+)", text, re.M))


def recipe_count():
    """Recipes the site lists (named, not hidden: the same set as the Recipes pages)."""
    recipes = load_json(RESEARCH / "site_game_data.json").get("recipes", {})
    return sum(1 for v in recipes.values() if v and v[0] and not (len(v) > 7 and v[7]))


# Line icons for the feature cards (simple shapes drawn here, no icon library or game art).
ICONS = {
    "window": '<svg viewBox="0 0 24 24"><rect x="3" y="4" width="18" height="16" rx="2"/><path d="M3 9h18M9 9v11"/></svg>',
    "alts": '<svg viewBox="0 0 24 24"><circle cx="9" cy="8" r="3.2"/><path d="M3 20c.6-3.6 3-5.5 6-5.5s5.4 1.9 6 5.5"/>'
            '<circle cx="17" cy="9" r="2.6"/><path d="M16.5 14.6c2.3.3 3.9 2 4.4 4.9"/></svg>',
    "map": '<svg viewBox="0 0 24 24"><path d="M12 21s-6.5-6.2-6.5-11a6.5 6.5 0 0 1 13 0c0 4.8-6.5 11-6.5 11z"/>'
           '<circle cx="12" cy="10" r="2.4"/></svg>',
    "share": '<svg viewBox="0 0 24 24"><circle cx="6" cy="12" r="2.6"/><circle cx="18" cy="6" r="2.6"/><circle cx="18" cy="18" r="2.6"/>'
             '<path d="M8.4 10.8l7.2-3.6M8.4 13.2l7.2 3.6"/></svg>',
    "tree": '<svg viewBox="0 0 24 24"><circle cx="12" cy="4.5" r="2"/><circle cx="6" cy="19.5" r="2"/><circle cx="18" cy="19.5" r="2"/>'
            '<path d="M12 6.5v5M12 11.5c-4 0-6 2-6 6M12 11.5c4 0 6 2 6 6"/></svg>',
    "level": '<svg viewBox="0 0 24 24"><path d="M4 18l5-5 4 4 7-8"/><path d="M15 9h5v5"/></svg>',
}

FEATURES = [
    ("window", "A better Professions window",
     "Replaces the default window, with search, filters, Craft All and skill-up ranges. Switch back any time."),
    ("alts", "Every alt in one place",
     "Every character's professions, recipes, bags and bank, and a \"who can craft it?\" search across them."),
    ("map", "Where to get every recipe",
     "Trainers, vendors, mob drops and quests, checked for Forever, with waypoints to the nearest one."),
    ("coin", "Auction house prices",
     "A Scan tab reads every price in about a minute, shown in tooltips and used for craft cost and profit."),
    ("tree", "Reagent trees",
     "What each recipe needs, which of your characters have it, and the nearest vendor selling the rest."),
    ("level", "Level up faster",
     "A leveling plan to your skill cap, shopping lists, and the nearest trainer for your next rank."),
]


GROWTH_COLORS = {"vendors": "#CF7E3C", "trainers": "#2FAE93"}  # validated (dataviz) on the dark surface


def release_history(vendor_count, trainer_count, version, date):
    """[(date, version, vendors, trainers)], one point per day (the day's last release), from the
    counts each release's CHANGELOG section names ("759 vendors", "202 trainers") and the tag
    dates. A count a release doesn't name was unchanged (carried forward). Ends with today's data."""
    text = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    counts = {}
    for sec in re.split(r"^## ", text, flags=re.M)[1:]:
        v = sec.split("\n", 1)[0].strip()
        vm = re.search(r"(\d[\d,]*) vendors", sec)
        tm = re.search(r"(\d[\d,]*) trainers", sec)
        counts[v] = (int(vm.group(1).replace(",", "")) if vm else None,
                     int(tm.group(1).replace(",", "")) if tm else None)
    try:
        refs = subprocess.run(["git", "for-each-ref", "refs/tags", "--sort=creatordate",
                               "--format=%(refname:short) %(creatordate:short)"], cwd=ROOT, capture_output=True,
                              text=True, timeout=30).stdout.split("\n")
    except (OSError, subprocess.SubprocessError):
        refs = []
    points, last_v, last_t = {}, None, None
    for line in refs:
        if " " not in line:
            continue
        tag, day = line.split(" ", 1)
        cv, ct = counts.get(tag, (None, None))
        last_v = cv if cv is not None else last_v
        last_t = ct if ct is not None else last_t
        if last_v is not None and last_t is not None and (cv is not None or ct is not None):
            points[day] = (day, tag, last_v, last_t)
    points[date] = (date, version, vendor_count, trainer_count)
    return [points[d] for d in sorted(points)]


def growth_chart(history):
    """An SVG line chart (vendors and trainers over time, one y axis), a legend, direct end
    labels, a hover/keyboard crosshair (static/site.js, [data-chart]) and a table view."""
    if len(history) < 2:
        return ""
    W, H, L, R, T, B = 1000, 300, 48, 120, 16, 34
    days = [datetime.date.fromisoformat(p[0]) for p in history]
    d0, d1 = days[0], days[-1]
    span = max((d1 - d0).days, 1)
    top = max(max(p[2], p[3]) for p in history)
    step = 200 if top > 600 else 100
    ymax = ((top // step) + 1) * step

    def x(d):
        return L + (W - L - R) * (d - d0).days / span

    def y(v):
        return T + (H - T - B) * (1 - v / ymax)

    grid = "".join('<line class="grid" x1="%d" x2="%d" y1="%.1f" y2="%.1f"/><text class="axis" x="%d" y="%.1f" '
                   'text-anchor="end">%d</text>' % (L, W - R, y(v), y(v), L - 8, y(v) + 4, v)
                   for v in range(0, ymax + 1, step))
    ticks = sorted({0, len(days) // 2, len(days) - 1})
    xlabels = "".join('<text class="axis" x="%.1f" y="%d" text-anchor="middle">%s</text>' % (
        x(days[i]), H - 10, days[i].strftime("%b %d")) for i in ticks)
    lines, dots, labels = [], [], []
    for key, idx, name in (("vendors", 2, "Vendors"), ("trainers", 3, "Trainers")):
        pts = " ".join("%.1f,%.1f" % (x(days[i]), y(p[idx])) for i, p in enumerate(history))
        lines.append('<polyline class="series" points="%s" stroke="%s"/>' % (pts, GROWTH_COLORS[key]))
        dots.append("".join('<circle cx="%.1f" cy="%.1f" r="4" fill="%s" class="dot"/>' % (
            x(days[i]), y(p[idx]), GROWTH_COLORS[key]) for i, p in enumerate(history)))
        last = history[-1]
        labels.append('<text class="end-label" x="%.1f" y="%.1f">%s %s</text>' % (
            x(days[-1]) + 10, y(last[idx]) + 4, name, "{:,}".format(last[idx])))
    data = json.dumps([{"x": round(x(days[i]), 1), "date": days[i].strftime("%b %d, %Y"), "version": p[1],
                        "vendors": p[2], "trainers": p[3]} for i, p in enumerate(history)])
    rows = "".join("<tr><td>%s</td><td>%s</td><td class=\"num\">%s</td><td class=\"num\">%s</td></tr>" % (
        esc(datetime.date.fromisoformat(p[0]).strftime("%b %d, %Y")), esc(p[1]), "{:,}".format(p[2]), "{:,}".format(p[3]))
        for p in reversed(history))
    return """
<div class="chart" data-chart='{data}' data-top="{t}" data-bottom="{b}">
  <div class="legend"><span><i style="background:{cv}"></i>Vendors</span><span><i style="background:{ct}"></i>Trainers</span></div>
  <div class="chart-plot">
    <svg viewBox="0 0 {W} {H}" role="img" aria-label="Vendors and trainers in Tradebook's data at each release" tabindex="0">
      {grid}{xlabels}{lines}{dots}{labels}
      <line class="crosshair" x1="0" x2="0" y1="{t}" y2="{b}" hidden/>
    </svg>
    <div class="chart-tip" hidden></div>
  </div>
  <details class="chart-table"><summary>Show as a table</summary>
    <table class="list"><thead><tr><th>Date</th><th>Release</th><th class="num">Vendors</th><th class="num">Trainers</th></tr></thead>
    <tbody>{rows}</tbody></table>
  </details>
</div>
""".format(data=esc(data), t=T, b=H - B, cv=GROWTH_COLORS["vendors"], ct=GROWTH_COLORS["trainers"], W=W, H=H,
           grid=grid, xlabels=xlabels, lines="".join(lines), dots="".join(dots), labels="".join(labels), rows=rows)


TOOLS = [
    ("disenchanting/", "flask", "Disenchanting", "What items break down into"),
    ("character/", "alts", "Character lookup", "Anyone's professions and recipes"),
]
TOOL_ICONS = {
    "map": '<svg viewBox="0 0 24 24"><path d="M9 4 3 6v14l6-2 6 2 6-2V4l-6 2-6-2z"/><path d="M9 4v14M15 6v14"/></svg>',
    "coin": '<svg viewBox="0 0 24 24"><ellipse cx="12" cy="7" rx="7" ry="3"/><path d="M5 7v5c0 1.7 3.1 3 7 3s7-1.3 7-3V7"/>'
            '<path d="M5 12v5c0 1.7 3.1 3 7 3s7-1.3 7-3v-5"/></svg>',
    "flask": '<svg viewBox="0 0 24 24"><path d="M9 3h6M10 3v6l-5 9a2 2 0 0 0 1.8 3h10.4a2 2 0 0 0 1.8-3l-5-9V3M7.5 14h9"/></svg>',
}
ARROW = '<svg class="arrow" viewBox="0 0 12 12" aria-hidden="true"><path d="m2 4 4 4 4-4"/></svg>'
SEARCH_ICON = ('<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="6.5"/>'
               '<path d="m16 16 4.5 4.5"/></svg>')


def nav_links(links):
    return "<ul>%s</ul>" % "".join('<li><a href="%s">%s</a></li>' % (
        href if href.startswith("http") else "$ROOT$" + href, text) for href, text in links)


def nav_html():
    """The menu: each section's label goes to its page and a small button beside it opens its panel
    (site/src/nav.ts); a section without a page of its own opens the panel from its label. Only pages
    that exist are listed. The links are the same on every page; Site.write marks the current one."""
    close = '<button type="button" class="panel-x" aria-label="Close">&times;</button>'

    def group(title, skills):
        return "<div><h3>%s</h3>%s</div>" % (title, nav_links([
            (prof_href(s), prof_icon(s) + PROFESSIONS[s]) for s in skills]))

    profs = "".join(group(title, skills) for title, skills in PROF_GROUPS) + "<div><h3>Tools</h3>%s</div>" % nav_links(
        [(href, name) for href, _, name, _ in TOOLS])
    world = nav_links([("vendors/", "Vendors"), ("trainers/", "Trainers"), ("map/", "Map"), ("blackwater/", "Blackwater"),
                       ("limited/", "Limited stock")])
    addon = nav_links([("addon/", "Features"), (CURSEFORGE, "Download"), ("changelog/", "Changelog"), ("contribute/", "Contribute"),
                       ("gaps/", "Help fill the gaps")])

    def arrow(key, name):
        return ('<button type="button" class="sec-arrow" aria-expanded="false" aria-controls="np-%s" aria-label="%s menu">%s</button>'
                % (key, name, ARROW))
    return ('<ul><li class="sec" data-s="ah"><a href="$ROOT$auction-house/"><span>Auction House</span></a></li>'
            '<li class="sec" data-s="prof"><a href="$ROOT$recipes/"><span>Professions</span></a>' + arrow("prof", "Professions")
            + '<div class="panel" id="np-prof" hidden>' + close + '<div class="panel-cols">' + profs + '</div></div></li>'
            '<li class="sec" data-s="world"><button type="button" class="sec-open" aria-expanded="false" aria-controls="np-world">'
            '<span>World</span>' + ARROW + '</button><div class="panel one" id="np-world" hidden>' + close + world + '</div></li>'
            '<li class="sec" data-s="addon"><a href="$ROOT$addon/"><span>Addon</span></a>' + arrow("addon", "Addon")
            + '<div class="panel one" id="np-addon" hidden>' + close + addon + '</div></li></ul>')


# The menu section each address belongs to (its first folder).
SECTION_OF = {"auction-house": "ah", "item": "ah", "recipes": "prof", "recipe": "prof", "disenchanting": "prof", "character": "prof",
              "vendors": "world", "vendor": "world", "trainers": "world", "trainer": "world", "train": "world", "map": "world",
              "blackwater": "world", "limited": "world", "addon": "addon", "changelog": "addon", "contribute": "addon", "gaps": "addon"}


def prof_tiles():
    """Every profession as a tile, grouped, then the tools (the home and Professions pages)."""
    out = []
    for title, skills in PROF_GROUPS:
        out.append('<h2>%s</h2><ul class="tiles">%s</ul>' % (title, "".join(
            '<li><a class="tile" href="$ROOT$%s">%s<b>%s</b></a></li>' % (prof_href(s), prof_icon(s, 36), PROFESSIONS[s]) for s in skills)))
    out.append('<h2>Tools</h2><ul class="tiles">%s</ul>' % "".join(
        '<li><a class="tile" href="$ROOT$%s">%s<span><b>%s</b><small>%s</small></span></a></li>' % (
            href, TOOL_ICONS.get(icon) or ICONS[icon], name, esc(text)) for href, icon, name, text in TOOLS))
    return "".join(out)


ADDON_SHOT = SITE / "static" / "img" / "addon.png"  # a real screenshot; the pages go without until there is one


def shot_html():
    return ('<img class="shot" src="$ROOT$static/img/addon.png" alt="Tradebook\'s Professions window in the game" loading="lazy">'
            if ADDON_SHOT.exists() else "")


def home(site, rd):
    """The home page: search, live prices, the professions and tools, then the addon."""
    uses = {}
    for item_id, rids in rd.used_in.items():
        n = sum(1 for r in rids if rd.skill_line(r) in PROFESSIONS)
        if n and item_id not in rd.items_sold and item_id in rd.names.items:
            uses[item_id] = n
    # The reagents most recipes use; a few spare, for houses that don't have one listed.
    reagents = sorted(uses, key=lambda i: (-uses[i], i))[:20]
    body = """
<section class="home-search">
  <h1>Prices, recipes and vendors</h1>
  <p class="lead">For every profession in WoW Forever.</p>
  <form class="search" action="$ROOT$search/" role="search">
    <label for="home-q" class="visually-hidden">Search items, recipes, vendors and trainers</label>
    {search_icon}
    <input id="home-q" name="q" type="search" placeholder="Search items, recipes, vendors" autocomplete="off" spellcheck="false">
    <ul class="hits" hidden></ul>
  </form>
</section>
<section class="live" aria-label="Live prices">
  <div class="live-head"><p class="market-label" role="status"></p><div class="browse-houses"></div></div>
  <div class="live-grid">
    <div class="card live-list" data-live="listed"><div class="live-title"><h2>Most listed</h2><a href="$ROOT$auction-house/">View all</a></div>
      <div class="live-out"><noscript>Live prices need JavaScript.</noscript></div></div>
    <div class="card live-list" data-live="reagents" data-items="{reagents}"><div class="live-title"><h2>Common reagents</h2><a href="$ROOT$auction-house/?show=reagents">View all</a></div>
      <div class="live-out"></div></div>
  </div>
</section>
{tiles}
<section class="card addon-strip" id="features">
  <div><h2>The Tradebook addon</h2><p>Recipes, alts, prices and waypoints in the game.</p>
  <p class="actions"><a class="button" href="{cf}" rel="noopener">Download</a><a class="button ghost" href="$ROOT$addon/">Features</a></p></div>
  {shot}
</section>
""".format(cf=CURSEFORGE, search_icon=SEARCH_ICON, reagents=",".join(map(str, reagents)), tiles=prof_tiles(), shot=shot_html())
    site.write("index.html", "Tradebook - Prices, recipes and vendors for WoW Forever", body,
               "Search every WoW Forever item with live auction prices, every profession recipe with craft cost, "
               "and every vendor and trainer. Plus Tradebook, the profession addon.")


def addon_page(site):
    """/addon/: what the addon does."""
    body = """
<h1>The Tradebook addon</h1>
<p class="lead">A better Professions window for WoW Forever, free and open source.</p>
<p class="actions"><a class="button" href="%s" rel="noopener">Download on CurseForge</a>
<a class="button ghost" href="$ROOT$changelog/">Changelog</a></p>
%s
<div class="cards">%s</div>
""" % (CURSEFORGE, shot_html(), "".join('<div class="card">%s<h3>%s</h3><p class="muted">%s</p></div>' % (
        TOOL_ICONS.get(i) or ICONS[i], esc(name), esc(text)) for i, name, text in FEATURES))
    site.write("addon/index.html", "The Tradebook addon", body,
               "Tradebook for WoW Forever: a better Professions window, every alt's recipes, auction prices and waypoints.")


def changelog_page(site):
    """Every release in CHANGELOG.md, newest first."""
    text = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    versions = re.findall(r"^## (v\d[^\s]*)", text, re.M)
    parts = []
    for v in versions:
        html_part = changelog_section(v)
        if html_part:
            parts.append('<section id="%s"><h2>%s</h2>%s</section>' % (esc(v), esc(v), html_part))
    body = """
<h1>Changelog</h1>
<p class="lead">Every Tradebook release, newest first.</p>
<div class="changelog prose">{parts}</div>
""".format(parts="".join(parts))
    site.write("changelog/index.html", "Changelog", body, "Every Tradebook release and what changed.")


PROFESSIONS = {171: "Alchemy", 164: "Blacksmithing", 185: "Cooking", 333: "Enchanting", 202: "Engineering",
               129: "First Aid", 356: "Fishing", 182: "Herbalism", 165: "Leatherworking", 186: "Mining",
               393: "Skinning", 197: "Tailoring"}
PROF_GROUPS = [("Crafting", [171, 164, 333, 202, 165, 197]), ("Gathering", [182, 186, 393]), ("Secondary", [185, 129, 356])]
# The game's own profession icons, from Blizzard's icon server like the item icons.
PROF_ICONS = {171: "trade_alchemy", 164: "trade_blacksmithing", 333: "trade_engraving", 202: "trade_engineering",
              165: "inv_misc_armorkit_17", 197: "trade_tailoring", 182: "spell_nature_naturetouchgrow", 186: "trade_mining",
              393: "inv_misc_pelt_wolf_01", 185: "inv_misc_food_15", 129: "spell_holy_sealofsacrifice", 356: "trade_fishing"}
NO_RECIPES = set()  # professions without a recipe page, filled by main(): they go to "where to train"


def prof_href(skill):
    return "%s/%s/" % ("train" if skill in NO_RECIPES else "recipes", PROF_SLUG[skill])


def prof_icon(skill, size=24):
    if not SHOW_ICONS:
        return ""
    return '<img class="icon" src="%s" width="%d" height="%d" alt="" loading="lazy">' % (ICON_URL % (36, PROF_ICONS[skill]), size, size)
# Crafting trainers come in tiers (Core/Trainers.lua, Trainers.TIERED): a trainer that teaches a
# higher rank only trains you once your skill reaches that rank's requirement.
TIERED = {164, 165, 171, 197, 202, 333}
RANKS = ["Apprentice", "Journeyman", "Expert", "Artisan", "Master"]
RANK_SKILL = {"Apprentice": 0, "Journeyman": 50, "Expert": 125, "Artisan": 200}


def parse_service(line):
    """One service: 'name|subText|type|level|skill req|cost|prof' (the addon's form) or the same
    fields as a list (community_trainers.json) -> dict (type is the scanner's own state, unused)."""
    f = list(line) if isinstance(line, (list, tuple)) else line.split("|")
    f = [str(x) for x in f] + [""] * 7
    skill = re.search(r"(\d+)\s*$", f[4] or "")
    rank = next((r for r in RANKS if (f[0] or "").startswith(r + " ")), None)
    return {"name": f[0], "sub": f[1], "level": int(f[3]) if f[3].strip().isdigit() else 0,
            "skill": int(skill.group(1)) if skill else 0, "cost": int(f[5]) if f[5].strip().isdigit() else None,
            "rank": rank}


def trainer_info(t):
    """(services, rank-ups, highest rank, skill it trains from or None when it trains anyone)."""
    raw = t.get("services") or []
    services = [parse_service(s) for s in (raw.values() if isinstance(raw, dict) else raw)]
    ranks = [s for s in services if s["rank"]]
    highest = max((s["rank"] for s in ranks), key=RANKS.index, default=None)
    trains_from = None
    if t.get("skill") in TIERED and highest and highest != "Apprentice":
        hs = next(s for s in ranks if s["rank"] == highest)
        trains_from = hs["skill"] or RANK_SKILL.get(highest)
    return services, ranks, highest, trains_from


def trainer_page(site, npc_id, t, names, factions, rd=None):
    name = t.get("name") or "NPC %s" % npc_id
    prof = PROFESSIONS.get(t.get("skill"), "Profession")
    services, ranks, highest, trains_from = trainer_info(t)
    recipes = sorted((s for s in services if not s["rank"]), key=lambda s: (s["skill"], s["name"]))
    if trains_from:
        rule = "Trains you from %s skill %d." % (esc(prof), trains_from)
    else:
        rule = "Trains anyone."
    rank_rows = [(None, "", [esc(s["name"]), s["skill"] or 0, s["level"] or "",
                             (money_html(s["cost"]) if s["cost"] else "&ndash;", s["cost"] or "")])
                 for s in sorted(ranks, key=lambda s: RANKS.index(s["rank"]))]
    link_of = {}
    if rd:
        for rid, r in rd.recipes.items():
            if rd.skill_line(rid) == t.get("skill"):
                link_of.setdefault(r[0], rid)

    def recipe_name(n):
        rid = link_of.get(n)
        return '<a href="$ROOT$recipe/%d/">%s</a>' % (rid, esc(n)) if rid else esc(n)
    recipe_rows = [(s["name"], "", [
        (recipe_name(s["name"]) + ((' <span class="muted">(%s)</span>' % esc(s["sub"])) if s["sub"] else ""), s["name"]),
        s["skill"] or "", (money_html(s["cost"]) if s["cost"] else '<span class="muted">free</span>', s["cost"] or 0)]) for s in recipes]
    body = """
<nav class="crumbs"><a href="$ROOT$trainers/">Trainers</a> &rsaquo; <a href="$ROOT$train/{slug}/">{prof}</a> &rsaquo; {name}</nav>
<h1>{name}</h1>
<p class="lead">{prof} trainer. {rule}</p>
<div class="npc-facts">{faction}<span>{where}</span></div>
{ranks}
<h2>Recipes taught</h2>
{recipes}
<p class="muted small">Last seen {seen} &middot; {conf} &middot; <a href="{wdb}/npc/{id}" rel="noopener">Details on warcraftdb</a></p>
""".format(prof=esc(prof), slug=PROF_SLUG.get(t.get("skill"), ""), name=esc(name), where=where_html(name, t.get("loc"), names, npc_id),
           faction=faction_html(npc_id, factions) + FACTION_INFO, rule=rule,
           ranks=("<h2>Ranks</h2>" + table("ranks", [Col("Rank", phone="c-name"), Col("Skill", "num", "c-sub"), Col("Level", "num", "c-key2"),
                                                       Col("Cost", "num", "c-key")], rank_rows, "rank", sorted_by=1, label="Ranks")) if rank_rows else "",
           recipes=table("recipes", [Col("Recipe", phone="c-name"), Col("Skill", "num", "c-sub"), Col("Cost", "num", "c-key")], recipe_rows, "recipe",
                         sorted_by=1, tools=name_filter("Filter recipes") if len(recipes) > 12 else "", empty="No recipes, only ranks.", label="Recipes taught"),
           seen=esc(date_text(t.get("seenAt"))), conf=confirmed_text(int(t.get("confirmations") or 0)), wdb=WARCRAFTDB, id=esc(npc_id))
    site.write("trainer/%s/index.html" % npc_id, "%s - %s trainer" % (name, prof), body,
               "What %s teaches in WoW Forever: %s ranks and recipes, costs and skill needed." % (name, prof))


def trainers_index(site, trainers, names, factions):
    rows, seen = [], set()
    for npc_id, t in sorted(trainers.items(), key=lambda kv: (kv[1].get("name") or "").lower()):
        skill = t.get("skill")
        seen.add(skill)
        prof = PROFESSIONS.get(skill, "Other")
        _, _, highest, trains_from = trainer_info(t)
        loc = t.get("loc") or {}
        zone = names.zone(loc.get("m")) if loc else ""
        name = t.get("name") or npc_id
        rows.append(("%s %s %s" % (name, zone, prof), "%s p%s" % (faction_kinds(npc_id, factions), skill), [
            '<a href="$ROOT$trainer/%s/">%s</a>' % (esc(npc_id), esc(name)), esc(prof), esc(zone),
            (esc(highest or ""), RANKS.index(highest) if highest else ""), (str(trains_from) if trains_from else "Anyone", trains_from or 0),
            faction_html(npc_id, factions)]))
    body = """
<h1>Trainers</h1>
<p class="lead">Who teaches each profession, and where they stand.</p>
%s""" % table("trainer-table", [
        Col("Trainer", phone="c-name"), Col("Profession", phone="c-key"), Col("Zone", phone="c-sub"),
        Col("Teaches up to", "num", "", num=False), Col("From skill", "num", "", num=False, info=info(
            "from", "What “from skill” means", "A crafting trainer only trains you once your skill reaches the highest rank they teach.")),
        Col("Faction", phone="c-key2", info=FACTION_INFO)], rows, "trainer",
        tools=name_filter("Trainer or zone") + kind_select("All professions", [
            ("p%s" % s, PROFESSIONS[s]) for s in sorted(seen & set(PROFESSIONS), key=PROFESSIONS.get)]) + faction_buttons(), label="Trainers")
    site.write("trainers/index.html", "Trainers", body, "Every profession trainer in Tradebook's community data.")


def lua_table_rows(path, pattern):
    return re.findall(pattern, (ROOT / "Tradebook" / "Data" / path).read_text(encoding="utf-8"), re.M)


def disenchant_page(site, names):
    bands = {}
    for cls, q, lo, hi, _sub, _skill, band in lua_table_rows(
            "DisenchantBands.lua", r"^\{(\d+),(\d+),(\d+),(\d+),(-?\d+),(\d+),(\d+)\},"):
        bands.setdefault(int(band), []).append((int(cls), int(q), int(lo), int(hi)))
    text = (ROOT / "Tradebook" / "Data" / "CommunityDisenchants.lua").read_text(encoding="utf-8")
    results = []
    for band, n, players, mats in re.findall(r"^\[(\d+)\]=\{n=(\d+),players=(\d+),mats=\{(.*)\}\},$", text, re.M):
        mat_rows = []
        for item_id, t, q, lo, hi in re.findall(r"\[(\d+)\]=\{t=(\d+),q=(\d+),lo=(\d+),hi=(\d+)\}", mats):
            mat_rows.append((int(t), int(item_id), int(lo), int(hi)))
        results.append((int(band), int(n), int(players), sorted(mat_rows, reverse=True)))
    kinds = {2: "Weapons", 4: "Armor"}
    quality_word = {2: "Uncommon", 3: "Rare", 4: "Epic"}

    def describe(band):
        """(title, quality, lowest item level) of a band, from DisenchantBands.lua."""
        rows = bands.get(band) or []
        if not rows:
            return "Band %d" % band, 2, 999
        parts = sorted({"%s %s" % (quality_word.get(q, "?"), kinds.get(c, "items").lower()) for c, q, _, _ in rows})
        lo, hi = min(r[2] for r in rows), max(r[3] for r in rows)
        levels = ("item level %d+" % lo) if hi >= 99 else ("item level %d&ndash;%d" % (lo, hi))
        return "%s, %s" % (" and ".join(parts), levels), min(r[1] for r in rows), lo

    cards = []
    for band, n, players, mats in sorted(results, key=lambda r: describe(r[0])[1:]):
        title, quality, _ = describe(band)
        lines = "".join('<li>%s<span class="q%d">%s</span> <span class="muted">%d%% &middot; %s each</span></li>' % (
            icon_html(names, i, 18), names.item(i)[1], esc(names.item(i)[0]), round(100 * t / n), ("%d" % lo) if lo == hi else "%d&ndash;%d" % (lo, hi))
            for t, i, lo, hi in mats)
        cards.append('<div class="card"><h3 class="q%d">%s</h3><ul class="plain-list">%s</ul><p class="muted small">%d disenchant%s by %d player%s</p></div>'
                     % (quality, title, lines, n, "" if n == 1 else "s", players, "" if players == 1 else "s"))
    body = """
<h1>Disenchanting</h1>
<p class="lead">What items break down into, from disenchants players recorded.</p>
<div class="de-grid">{cards}</div>
""".format(cards="".join(cards))
    site.write("disenchanting/index.html", "Disenchanting", body,
               "What items disenchant into in WoW Forever, from Tradebook players' real disenchants.")


def gaps_page(site, vendors, trainers, names, factions):
    scanned_v = {int(k) for k in vendors}
    scanned_t = {int(k) for k in trainers}
    # Confirmed recipe vendors nobody has scanned yet.
    rv = load_json(RESEARCH / "recipe_vendors.json")
    missing = {}
    for r in rv.get("recipes", []):
        for v in r.get("vendors") or []:
            npc = v.get("npc")
            if npc and v.get("confirmed") and npc not in scanned_v:
                m = missing.setdefault(npc, {"name": v.get("name"), "zone": v.get("zone"), "faction": v.get("faction"),
                                             "recipes": 0})
                m["recipes"] += 1
    vrows = [(None, "", [esc(m["name"] or npc), esc(m["zone"] or ""), esc(m["faction"] or ""), m["recipes"]])
             for npc, m in sorted(missing.items(), key=lambda kv: (kv[1]["zone"] or "", kv[1]["name"] or ""))]
    # Researched rank trainers (Data/RankTrainers.lua) nobody has read yet.
    rt = []
    text = (ROOT / "Tradebook" / "Data" / "RankTrainers.lua").read_text(encoding="utf-8")
    for skill, block in re.findall(r"\[(\d+)\] = \{ -- \w[\w ]*\n(.*?)\n    \},", text, re.S):
        for tid, tname in re.findall(r'T\((\d+|nil), "([^"]+)"\)', block):
            if tid != "nil" and int(tid) not in scanned_t:
                rt.append((PROFESSIONS.get(int(skill), "?"), tname))
    trows = [(None, "", [esc(n), esc(p)]) for p, n in sorted(set(rt))]
    # Scans per zone.
    per_zone = {}
    for v in vendors.values():
        m = (v.get("loc") or {}).get("m")
        if m:
            per_zone[m] = per_zone.get(m, [0, 0])
            per_zone[m][0] += 1
    for t in trainers.values():
        m = (t.get("loc") or {}).get("m")
        if m:
            per_zone[m] = per_zone.get(m, [0, 0])
            per_zone[m][1] += 1
    zrows = [(None, "", [esc(names.zone(m)), c[0], c[1], sum(c)])
             for m, c in sorted(per_zone.items(), key=lambda kv: (sum(kv[1]), names.zone(kv[0])))]
    no_faction = sum(1 for k in list(vendors) + list(trainers) if str(k) not in factions)
    likely = sum(1 for k in list(vendors) + list(trainers) if str(k) not in factions and str(k) in LIKELY)
    body = """
<h1>Help fill the gaps</h1>
<p class="lead">Open one of these in the game with Tradebook on, and it's recorded.</p>
<div class="card stats">
  <div><strong>{nv}</strong><span>recipe vendors not scanned</span></div>
  <div><strong>{nt}</strong><span>rank trainers not read</span></div>
  <div><strong>{nf}</strong><span>NPCs with no confirmed faction ({nl} marked likely *)</span></div>
  <div><strong>{nz}</strong><span>zones with scans</span></div>
</div>
<h2>Recipe vendors not scanned</h2>
{vrows}
<h2>Rank trainers not read</h2>
{trows}
<h2>Scans per zone</h2>
{zrows}
""".format(nv=len(missing), nt=len(set(rt)), nf=format(no_faction, ","), nl=likely, nz=len(per_zone),
           vrows=table("gap-vendors", [Col("Vendor", phone="c-name"), Col("Zone", phone="c-sub"), Col("Faction", phone="c-key2"),
                                       Col("Recipes", "num", "c-key")], vrows, "vendor", sorted_by=1, empty="All scanned."),
           trows=table("gap-trainers", [Col("Trainer", phone="c-name"), Col("Profession", phone="c-key")], trows, "trainer", sorted_by=1, empty="All read."),
           zrows=table("gap-zones", [Col("Zone", phone="c-name"), Col("Vendors", "num", "c-sub"), Col("Trainers", "num", "c-key2"),
                                     Col("Total", "num", "c-key")], zrows, "zone", sorted_by=3))
    site.write("gaps/index.html", "Help fill the gaps", body, "What Tradebook players haven't scanned yet.")


def lua_tables(path):
    """{ name: value } for every `ns.<name> = <table>` in one of the addon's generated data files
    (simple Lua literals only: tables, numbers, strings, booleans, nil; comments skipped)."""
    text = (ROOT / "Tradebook" / "Data" / path).read_text(encoding="utf-8")
    tokens = re.findall(r'--[^\n]*|"(?:\\.|[^"\\])*"|-?\d+(?:\.\d+)?|[A-Za-z_]\w*|[{}\[\]=,;.]', text)
    tokens = [t for t in tokens if not t.startswith("--")]
    pos = 0

    def value():
        nonlocal pos
        t = tokens[pos]
        pos += 1
        if t == "{":
            out, n, keyed = {}, 1, False
            while tokens[pos] != "}":
                if tokens[pos] == "[":
                    pos += 1
                    k = value()
                    pos += 2  # "]" "="
                    out[k] = value()
                    keyed = True
                elif re.match(r"[A-Za-z_]\w*$", tokens[pos]) and tokens[pos + 1] == "=":
                    k = tokens[pos]
                    pos += 2
                    out[k] = value()
                    keyed = True
                else:
                    out[n] = value()
                    n += 1
                if tokens[pos] in (",", ";"):
                    pos += 1
            pos += 1
            return out if keyed else [out[i] for i in range(1, n)]
        if t.startswith('"'):
            return re.sub(r'\\(.)', r'\1', t[1:-1])
        if t == "true":
            return True
        if t in ("false", "nil"):
            return False if t == "false" else None
        return float(t) if "." in t else int(t)

    found = {}
    while pos < len(tokens):
        if tokens[pos] == "ns" and tokens[pos + 1] == "." and tokens[pos + 3] == "=" and tokens[pos + 4] == "{":
            name = tokens[pos + 2]
            pos += 4
            found[name] = value()
        else:
            pos += 1
    return found


PROF_SLUG = {k: v.lower().replace(" ", "-") for k, v in PROFESSIONS.items()}
DIFF_NAMES = ["orange", "yellow", "green", "grey"]


class RecipeData:
    """Everything the recipe pages need, from the release's data files."""

    def __init__(self, names, trainers, vendors, items_sold):
        game = load_json(RESEARCH / "site_game_data.json")
        # Recipes with a name, except hidden ones (no category, or Season of Discovery: hidden in
        # Tradebook too).
        self.recipes = {int(k): v for k, v in game.get("recipes", {}).items()
                        if v and v[0] and not (len(v) > 7 and v[7])}
        levels = lua_tables("SkillLevels.lua").get("RecipeLevels", {})
        self.levels = {int(k): v for k, v in levels.items()}  # id -> [skill, yellow, green, grey]
        src = lua_tables("SourceData.lua")
        self.sources = src.get("SourceData", {})
        self.npc_names = src.get("SourceNames", {})
        self.required = src.get("RecipeRequired", {})
        rv = lua_tables("RecipeVendors.lua")
        self.vendor_data = rv.get("RecipeVendors", {})
        self.drops = rv.get("RecipeDrops", {})  # { n = {{npc, chance x100, drops, loots, confirmed}}, w = {min, max, n} }
        recipe_items = lua_tables("RecipeItems.lua").get("RecipeItems", {})
        self.recipe_item = {}
        for item_id, rid in recipe_items.items():
            self.recipe_item.setdefault(rid, item_id)
        self.names, self.vendors, self.items_sold = names, vendors, items_sold
        # What a vendor pays for one (Data/SellPrices.lua; only items vendors buy that aren't
        # soulbound on pickup).
        self.sell_prices = {int(k): int(v) for k, v in lua_table_rows("SellPrices.lua", r"^\[(\d+)\]=(\d+),")}
        self.paged = set(items_sold)  # items with a page here (main() adds the reagents and crafted items)
        self.quests = {int(k): v for k, v in game.get("quests", {}).items()}  # id -> [name, zone, level]
        # Trainers read in game that teach each recipe (matched by profession + name, like
        # Core/Trainers.lua ForRecipe): { recipeID: [(npcID, skill, cost)] }.
        by_name = {}
        for rid, r in self.recipes.items():
            lv = self.levels.get(rid)
            if lv:
                by_name.setdefault((lv[0], r[0]), []).append(rid)
        self.taught = {}
        for npc, t in trainers.items():
            services, _, _, _ = trainer_info(t)
            for s in services:
                if s["rank"]:
                    continue
                for rid in by_name.get((t.get("skill"), s["name"]), []):
                    self.taught.setdefault(rid, []).append((npc, s["skill"], s["cost"]))
        self.trainers = trainers
        # Which recipes make / use an item (for the item pages).
        self.made_by, self.used_in = {}, {}
        for rid, r in self.recipes.items():
            if r[1]:
                self.made_by.setdefault(r[1], []).append(rid)
            for i in range(0, len(r[4]), 2):
                self.used_in.setdefault(r[4][i], []).append(rid)

    def skill_line(self, rid):
        lv = self.levels.get(rid)
        return lv[0] if lv else None

    def required_skill(self, rid):
        """(skill, confirmed): a trainer read in game first, then the checked vendor data, then
        the classic data (unconfirmed when marked borrowed)."""
        seen = [s for _, s, _ in self.taught.get(rid, []) if s]
        if seen:
            return max(seen), True
        vd = self.vendor_data.get(rid) or {}
        if vd.get("k"):
            return vd["k"], True
        req = self.required.get(rid)
        if req:
            return req[0], not (len(req) > 1 and req[1])
        return None, False

    def npc_name(self, npc):
        v = self.vendors.get(str(npc)) or self.trainers.get(str(npc))
        return (v or {}).get("name") or self.npc_names.get(npc) or "NPC %d" % npc

    def quest_ids(self, rid):
        vd = self.vendor_data.get(rid) or {}
        return vd.get("q") or (self.sources.get(rid) or {}).get("q") or []

    def quest_link(self, qid):
        q = self.quests.get(qid)
        name = q[0] if q else "Quest %d" % qid
        where = ", ".join(x for x in ((q[1] if q else ""), ("level %d" % q[2]) if q and q[2] else "") if x)
        return '<a href="%s/quest/%d" rel="noopener">%s</a>%s' % (WARCRAFTDB, qid, esc(name),
                                                                (' <span class="muted">(%s)</span>' % esc(where)) if where else "")

    def recipe_sellers(self, rid):
        """(recipe item, number of community vendors selling it) when it has an item page, else (item, 0)."""
        item = self.recipe_item.get(rid)
        return item, len(self.items_sold.get(item, [])) if item else 0

    def kinds(self, rid):
        s = self.sources.get(rid) or {}
        vd = self.vendor_data.get(rid) or {}
        out = []
        if s.get("a") == 1:
            out.append("auto")
        if self.taught.get(rid) or s.get("t"):
            out.append("trainer")
        if vd.get("v") or vd.get("u") or self.recipe_sellers(rid)[1]:
            out.append("vendor")
        if vd.get("d") or self.drops.get(rid) or s.get("d"):
            out.append("drop")
        if vd.get("q") or s.get("q"):
            out.append("quest")
        return out


KIND_TEXT = {"auto": "Known at start", "trainer": "Trainer", "vendor": "Vendor", "drop": "Drop",
             "quest": "Quest"}


def item_link(names, item_id, paged, size=18):
    """An item name (quality colour, icon) linking to its page when one exists, else to warcraftdb."""
    iname, quality, _ = names.item(item_id)
    href = "$ROOT$item/%d/" % item_id if item_id in paged else "%s/item/%d" % (WARCRAFTDB, item_id)
    rel = "" if item_id in paged else ' rel="noopener"'
    return '%s<a class="q%d" href="%s"%s>%s</a>' % (icon_html(names, item_id, size), quality, href, rel, esc(iname))


def item_cell(names, item_id):
    """An item's icon and name, linked to its page when it has one, for a table's first column."""
    return item_link(names, item_id, names.paged, 24)


def colors_html(rd, rid):
    lv = rd.levels.get(rid)
    if not lv:
        return ""
    req, _ = rd.required_skill(rid)
    parts = [("d0", req), ("d1", lv[1]), ("d2", lv[2]), ("d3", lv[3])]
    return '<span class="skillups">%s</span>' % "".join(
        ('<span class="%s" title="%s from %d">%d</span>' % (c, DIFF_NAMES[i], v, v)) if v else
        '<span class="%s" title="skill to learn unknown">?</span>' % c for i, (c, v) in enumerate(parts))


def recipe_page(site, rd, rid):
    r = rd.recipes[rid]
    name, made, lo, hi, reag = r[:5]
    skill = rd.skill_line(rid)
    prof = PROFESSIONS.get(skill, "Profession")
    names = rd.names
    req, req_ok = rd.required_skill(rid)
    lv = rd.levels.get(rid)
    head_icon = icon_html(names, made, 56) if made else ""
    makes = ""
    if made:
        count = ("%d" % lo) if lo == hi else "%d&ndash;%d" % (lo, hi)
        makes = '<p class="makes">Makes %s &times; %s</p>' % (count, item_link(names, made, rd.paged, 18))
    reagent_rows = "".join('<li>%s <span class="muted">&times; %d</span></li>' % (
        item_link(names, reag[i], rd.paged, 18), reag[i + 1]) for i in range(0, len(reag), 2))
    # How to learn it.
    learn = []
    s = rd.sources.get(rid) or {}
    vd = rd.vendor_data.get(rid) or {}
    if s.get("a") == 1:
        learn.append("<li>Learned automatically with the profession.</li>")
    taught = sorted(rd.taught.get(rid, []), key=lambda t: rd.npc_name(t[0]))
    if taught:
        cost = next((c for _, _, c in taught if c), None)
        learn.append('<li><strong>Trainers</strong>%s: %s</li>' % (
            (" (%s)" % money_html(cost)) if cost else "",
            ", ".join('<a href="$ROOT$trainer/%s/">%s</a>' % (esc(n), esc(rd.npc_name(n))) for n, _, _ in taught[:12])
            + (" and %d more" % (len(taught) - 12) if len(taught) > 12 else "")))
    elif s.get("t"):
        learn.append('<li><strong>Trainers</strong> <span class="muted">(classic data, not yet seen in Forever)</span>: %s</li>'
                     % ", ".join(esc(rd.npc_name(n)) for n in s["t"][:8]))
    recipe_item = rd.recipe_item.get(rid)
    for key, label in (("v", "Vendors"), ("u", "Vendors (one source, unconfirmed)")):
        ids = vd.get(key) or []
        if ids:
            links = ", ".join(('<a href="$ROOT$vendor/%d/">%s</a>' % (n, esc(rd.npc_name(n)))) if str(n) in rd.vendors
                              else esc(rd.npc_name(n)) for n in ids[:12])
            extra = ""
            if vd.get("fv"):
                extra = ' <span class="muted">(%d Merchant&rsquo;s Favor)</span>' % vd["fv"]
            item_txt = (" sell " + item_link(names, recipe_item, rd.paged, 18)) if recipe_item else ""
            learn.append("<li><strong>%s</strong>%s%s: %s</li>" % (label, item_txt, extra, links))
    _, sellers = rd.recipe_sellers(rid)
    if sellers and recipe_item in rd.paged:
        what = ("See the vendor that sells %s" if sellers == 1 else "See all %d vendors that sell %%s" % sellers) % esc(
            names.item(recipe_item)[0])
        learn.append('<li><a href="$ROOT$item/%d/">%s</a>, with prices and locations</li>' % (recipe_item, what))
    dr = rd.drops.get(rid) or {}
    if dr.get("n"):
        learn.append("<li><strong>Drops</strong> from: %s</li>" % ", ".join(
            '%s <span class="muted">%s%%%s</span>' % (esc(rd.npc_name(d[0])), ("%.2f" % (d[1] / 100)).rstrip("0").rstrip("."),
                                                     "" if len(d) > 4 and d[4] else ", unconfirmed")
            for d in dr["n"][:5]))
    elif dr.get("w"):
        w = dr["w"]
        learn.append("<li><strong>World drop</strong> from mobs level %d&ndash;%d.</li>" % (w[0], w[1]))
    elif vd.get("d") or s.get("d"):
        ids = vd.get("d") or s.get("d")
        learn.append('<li><strong>Drops</strong> from: %s%s</li>' % (", ".join(esc(rd.npc_name(n)) for n in ids[:8]),
                                                                       " and more" if len(ids) > 8 else ""))
    qids = rd.quest_ids(rid)
    if qids:
        learn.append("<li><strong>Quest reward</strong>: %s</li>" % ", ".join(rd.quest_link(q) for q in qids[:6]))
    if any(on_map((rd.trainers.get(str(n)) or {}).get("loc")) for n, _, _ in taught) or (
            recipe_item and any(on_map(v.get("loc")) for _, v, _ in rd.items_sold.get(recipe_item, []))):
        learn.append('<li><a href="$ROOT$map/?recipe=%d">Show where to learn it on the map</a></li>' % rid)
    calc = craft_calc_html(rd, made, lo, hi, reag)
    req_text = ("%d" % req) if req else "unknown"
    if req and not req_ok:
        req_text += ' <span class="muted">(classic data, unconfirmed)</span>'
    color_row = ""
    if lv:
        color_row = "<tr><th>Skill-ups</th><td>%s%s</td></tr>" % (colors_html(rd, rid), SKILL_INFO)
    body = """
<nav class="crumbs"><a href="$ROOT$recipes/">Professions</a> &rsaquo; <a href="$ROOT$recipes/{slug}/">{prof}</a> &rsaquo; {name}</nav>
<div class="item-head">{icon}<div><h1>{name}</h1><p class="lead">{prof} recipe</p></div></div>
<div class="recipe-grid">
  <section class="card">
    <table class="facts"><tbody>
      <tr><th>Skill to learn</th><td>{req}</td></tr>
      {colors}
    </tbody></table>
    {makes}
    <h2>Reagents</h2>
    <ul class="plain-list">{reagents}</ul>
  </section>
  <section class="card">
    <h2>How to learn it</h2>
    <ul class="learn">{learn}</ul>
  </section>
</div>
{calc}
""".format(calc=calc, slug=PROF_SLUG.get(skill, "other"), prof=esc(prof), name=esc(name), icon=head_icon, req=req_text,
           colors=color_row, makes=makes, reagents=reagent_rows or '<li class="muted">None</li>',
           learn="".join(learn) or '<li class="muted">No source known yet.</li>')
    site.write("recipe/%d/index.html" % rid, "%s - %s recipe" % (name, prof), body,
               "%s (%s) in WoW Forever: reagents, skill-ups and where to learn it." % (name, prof),
               image=icon_url(rd.names, made) if made else None)


def vendor_price(rd, item_id):
    """The lowest gold price a vendor sells one of an item for (copper, may have a fraction: vendors sell
    some items in stacks, Empty Vial 20c for 5 = 4c each), or None (not sold, or tokens only)."""
    prices = [it["p"] / (it.get("q") or 1) for _, _, it in rd.items_sold.get(item_id, []) if it.get("p") and not it.get("c")]
    return min(prices) if prices else None


def vendor_stack(rd, item_id):
    """[how many, price] of the cheapest vendor stack, for items vendors sell in stacks, or None."""
    stacks = [(it["p"] / it["q"], it["q"], it["p"]) for _, _, it in rd.items_sold.get(item_id, [])
              if it.get("p") and not it.get("c") and (it.get("q") or 1) > 1]
    return list(min(stacks)[1:]) if stacks else None


def craft_calc_html(rd, made, lo, hi, reag):
    """The craft cost calculator; site/src/craft.ts fills it in from the price server."""
    if not reag:
        return ""
    names = rd.names
    reagents = []
    for i in range(0, len(reag), 2):
        item_id = reag[i]
        iname, quality, _ = names.item(item_id)
        r = {"id": item_id, "qty": reag[i + 1], "name": iname, "q": quality,
             "href": ("$ROOT$item/%d/" % item_id) if item_id in rd.paged else "%s/item/%d" % (WARCRAFTDB, item_id)}
        if SHOW_ICONS:
            r["icon"] = ICON_URL % (18, names.icon(item_id))
        vp = vendor_price(rd, item_id)
        if vp:
            r["vendor"] = round(vp, 2)
            stack = vendor_stack(rd, item_id)
            if stack:
                r["vendorStack"] = stack
        reagents.append(r)
    data = {"reagents": reagents}
    if made:
        data["made"] = made
        data["madeName"] = names.item(made)[0]
        if rd.sell_prices.get(made):
            data["vendorSell"] = rd.sell_prices[made]
        data["count"] = [lo or 1, hi or lo or 1]
    return ('<section class="craft-calc" data-calc="%s" aria-labelledby="cc-h">'
            '<div class="pb-top"><h2 id="cc-h">Craft cost and profit</h2><div class="pb-controls cc-controls"></div></div>'
            '<p class="market-label" role="status"></p><div class="cc-body"><p class="muted">Live prices need JavaScript.</p></div></section>'
            % esc(json.dumps(data, ensure_ascii=False, separators=(",", ":"))))


def recipes_pages(site, rd):
    by_prof = {}
    for rid in rd.recipes:
        sk = rd.skill_line(rid)
        if sk in PROFESSIONS:
            by_prof.setdefault(sk, []).append(rid)
    for sk in sorted(by_prof, key=lambda s: PROFESSIONS[s]):
        rows, have = [], set()
        for rid in sorted(by_prof[sk], key=lambda r: (rd.required_skill(r)[0] or rd.levels.get(r, [0, 0])[1],
                                                      rd.recipes[r][0])):
            name, made = rd.recipes[rid][0], rd.recipes[rid][1]
            quality = rd.names.item(made)[1] if made else 1
            req, _ = rd.required_skill(rid)
            row_kinds = rd.kinds(rid)
            have.update(row_kinds)

            def tag(k):
                if k == "vendor" and rd.recipe_sellers(rid)[1] and rd.recipe_sellers(rid)[0] in rd.paged:
                    return '<a class="tag" href="$ROOT$item/%d/" title="Vendors that sell it">%s</a>' % (
                        rd.recipe_sellers(rid)[0], KIND_TEXT[k])
                if k == "quest" and rd.quest_ids(rid):
                    q = rd.quest_ids(rid)[0]
                    title = rd.quests.get(q, ["Quest %d" % q])[0]
                    return '<a class="tag" href="%s/quest/%d" rel="noopener" title="%s">%s</a>' % (
                        WARCRAFTDB, q, esc(title), KIND_TEXT[k])
                return '<span class="tag">%s</span>' % KIND_TEXT[k]
            first = req or (rd.levels.get(rid) or [0, 0])[1]
            rows.append((name, " ".join(row_kinds), [
                ('%s<a class="q%d" href="$ROOT$recipe/%d/">%s</a>' % (icon_html(rd.names, made, 24) if made else "", quality, rid, esc(name)), name),
                (req if req else "&ndash;", first), (colors_html(rd, rid), first),
                (" ".join(tag(k) for k in row_kinds) or '<span class="muted">Not known yet</span>', " ".join(KIND_TEXT[k] for k in row_kinds))]))
        prof = PROFESSIONS[sk]
        body = """
<nav class="crumbs"><a href="$ROOT$recipes/">Professions</a> &rsaquo; {prof}</nav>
<h1>{prof}</h1>
<p class="lead">Every {prof} recipe. <a href="$ROOT$train/{slug}/">Where to train</a></p>
{table}""".format(prof=esc(prof), slug=PROF_SLUG[sk], table=table("recipes", [
            Col("Recipe", phone="c-name"), Col("Learn at", "num", "c-key2", info=LEARN_INFO), Col("Skill-ups", "num", "c-sub", num=False, info=SKILL_INFO),
            Col("Learned from", phone="c-full")], rows, "recipe", sorted_by=1, tools=name_filter("Filter recipes") + kind_select(
                "All sources", [(k, KIND_TEXT[k]) for k in ("auto", "trainer", "vendor", "drop", "quest") if k in have]), label="%s recipes" % prof))
        site.write("recipes/%s/index.html" % PROF_SLUG[sk], "%s recipes" % prof, body,
                   "Every %s recipe in WoW Forever: skill needed, skill-ups and where to learn it." % prof)
    site.write("recipes/index.html", "Professions", """
<h1>Professions</h1>
<p class="lead">Recipes, craft costs and trainers.</p>
%s""" % prof_tiles(), "Every profession in WoW Forever: recipes with craft cost and profit, and where to train.")
    for rid in rd.recipes:
        if rd.skill_line(rid) in PROFESSIONS:
            recipe_page(site, rd, rid)





def train_pages(site, trainers, names, factions):
    """One "where to train" page per profession: each rank, and the trainers who will teach it to
    you when you reach its skill (crafting trainers only train from their own highest rank)."""
    by_prof = {}
    for npc_id, t in trainers.items():
        if t.get("skill") in PROFESSIONS:
            by_prof.setdefault(t["skill"], []).append((npc_id, t))
    for skill in by_prof:
        prof = PROFESSIONS[skill]
        tiered = skill in TIERED
        groups = {}
        for npc_id, t in by_prof[skill]:
            _, ranks, highest, _ = trainer_info(t)
            for s in ranks:
                # A tiered trainer only trains you from its highest rank's skill, so it is listed
                # under that rank alone; anyone else trains every rank it knows.
                if not tiered or s["rank"] == highest:
                    groups.setdefault(s["rank"], []).append((npc_id, t, s))
        rows, steps = [], []
        for n, rank in enumerate(RANKS):
            if rank not in groups:
                continue
            need = groups[rank][0][2]["skill"] or RANK_SKILL.get(rank, 0)
            levels = sorted({s["level"] for _, _, s in groups[rank] if s["level"]})
            steps.append((None, "", [(esc(rank), n), need or 0, levels[0] if levels else "", len({g[0] for g in groups[rank]})]))
            for npc_id, t, s in sorted(groups[rank], key=lambda g: (g[1].get("name") or "").lower()):
                name = t.get("name") or "NPC %s" % npc_id
                zone = names.zone((t.get("loc") or {}).get("m")) if t.get("loc") else ""
                rows.append(("%s %s" % (name, zone), "%s %s" % (faction_kinds(npc_id, factions), rank.lower()), [
                    ('<a href="$ROOT$trainer/%s/">%s</a>' % (esc(npc_id), esc(name)), name), (esc(rank), n),
                    (money_html(s["cost"]) if s["cost"] else "&ndash;", s["cost"] or ""),
                    (where_html(name, t.get("loc"), names, npc_id) or '<span class="muted">Not recorded</span>', zone),
                    faction_html(npc_id, factions)]))
        slug = PROF_SLUG[skill]
        body = """
<nav class="crumbs"><a href="$ROOT$trainers/">Trainers</a> &rsaquo; {prof}</nav>
<h1>Where to train {prof}</h1>
<p class="lead">{intro}{recipes}</p>
<h2>Ranks</h2>
{steps}
<h2>Trainers</h2>
{table}""".format(prof=esc(prof), intro="A crafting trainer only trains players who can learn its highest rank." if tiered else "Any trainer teaches every rank they know.",
                  recipes="" if skill in NO_RECIPES else ' <a href="$ROOT$recipes/%s/">%s recipes</a>' % (slug, esc(prof)),
                  steps=table("ranks", [Col("Rank", "num", "c-name", num=False), Col("Skill needed", "num", "c-key", lab=True), Col("Character level", "num", "c-sub"),
                                        Col("Trainers", "num", "c-key2")], steps, "rank", label="Ranks"),
                  table=table("trainers", [Col("Trainer", phone="c-name"), Col("Rank", "num", "c-sub", num=False), Col("Cost", "num", "c-key"),
                                           Col("Where", phone="c-full"), Col("Faction", phone="c-key2", info=FACTION_INFO)], rows, "trainer", sorted_by=1,
                              tools=name_filter("Trainer or zone") + kind_select("All ranks", [(r.lower(), r) for r in RANKS if r in groups]) + faction_buttons(),
                              label="%s trainers" % prof))
        site.write("train/%s/index.html" % slug, "Where to train %s" % prof, body,
                   "Where to train %s in WoW Forever: every rank, the skill it needs and the trainers who teach it." % prof)


def limited_page(site, rd, names, factions):
    """Every recipe and crafting reagent a vendor sells in limited supply (they sell out and come
    back), one row per vendor. Recipes first."""
    item_recipe = {item: rid for rid, item in rd.recipe_item.items()}
    entries = []
    for item_id, sellers in rd.items_sold.items():
        rid = item_recipe.get(item_id)
        used = sorted({PROFESSIONS[rd.skill_line(r)] for r in rd.used_in.get(item_id, [])
                       if rd.skill_line(r) in PROFESSIONS})
        if not rid and not used:
            continue
        for npc_id, v, it in sellers:
            if it.get("s") is not None and it.get("s") >= 0:
                entries.append((0 if rid else 1, names.item(item_id)[0], item_id, rid, used, npc_id, v, it))
    entries.sort(key=lambda e: (e[0], e[1].lower(), (e[6].get("name") or "").lower()))
    rows = []
    for _, iname, item_id, rid, used, npc_id, v, it in entries:
        if rid:
            prof = PROFESSIONS.get(rd.skill_line(rid), "")
            req, _ = rd.required_skill(rid)
            what = '<a href="$ROOT$recipe/%d/">%s recipe</a>%s' % (
                rid, esc(prof), (' <span class="muted">(skill&nbsp;%d)</span>' % req) if req else "")
        else:
            prof = " ".join(used)
            what = "%s reagent" % esc(", ".join(used))
        vname = v.get("name") or "NPC %s" % npc_id
        zone = names.zone((v.get("loc") or {}).get("m")) if v.get("loc") else ""
        rows.append(("%s %s %s %s" % (iname, prof, vname, zone), "%s %s" % (faction_kinds(npc_id, factions), "recipe" if rid else "reagent"), [
            (item_cell(names, item_id), iname), (what, "%s %s" % ("a" if rid else "b", prof)),
            (item_cost_html(it, names), it.get("p") or ""),
            ('<a href="$ROOT$vendor/%s/">%s</a>' % (esc(npc_id), esc(vname)), vname),
            (where_html(vname, v.get("loc"), names, npc_id) or '<span class="muted">Not recorded</span>', zone), faction_html(npc_id, factions)]))
    body = """
<h1>Limited stock</h1>
<p class="lead">Recipes and reagents vendors only have a few of; they restock later.</p>
%s""" % table("limited", [Col("Item", phone="c-name"), Col("For", phone="c-full"), Col("Price", "num", "c-key"), Col("Vendor", phone="c-sub"),
                          Col("Where", phone="c-full"), Col("Faction", phone="c-key2", info=FACTION_INFO)], rows, "listing", sorted_by=1,
              tools=name_filter("Item, vendor or zone") + kind_select("Recipes and reagents", [("recipe", "Recipes"), ("reagent", "Reagents")]) + faction_buttons(),
              label="Limited stock")
    site.write("limited/index.html", "Limited stock", body,
               "Every limited-supply recipe and crafting reagent sold by vendors in WoW Forever, with prices and "
               "locations.")
    return len(entries)


def about_page(site, vendor_count):
    body = """
<h1>About Tradebook</h1>
<p class="lead">A free profession addon and price site, by Decoupled Lane Studio.</p>
<div class="prose">
<h2 id="data">How the data stays fresh</h2>
<ol class="steps">
  <li><b>You play</b><p>Open a vendor or trainer and Tradebook records what it sells or teaches.</p></li>
  <li><b>Shared in game</b><p>Your scans go to other Tradebook players on a hidden in-game channel.</p></li>
  <li><b>In the next release</b><p>Once <strong>two different players agree</strong> on an NPC, or the maintainer has checked it in game.</p></li>
</ol>
<p>This site shows the data of the current release. You can also send your scans on the
<a href="$ROOT$contribute/">contribute page</a>.</p>
</div>
<h2 id="growth">Vendors and trainers, release by release</h2>
$GROWTH$
<div class="prose">
<h2>What is shared, and what isn't</h2>
<ul>
  <li>Shared: NPC IDs and names, where they stand, what they sell or teach and for how much, disenchanting
  results, and whether an Alliance or Horde character opened the NPC (so neutral vendors can be told apart).</li>
  <li>Never shared: your character names, levels, professions, bags or anything else about you. Players are
  only told apart by a short code (a hash), which never leaves the game.</li>
  <li>Sharing can be turned off in Tradebook's options.</li>
</ul>

<h2 id="prices">Auction prices</h2>
<p>Prices come from Blizzard's auction house API, about once an hour, for the US, EU, KR and TW regions. The <strong>market
price</strong> is the average of the cheapest 15% listed. Prices older than 3 hours are marked as old.</p>

<h2 id="factions">Faction tags</h2>
<ul>
  <li><strong>Alliance</strong> or <strong>Horde</strong>: only that faction's characters have opened this NPC so
  far. You can only talk to NPCs that are friendly to you.</li>
  <li><strong>Both factions</strong>: characters of both factions have opened it, so it's neutral.</li>
  <li><strong>Alliance*</strong> or <strong>Horde*</strong>: likely, from where the NPC stands (a capital city or a
  starting zone), but not yet confirmed in game. The * goes away once a player confirms it.</li>
  <li><strong>Not recorded</strong>: nobody has recorded it yet.</li>
</ul>

<h2>Disenchanting results</h2>
<p>A group of items is listed once two or more players have reported it. The percentages are how often each material came up.</p>

<h2>Item icons</h2>
<p>Icons are shown unmodified from Blizzard's own icon server. Icons for brand-new WoW Forever items appear once that server
has them; until then they show the game's question mark.</p>

<h2>Credits</h2>
<ul>
  <li>Recipe source data adapted from LibProfessionDB (MIT license).</li>
  <li>Item, zone and currency names from WoW Forever's own game data.</li>
  <li>Maps and item details: links to <a href="https://forever.warcraftdb.com" rel="noopener">forever.warcraftdb.com</a>.</li>
</ul>

<h2>Contact</h2>
<p>Questions, wrong data or ideas: <a href="mailto:support@decoupledlane.com">support@decoupledlane.com</a>,
or open an issue on <a href="https://github.com/TankerALane/Tradebook" rel="noopener">GitHub</a>.</p>
</div>
""".replace("$GROWTH$", growth_chart(release_history(vendor_count, trainer_counts()[0], site.version, site.date)))
    site.write("about/index.html", "About", body, "How Tradebook's community data is collected and shared.")


# The towns with a Blackwater auction house, by uiMapID (where its auctioneers stand), and the
# ones expected but not yet confirmed in game (the page lists them without coordinates).
BLACKWATER_TOWNS = {1434: ("Booty Bay", "Eastern Kingdoms, at the southern tip of Stranglethorn Vale. A boat runs to Ratchet."),
                    1446: ("Gadgetzan", "Kalimdor, in the north of Tanaris.")}
BLACKWATER_EXPECTED = [("Everlook", 1452, "Kalimdor, in Winterspring.")]


def blackwater_auctioneers():
    """Auctioneers told to be Blackwater in game (Data/CommunityAuctioneers.lua): [(npcID, name, loc)]."""
    rows = lua_table_rows("CommunityAuctioneers.lua",
                          r'^\[(\d+)\]=\{name="([^"]+)",side="(\w+)",loc=\{m=(\d+),x=([\d.]+),y=([\d.]+)\}\},')
    return [(int(i), n, {"m": int(m), "x": float(x), "y": float(y)})
            for i, n, side, m, x, y in rows if side == "Blackwater"]


def blackwater_page(site, names):
    by_map = {}
    for npc_id, name, loc in blackwater_auctioneers():
        by_map.setdefault(loc["m"], []).append((name, loc))
    cards = []
    for m in sorted(by_map, key=lambda m: BLACKWATER_TOWNS.get(m, (names.zone(m),))[0]):
        town, how = BLACKWATER_TOWNS.get(m, (names.zone(m), ""))
        who = "".join("<li>%s: %s</li>" % (esc(n), where_html(n, loc, names)) for n, loc in sorted(by_map[m]))
        cards.append('<section class="card"><h2>%s</h2><p class="muted">%s</p><ul class="learn">%s</ul></section>'
                     % (esc(town), esc(how), who))
    for town, m, how in BLACKWATER_EXPECTED:
        if m in by_map:
            continue
        cards.append('<section class="card"><h2>%s</h2><p class="muted">%s</p>'
                     '<p>Expected, but not yet confirmed in game.</p></section>'
                     % (esc(town), esc(how)))
    body = """
<h1>Blackwater auction houses</h1>
<p class="lead">The neutral houses, where Alliance and Horde trade with each other.</p>

<div class="cards">{cards}</div>

<div class="prose">
<h2>What it costs</h2>
<table class="facts"><tbody>
  <tr><th>The cut</th><td><strong>15%</strong> of the sale price, against 5% at the Alliance and Horde houses.</td></tr>
  <tr><th>Deposit</th><td>About <strong>five times</strong> the faction houses' deposit (measured in game: 65, 260 and 780
  copper for 20 Linen Cloth, against 13, 52 and 156). You get it back if the item sells, and lose it if it doesn't.</td></tr>
  <tr><th>Buying</th><td>No extra cost.</td></tr>
</tbody></table>

<h2>When it's worth it</h2>
<ul>
  <li><strong>Buying:</strong> whenever it's cheaper than your own house, as long as the trip is worth it to you.</li>
  <li><strong>Selling:</strong> only when the price there is <strong>about 12% higher</strong> than at your house.
  After the 15% cut you keep 85% of the price, against 95% at home, so a 10g sale at home (9g 50s kept) needs
  about 11g 18s at Blackwater to match. The bigger deposit is also lost if it doesn't sell.</li>
</ul>
<p>In game, <code>/tb blackwater</code> sets a waypoint to a Blackwater auction house.</p>
</div>
""".format(cards="".join(cards))
    site.write("blackwater/index.html", "Blackwater auction houses", body,
               "Where WoW Forever's neutral Blackwater auction houses are, what they cost (15% cut, bigger deposit) "
               "and when buying or selling there is worth it.")


def character_page(site, rd, out):
    """/character/: the character lookup (site/src/charpage.ts, functions/api/character.ts), and
    data/recipes.json, every profession's recipes for its "known" and "not learned yet" lists."""
    by_prof = {}
    for rid, r in rd.recipes.items():
        sk = rd.skill_line(rid)
        if sk in PROFESSIONS:
            made = r[1]
            by_prof.setdefault(str(sk), []).append([rid, r[0], rd.required_skill(rid)[0] or 0, " ".join(rd.kinds(rid)),
                                                    rd.names.item(made)[1] if made else 1])
    for rows in by_prof.values():
        rows.sort(key=lambda x: (x[2], x[1]))
    path = out / "data" / "recipes.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(by_prof, ensure_ascii=False, separators=(",", ":")), encoding="utf-8", newline="\n")
    body = """
<h1>Character lookup</h1>
<p class="lead">Any character's skill, known recipes, and the ones still to learn.</p>
<div class="char-lookup" data-root="$ROOT$">
  <form class="ch-form" role="search">
    <label for="ch-name" class="visually-hidden">Name and surname</label>
    <input id="ch-name" name="n" class="filter" type="search" placeholder="Name Surname" autocomplete="off" spellcheck="false" required>
    <button class="button" type="submit">Look up</button>
  </form>
  <div class="ch-out" aria-live="polite"><noscript><p>The lookup needs JavaScript.</p></noscript></div>
</div>
<p class="small muted">Shows only what Blizzard's public profile API returns for the character, as of its last
logout. Nothing is stored; see <a href="$ROOT$privacy/">privacy</a>.</p>
"""
    site.write("character/index.html", "Character lookup", body,
               "Look up a WoW Forever character's professions: skill levels, known recipes and the ones still to learn.")


# Cloudflare Turnstile site key for /contribute/ (public: it's in the page; widget "Tradebook
# contribute", hostnames tradebook.cc and tradebook-4wn.pages.dev). TB_TURNSTILE_SITEKEY overrides it,
# e.g. with Cloudflare's always-pass test key 1x00000000000000000000AA for local testing.
TURNSTILE_SITEKEY = os.environ.get("TB_TURNSTILE_SITEKEY", "") or "0x4AAAAAAGpivzYZExJjeMVk"


def contribute_page(site):
    """/contribute/: paste an /tb export string (site/src/contribute.ts, functions/api/contribute.ts)."""
    body = """
<h1>Contribute NPC data</h1>
<p class="lead">Send the vendors, trainers and auctioneers Tradebook scanned for you.</p>
<ol class="co-steps">
  <li>In game, type <code>/tb export</code> (or click <strong>Share your scans</strong> in Tradebook's Vendors
  tab).</li>
  <li>Click <strong>Select all</strong> and copy (Ctrl+C).</li>
  <li>Paste it below (Ctrl+V), wait for the check and press <strong>Send</strong>.</li>
</ol>
<div class="contribute" data-sitekey="$SITEKEY$">
  <form class="co-form">
    <label for="co-paste" class="visually-hidden">Your /tb export string</label>
    <textarea id="co-paste" class="co-paste" rows="9" spellcheck="false" autocomplete="off"
      placeholder="TBX1.…"></textarea>
    <p class="co-info small" aria-live="polite"></p>
    <div class="co-check"><p class="small muted">Sending needs JavaScript.</p></div>
    <p><button class="button co-send" type="submit" disabled>Send</button></p>
    <p class="co-result" aria-live="polite"></p>
  </form>
</div>
<h2>What's in it</h2>
<p>Only NPC data: NPC IDs and names, where they stand, what they sell or teach and for how much, and whether an
Alliance or Horde character opened them. Nothing about your characters or account. The export window lists the
counts before you copy it.</p>
<h2>What happens next</h2>
<p>Submissions wait in a review queue. An NPC goes into Tradebook once two different players agree on it (or it's
checked in game). Each release brings the new data to everyone.</p>
<p class="small muted">Spam protection by Cloudflare Turnstile. See <a href="$ROOT$privacy/">privacy</a> for what's
kept.</p>
""".replace("$SITEKEY$", html.escape(TURNSTILE_SITEKEY))
    site.write("contribute/index.html", "Contribute NPC data", body,
               "Send the vendors, trainers and auctioneers Tradebook scanned for you to the community database.")


# The map's background art (Blizzard's, extracted with scripts/map_art.py) lives in its own Pages project,
# never in git. TB_MAP_ART=off (the GitHub variable MAP_ART, see site/DEPLOY.md) takes it off the site:
# the map then draws a plain grid. TB_MAP_ART_URL points elsewhere (local testing).
MAP_ART = os.environ.get("TB_MAP_ART", "on").strip().lower() != "off"
MAP_ART_URL = os.environ.get("TB_MAP_ART_URL", "") or "https://maps.tradebook.cc/"
MAP_KEEP = {1414, 1415}  # the continents; zones are the type-3 maps under them, plus MAP_EXTRA
MAP_EXTRA = {2521, 2524}  # Zephras Isle, Darkspear Islands: no continent to sit on


def map_page(site, out, vendors, trainers, names, factions, rd):
    """/map/: every NPC with a location on the zone and continent maps (site/src/map.ts). Writes
    data/map/maps.json (geometry from data/maps.json), one data/map/npcs/<uiMapID>.json per zone
    and data/map/names.json (item and recipe names for the search, loaded when first used)."""
    geo = load_json(ROOT / "data" / "maps.json", {}).get("maps", {})
    maps = {}
    for k, m in geo.items():
        mid = int(k)
        if k in map_ids():
            e = {"n": m["name"], "t": "continent" if mid in MAP_KEEP else "zone"}
            if m.get("continent") in MAP_KEEP and mid not in MAP_KEEP:
                e["c"], e["r"] = m["continent"], m["rect"]
            maps[k] = e
    by_zone, item_names, recipe_names = {}, {}, {}

    def side(npc):
        f = factions.get(str(npc))
        s = f.get("side") if f else LIKELY.get(str(npc))
        return {"Alliance": "a", "Horde": "h", "Both": "n"}.get(s, "")

    def add(npc, e, row):
        loc = e.get("loc") or {}
        if loc.get("x") is None or str(loc.get("m")) not in maps:
            return
        row.update({"i": int(npc), "n": e.get("name") or "NPC %s" % npc, "x": round(loc["x"], 1), "y": round(loc["y"], 1),
                    "f": side(npc)})
        if is_likely(npc, factions):
            row["lf"] = 1
        by_zone.setdefault(str(loc["m"]), []).append(row)

    recipe_of_item = {item: rid for rid, item in rd.recipe_item.items() if rid in rd.recipes}
    for npc, v in vendors.items():
        ids = sorted(int(i) for i in (v.get("items") or {}))
        for i in ids:
            item_names[i] = names.item(i)[0]
        # Professions it sells recipes for (the profession filter).
        profs = sorted({rd.skill_line(recipe_of_item[i]) for i in ids if i in recipe_of_item} - {None})
        add(npc, v, {"r": "v", "it": ids, "pr": profs})
    taught = {}
    for rid, rows in rd.taught.items():
        for npc, _, _ in rows:
            taught.setdefault(str(npc), []).append(rid)
    for npc, t in trainers.items():
        rec = sorted(set(taught.get(str(npc), [])))
        for rid in rec:
            recipe_names[rid] = rd.recipes[rid][0]
        add(npc, t, {"r": "t", "p": t.get("skill") or 0, "rc": rec})
    for npc, name, loc in [(int(i), n, {"m": int(m), "x": float(x), "y": float(y), "side": side_})
                           for i, n, side_, m, x, y in lua_table_rows(
            "CommunityAuctioneers.lua",
            r'^\[(\d+)\]=\{name="([^"]+)",side="(\w+)",loc=\{m=(\d+),x=([\d.]+),y=([\d.]+)\}\},')]:
        add(npc, {"name": name, "loc": loc}, {"r": "b" if loc["side"] == "Blackwater" else "a"})
    data = out / "data" / "map"
    (data / "npcs").mkdir(parents=True, exist_ok=True)
    for k in maps:
        maps[k]["count"] = len(by_zone.get(k, []))
    for k, rows in by_zone.items():
        rows.sort(key=lambda r: (r["r"], r["n"]))
        (data / "npcs" / ("%s.json" % k)).write_text(json.dumps(rows, ensure_ascii=False, separators=(",", ":")),
                                                     encoding="utf-8", newline="\n")
    (data / "maps.json").write_text(json.dumps(
        {"art": MAP_ART_URL if MAP_ART else None, "maps": maps,
         "profs": {str(k): v for k, v in PROFESSIONS.items()}}, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8", newline="\n")
    # The search, across every zone: items -> [name, zones selling it]; recipes -> [name, profession, zones
    # where a trainer teaches it or a vendor sells its recipe item]; NPCs -> [id, name, zone, role].
    item_zones, recipe_zones, npc_list = {}, {}, []
    for k, rows in by_zone.items():
        for r in rows:
            npc_list.append([r["i"], r["n"], int(k), r["r"]])
            for i in r.get("it", []):
                item_zones.setdefault(i, set()).add(int(k))
                if i in recipe_of_item:
                    recipe_zones.setdefault(recipe_of_item[i], set()).add(int(k))
            for rid in r.get("rc", []):
                recipe_zones.setdefault(rid, set()).add(int(k))
    for rid in recipe_zones:
        recipe_names[rid] = rd.recipes[rid][0]
    (data / "names.json").write_text(json.dumps({
        "items": {str(i): [item_names[i], sorted(z)] for i, z in item_zones.items()},
        "recipes": {str(r): [recipe_names[r], rd.skill_line(r) or 0, sorted(z)] for r, z in recipe_zones.items()},
        "recipeItems": {str(i): r for i, r in recipe_of_item.items() if i in item_zones},
        "npcs": sorted(npc_list, key=lambda x: x[1])}, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8", newline="\n")
    zones = sorted(((m["n"], k) for k, m in maps.items() if m["t"] == "zone"))
    options = "".join('<option value="%s">%s</option>' % (k, esc(n)) for n, k in zones)
    body = """
<h1>Map</h1>
<p class="lead">Every recorded vendor, trainer and auctioneer. Pick a pin for details.</p>
<div class="tb-map" data-root="$ROOT$">
  <div class="tm-bar">
    <label class="visually-hidden" for="tm-zone">Map</label>
    <select id="tm-zone" class="tm-zone">
      <optgroup label="Continents"><option value="1415">Eastern Kingdoms</option><option value="1414">Kalimdor</option></optgroup>
      <optgroup label="Zones">%s</optgroup>
    </select>
    <label class="visually-hidden" for="tm-search">Search the map</label>
    <input id="tm-search" class="tm-search filter" type="search" placeholder="NPC, item or recipe" autocomplete="off">
  </div>
  <div class="tm-filters" role="group" aria-label="Show">
    <label><input type="checkbox" data-role="v" checked> <span class="tm-key v"></span>Vendors</label>
    <label><input type="checkbox" data-role="t" checked> <span class="tm-key t"></span>Trainers</label>
    <label><input type="checkbox" data-role="a" checked> <span class="tm-key a"></span>Auctioneers</label>
    <label><input type="checkbox" data-role="b" checked> <span class="tm-key b"></span>Blackwater</label>
    <select class="tm-prof" aria-label="Profession"><option value="">All professions</option>%s</select>
    <select class="tm-side" aria-label="Faction"><option value="">Both factions</option>
      <option value="a">Alliance can use</option><option value="h">Horde can use</option></select>
    <span class="tm-count muted small" aria-live="polite"></span>
  </div>
  <div class="tm-wrap">
    <div class="tm-canvas" role="application" aria-label="Map"><noscript><p>The map needs JavaScript. Every NPC
      is also listed on the <a href="$ROOT$vendors/">Vendors</a> and <a href="$ROOT$trainers/">Trainers</a>
      pages.</p></noscript></div>
    <aside class="tm-card" hidden aria-live="polite"></aside>
  </div>
</div>
<p class="small muted">Positions are what players' Tradebook recorded in game, as zone coordinates. Map art &copy;
Blizzard Entertainment.</p>
""" % (options, "".join('<option value="%d">%s</option>' % (k, esc(v)) for k, v in sorted(PROFESSIONS.items(), key=lambda x: x[1])))
    body = ('<link rel="stylesheet" href="$ROOT$static/map.css">\n' + body
            + '<script src="$ROOT$static/map.js" defer></script>\n')
    site.write("map/index.html", "Map", body,
               "Map of WoW Forever's profession vendors, trainers and auctioneers, from Tradebook players' scans.")
    return sum(len(r) for r in by_zone.values())


def privacy_page(site):
    body = """
<h1>Privacy</h1>
<p class="lead">No accounts and no cookies. Everything the site does with your visit.</p>
<div class="prose">

<h2>Settings in your browser</h2>
<p>The site remembers a few choices in your browser's local storage: your region and play type, which auction houses you
show, your faction in lists, the chart's time range and the lowest-price checkbox. A region or play type from a link is kept
only until you close the tab. They never leave your browser; clearing this site's data in your browser
removes them.</p>

<h2>Live prices</h2>
<p>Item and recipe pages ask Tradebook's price server (<code>api.tradebook.cc</code>) for prices. So do the home page and the Auction House page. A
request holds only the region, the auction house, the item numbers, the time range, and how a list is sorted. Names you
search for stay in your browser. The server keeps no log of visitors. It runs behind
Cloudflare, which carries the traffic as it does for every site it serves (see
<a href="https://www.cloudflare.com/privacypolicy/" rel="noopener">Cloudflare's privacy policy</a>).</p>
<p>The prices come from Blizzard's auction house API, about once an hour. That data has no seller or buyer names, and
neither does the server.</p>

<h2>Character lookup</h2>
<p>The <a href="$ROOT$character/">character lookup</a> asks Blizzard's public profile API for the name you type,
and shows only what Blizzard returns (level, race, class, faction, ruleset, guild, professions and recipes).
Nothing is stored: the answer is kept in Cloudflare's cache for up to an hour, then forgotten. Names typed into it
aren't logged.</p>

<h2>Contributing NPC data</h2>
<p>The <a href="$ROOT$contribute/">contribute page</a> sends the <code>/tb export</code> string you paste. What's kept:
the NPC data inside it (no character or account names), its counts, the addon version and the time. It waits for
review and goes into Tradebook only once another player's reports agree.</p>
<p>To stop spam, the page uses <a href="https://www.cloudflare.com/turnstile-privacy-policy/" rel="noopener">Cloudflare
Turnstile</a> (on that page only) to check that a real browser is sending, and allows 5 submissions per hour from
one connection. For that limit, a code made from your IP address is kept for up to 24 hours; the code changes every
day and the address itself isn't stored.</p>

<h2>Visitor counts</h2>
<p>The site uses <a href="https://www.cloudflare.com/web-analytics/" rel="noopener">Cloudflare Web Analytics</a> to
count page views. It sets no cookies, doesn't fingerprint your browser and doesn't follow you to other sites.</p>

<h2>Icons</h2>
<p>Item and profession icons load straight from Blizzard's own icon server, so your browser fetches them from Blizzard.
Everything else (pages, fonts, search, charts) comes from this site.</p>

<h2>The addon</h2>
<p>What Tradebook shares in game, and what it never shares, is on the <a href="$ROOT$about/">About page</a>.</p>

<h2>Contact</h2>
<p><a href="mailto:support@decoupledlane.com">support@decoupledlane.com</a></p>
</div>
"""
    site.write("privacy/index.html", "Privacy", body, "What tradebook.cc and Tradebook's price server do with your visit: "
               "no accounts, no cookies, cookieless visitor counts.")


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
    files = 0
    for path in out.rglob("*"):
        if not path.is_file():
            continue
        files += 1
        total += path.stat().st_size
        if path.suffix in (".html", ".json", ".js", ".css", ".txt"):
            text = path.read_text(encoding="utf-8").lower()
            if any(w in text for w in words):
                bad.append(path.relative_to(out))
    if bad:
        sys.exit("privacy check failed: a private word appears in %d file(s), e.g. %s" % (len(bad), bad[0]))
    if total > SIZE_BUDGET:
        sys.exit("site is %.1f MB, over the %.0f MB budget" % (total / 1048576, SIZE_BUDGET / 1048576))
    if files > FILE_BUDGET:
        sys.exit("site has %d files, over the %d budget (Cloudflare Pages: 20,000)" % (files, FILE_BUDGET))
    return total


def main():
    out = SITE / "dist"
    if "--out" in sys.argv:
        out = Path(sys.argv[sys.argv.index("--out") + 1]).resolve()
    if "--api" in sys.argv:
        global API_META
        API_META = '<meta name="tb-api" content="%s">\n' % esc(sys.argv[sys.argv.index("--api") + 1])
    vendors = {k: v for k, v in load_json(RESEARCH / "community_vendors.json").items() if isinstance(v, dict)}
    add_vendor_stacks(vendors)
    names = Names(load_json(RESEARCH / "site_game_data.json"))
    factions = load_json(RESEARCH / "npc_factions.json", {})
    trainers = {k: v for k, v in load_json(RESEARCH / "community_trainers.json").items() if isinstance(v, dict)}
    set_likely_factions({**vendors, **trainers}, names)

    if out.exists():
        shutil.rmtree(out)
    shutil.copytree(SITE / "static", out / "static")
    shutil.copyfile(ROOT / "Tradebook" / "Media" / "icon.png", out / "static" / "tradebook-icon.png")
    app = SITE / "build" / "app.js"
    if not app.exists():
        sys.exit("site/build/app.js is missing: run `npm ci` and `npm run build` in site/ first")
    shutil.copyfile(app, out / "static" / "app.js")
    shutil.copyfile(app.with_suffix(".css"), out / "static" / "app.css")
    for name in ("map.js", "map.css"):
        shutil.copyfile(SITE / "build" / name, out / "static" / name)
    items_sold = sold_by(vendors)
    rd = RecipeData(names, trainers, vendors, items_sold)
    NO_RECIPES.update(set(PROFESSIONS) - {rd.skill_line(rid) for rid in rd.recipes})
    site = Site(out)
    site.write("404.html", "Not found", """
<h1>Not found</h1>
<p class="lead">It may be an item or NPC Tradebook hasn't seen yet.</p>
<p class="actions"><a class="button ghost" href="$ROOT$">Home</a></p>
""", root="/", listed=False)
    about_page(site, len(vendors))
    addon_page(site)
    browse_page(site)
    privacy_page(site)
    blackwater_page(site, names)
    contribute_page(site)
    changelog_page(site)
    search_page(site)
    vendors_index(site, vendors, names, factions)
    auction = auction_items()
    items = priced_items(rd, items_sold, auction)
    rd.paged = names.paged = items
    for npc_id, v in vendors.items():
        vendor_page(site, npc_id, v, names, factions)
    home(site, rd)
    if "--addon-items" in sys.argv:
        addon_items(items, auction)
    for item_id in sorted(items):
        item_page(site, item_id, items_sold.get(item_id, []), names, factions, rd)
    trainers_index(site, trainers, names, factions)
    for npc_id, t in trainers.items():
        trainer_page(site, npc_id, t, names, factions, rd)
    recipes_pages(site, rd)
    train_pages(site, trainers, names, factions)
    limited_page(site, rd, names, factions)
    disenchant_page(site, names)
    search_index(out, vendors, items_sold, names, trainers, rd)
    item_links(site, out, items)
    character_page(site, rd, out)
    map_page(site, out, vendors, trainers, names, factions, rd)
    gaps_page(site, vendors, trainers, names, factions)
    write_sitemap(site)
    total = check_output(out)
    print("site: %d pages, %.1f MB, release %s (%s) -> %s" % (site.pages, total / 1048576, site.version, site.date, out))


if __name__ == "__main__":
    main()

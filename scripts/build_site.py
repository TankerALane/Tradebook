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

    def write(self, rel, title, body, description="", root=None, wide=False):
        """Write one page at rel (e.g. 'vendor/3413/index.html'); links are relative so the
        site also works opened from disk (root: override, e.g. "/" for the 404 page, which the
        server shows at any address)."""
        depth = rel.count("/")
        if root is None:
            root = "../" * depth if depth else "./"
        body = body.replace("$ROOT$", root)
        page = self.base.substitute(title=esc(title), description=esc(description), root=root, body=body,
                                    mainclass="wide" if wide else "",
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


def recipe_count():
    """Recipes Tradebook knows skill-up colours for (Data/SkillLevels.lua, Forever's own data)."""
    text = (ROOT / "Tradebook" / "Data" / "SkillLevels.lua").read_text(encoding="utf-8")
    return len(re.findall(r"^\[\d+\]=\{", text, re.M))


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
    ("share", "Shared with other players",
     "Vendor and trainer scans pass quietly between Tradebook players in game, on a hidden channel."),
    ("tree", "Reagent trees",
     "What each recipe needs, which of your characters have it, and the nearest vendor selling the rest."),
    ("level", "Level up faster",
     "A leveling plan to your skill cap, shopping lists, and the nearest trainer for your next rank."),
]


def home(site, vendors, items_sold):
    cards = "".join('<div class="card">%s<h3>%s</h3><p>%s</p></div>' % (ICONS[i], esc(t), esc(d))
                    for i, t, d in FEATURES)
    new = changelog_section(site.version)
    whatsnew = ""
    if new:
        whatsnew = """
<section class="band">
  <div class="band-inner">
    <h2>New in {v}</h2>
    <div class="whatsnew">{new}</div>
    <p class="small"><a href="$ROOT$changelog/">Full changelog</a></p>
  </div>
</section>""".format(v=esc(site.version), new=new)
    try:
        released = datetime.date.fromisoformat(site.date).strftime("%b %d, %Y")
    except ValueError:
        released = site.date
    body = """
<section class="band">
  <div class="band-inner hero">
    <div>
      <p class="eyebrow">Profession companion for WoW Forever</p>
      <h1>Every recipe, every alt, one book.</h1>
      <p class="lead">Tradebook replaces the default Professions window with a better one, tracks every
      character's crafts, shows where to get every recipe, and shares vendor and trainer data with the
      whole community.</p>
      <p class="actions"><a class="button" href="{cf}" rel="noopener">Download on CurseForge</a>
        <a class="button ghost" href="$ROOT$search/">Search vendors and items</a></p>
      <p class="credit">Free and open source (MIT) &middot; by Decoupled Lane Studio</p>
    </div>
    <div class="pwin" aria-hidden="true">
      <div class="pwin-head"><b>Alchemy</b><span>Skill 245 / 300</span></div>
      <div class="pwin-body">
        <ul class="pwin-list">
          <li class="on d0">Major Healing Potion</li>
          <li class="d0">Flask of the Titans</li>
          <li class="d1">Greater Fire Protection</li>
          <li class="d2">Elixir of the Mongoose</li>
          <li class="d3">Swiftness Potion</li>
        </ul>
        <div class="pwin-detail">
          <div class="title">Major Healing Potion</div>
          <div class="label">Reagents</div>
          <div class="reagent"><span>Golden Sansam</span><span class="ok">2 / 2</span></div>
          <div class="reagent"><span>Mountain Silversage</span><span class="no">0 / 1</span></div>
          <div class="reagent"><span>Crystal Vial</span><span class="ok">5 / 1</span></div>
          <div class="pwin-create">Craft</div>
        </div>
      </div>
      <div class="pwin-tabs"><span class="on">Alch</span><span>Smith</span><span>Tailor</span><span>Ench</span><span>Cook</span><span>Camp</span></div>
    </div>
  </div>
</section>
<section class="band alt">
  <div class="band-inner stats-inner stats">
    <div><strong>{recipes:,}</strong><span>recipes tracked</span></div>
    <div><strong>{v:,}</strong><span>vendors scanned</span></div>
    <div><strong>{items:,}</strong><span>items for sale</span></div>
    <div><strong>{released}</strong><span>last data release</span></div>
  </div>
</section>
<section class="band" id="features">
  <div class="band-inner">
    <h2>What it does</h2>
    <p class="lead">Built to feel like part of the game, with the details the default window never had.</p>
    <div class="cards">{cards}</div>
  </div>
</section>
<section class="band alt">
  <div class="band-inner center">
    <h2>How the data stays fresh</h2>
    <div class="steps">
      <div class="step"><div class="step-num">1</div><h3>You play</h3>
        <p>Open a vendor or a trainer and Tradebook records what it sells or teaches.</p></div>
      <div class="step"><div class="step-num">2</div><h3>Shared in game</h3>
        <p>Your scans pass quietly to other Tradebook players. Only NPC data, never your characters.</p></div>
      <div class="step"><div class="step-num">3</div><h3>Everyone benefits</h3>
        <p>What two or more players agree on ships in the next release, and on this site.</p></div>
    </div>
    <p class="small"><a href="$ROOT$about/">What is shared, and what isn't</a></p>
  </div>
</section>
{whatsnew}
""".format(cf=CURSEFORGE, recipes=recipe_count(), v=len(vendors), items=len(items_sold), released=esc(released),
           cards=cards, whatsnew=whatsnew)
    site.write("index.html", "Tradebook - Profession companion for WoW Forever", body,
               "Tradebook: a profession companion for WoW Forever, with a vendor and trainer database built by its players.",
               wide=True)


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
<p class="lead">Every Tradebook release. New data ships with each one.</p>
<div class="changelog">{parts}</div>
""".format(parts="".join(parts))
    site.write("changelog/index.html", "Changelog", body, "Every Tradebook release and what changed.")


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
    changelog_page(site)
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

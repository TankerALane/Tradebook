# Tradebook website: plan

Status: **phase 1 live at https://tradebook.cc** (2026-11-30): home, vendors, vendor pages,
item pages, search, About, 404, the build script and the Website workflow (publishes on every
v* tag; hand runs publish a preview, or live with "Publish live"). Cloudflare Pages project
`tradebook` (tradebook-4wn.pages.dev), custom domains tradebook.cc and www.tradebook.cc.
Phase 2 built 2026-11-30 (preview first): trainer list and pages (ranks, recipes taught, the
skill a crafting trainer trains from), Disenchanting, Help fill the gaps, the growth chart on
the home page (vendors and trainers per release; colours validated with the dataviz checks),
trainers in search. Layout follows the 2026-11-29 mockup in Decoupled Lane colours.
After phase 3 (2026-11-30): faction filter (remembered in localStorage), Where to train
pages (train/<profession>/), Limited stock (limited/), link previews (Open Graph) and sitemap.xml.
Phase 3 built 2026-11-30 (preview first): Recipes (a list per profession, a page per recipe).
Names, crafted item and count, reagents and category come from Forever's own tables
(SpellName, SpellEffect, SpellReagents, SkillLineAbility, TradeSkillCategory via wago.tools),
checked against 2,494 recipes read in game: all matched. Recipes with no category or under
"SEASON OF DISCOVERY" are hidden, as in the addon (2,203 shown). Skill to learn and sources
follow the addon's order: trainers read in game, the checked recipe-vendor data, drops
(RecipeDrops), quests, then classic data marked unconfirmed. build_site.py reads the addon's
generated Lua data files directly (lua_tables). Item pages list "Made by" / "Used in".

A static website at **tradebook.cc** that shows Tradebook's community data (vendors, trainers,
recipes, disenchanting) so players can search it outside the game, plus stats on how the data
grows. It is rebuilt and published by a GitHub Action on every release.

## 1. Goals and non-goals

Goals
- A home page for Tradebook: what it does, CurseForge download, live counts, what's new.
- Search the community data outside the game, on a PC or a phone, with links people can share.
- Show the data exactly as the current release ships it (confirmed, 2+ players).
- No upkeep between releases: no server, no database, no accounts.

Not doing (decided 2026-11-30)
- No sharing or uploads through the website. Data keeps coming only from in-game sharing and
  "import npc data".
- No sign-in, no profiles, no companion app.
- No Blizzard art (map images, item icons, textures). See section 8.

## 2. Where the data comes from

The site is built **only** from files in the repo at the release tag. It never reads anyone's
SavedVariables.

| Site data | Source in the repo | Notes |
|---|---|---|
| Vendors: name, location, items with price, stock, token cost, last seen | `docs/research/community_vendors.json` | 759 vendors, 10,487 item rows, 1,567 different items. 7 vendors have no location. |
| Trainers: name, profession, location, services (skill needed, cost), last seen | `docs/research/community_trainers.json` | 202 trainers. |
| Item names, quality, required level, vendor buy/sell price | **New:** `docs/research/items.json`, made from Forever's ItemSparse table | The community data has item IDs only, no names (checked). See section 4. |
| Zone names for locations | Forever's UiMap table (already read by `update_game_data.py`) | |
| Which vendor sells which recipe | `Tradebook/Data/RecipeVendors.lua` | Includes the "seen in game" corrections. |
| Recipe sources, required skill | `Tradebook/Data/SourceData.lua`, `Sources.lua` | LibProfessionDB data (MIT), marked unconfirmed where it is. |
| Skill-up colours (orange/yellow/green/grey) | `Tradebook/Data/SkillLevels.lua` | From Forever's own tables. |
| Disenchant results | `Tradebook/Data/CommunityDisenchants.lua` + `DisenchantBands.lua` | 450 disenchants, 19 bands. |
| Counts per release, "what's new" | `CHANGELOG.md` | Each release's Data section has "N vendors, N items" lines. |

To check before building (guesses):
- Recipe names, crafted item and reagents for the Recipes pages: likely from Forever's
  SkillLineAbility (already downloaded), SpellName, SpellEffect and SpellReagents tables on
  wago.tools. Needs a quick test that the tables exist for the Forever build and match what the
  game shows.
- NPC faction (Horde/Alliance/both) is not in the addon's scans. Since 2026-11-30 Tradebook Dev
  notes which factions open each vendor/trainer window (`docs/research/npc_factions.json`,
  exported during "import npc data"; opened from both sides = neutral). The site shows a
  faction tag and filter for NPCs in that file and "faction unknown" for the rest; coverage
  grows as the maintainer plays both sides.

## 3. Pages

All pages work without JavaScript (pre-built HTML); search and filters use a little JavaScript on
top. Every vendor, trainer, item and recipe has its own address, so links can be shared.

| Page | Address | Content |
|---|---|---|
| Home | `/` | What Tradebook does (short, with screenshots from `/tb shots`), CurseForge button, counts (vendors, items, trainers, services, disenchants), "New in vX.Y.Z" from the CHANGELOG, growth chart. |
| Search | `/search?q=` | One box over vendors, trainers, items and recipes. Runs in the browser over a small index. |
| Vendors | `/vendors/` | List with filters: zone, sells recipes, has limited stock. |
| Vendor | `/vendor/<npcID>/` | Looks like a merchant window: item names in quality colours, price in gold/silver/copper, token costs, "limited" tag, last seen date. Zone + coordinates with a "Copy /way" button. |
| Item | `/item/<itemID>/` | Where to buy it: each vendor with price, zone, distance not shown (no player position). Recipes that use it, if the recipe data is ready. |
| Trainers | `/trainers/` | By profession, then zone. Shows the highest rank each teaches and the skill it trains from (the Roxxik/Nogg rule from Core/Trainers.lua). |
| Trainer | `/trainer/<npcID>/` | Services with skill needed and cost; rank-ups highlighted. "Copy /way". |
| Recipes | `/recipes/<profession>/` | Recipes with required skill, skill-up colour ranges, how to learn (trainer, vendor, drop), crafted item and reagents. **Only if the check in section 2 works out**; otherwise v2. |
| Disenchanting | `/disenchanting/` | What each band gives, from community results, and how many disenchants back it. |
| Help fill the gaps | `/gaps/` | Zones and professions with few scans, and vendors/trainers our data names but nobody has opened yet (for example recipe vendors from RecipeVendors.lua with no community scan). Points players back to in-game sharing. |
| About | `/about/` | How in-game sharing works (what is sent, what isn't, the 2-player rule), privacy, credits, "not affiliated with Blizzard", support@decoupledlane.com. |

Data pages show "Data from Tradebook vX.Y.Z, released <date>" so people know how fresh it is.

## 4. Build

New script `scripts/build_site.py` (Python, like the other scripts; reads Lua data files the same
way the import scripts do):

1. Read the sources in section 2.
2. Write HTML pages from simple templates in `site/templates/`.
3. Write the search index and small JSON files to `site/dist/data/` (estimated 1-2 MB in all,
   compressed; a guess until built).
4. Copy `site/static/` (CSS, JS, fonts, logos).
5. **Privacy check:** fail the build if any page or data file contains the maintainer's
   character names, account name or email (the same list the import check uses), or anything
   that looks like a player hash.
6. **Size check:** fail if the site grows past a set budget (to catch a bad data export early).

Item names (`docs/research/items.json`): made by `scripts/update_game_data.py` from ItemSparse
(name, quality, required level), limited to items the community data and recipes use. It comes
in through the weekly **Game data check** pull request, like SkillLevels.lua today, so the site
build itself never downloads anything at release time.

Page count: about 760 vendors + 200 trainers + 1,600 items + recipe pages, roughly 3-4k files.
Cloudflare Pages allows 20,000 files per site on the free plan (to confirm).

## 5. Repo layout

```
site/
  templates/      HTML templates (base layout, one per page type)
  static/         CSS, search JS, fonts, brand images
  dist/           build output (git-ignored)
scripts/build_site.py
docs/research/items.json
.github/workflows/site.yml
```

`.pkgmeta`: add `site` to `ignore`, so the website never goes into the addon zip on CurseForge.

## 6. GitHub Action: `.github/workflows/site.yml`

- Runs on a pushed `v*` tag (same trigger as `release.yml`, but a **separate workflow**, so a site
  problem never blocks the CurseForge release) and by hand from the Actions tab.
- Steps: check out the tag, set up Python, run `scripts/build_site.py`, run the tests for the
  build script, deploy `site/dist` to Cloudflare Pages with Cloudflare's official deploy action.
- Repo secrets (referenced by name only, never written anywhere): `CLOUDFLARE_API_TOKEN` (a
  token limited to editing Pages), `CLOUDFLARE_ACCOUNT_ID` and `TB_PRIVATE_WORDS` (comma
  separated words the site must never contain: character and account names, email). In
  Actions the build fails without `TB_PRIVATE_WORDS`; locally it reads the git-ignored
  `site/.private_words`.
- The hand-run version can deploy a preview address instead of tradebook.cc, to check changes
  to the site itself before a release.

## 7. Domain

- tradebook.cc is the main site, added to Cloudflare, connected to the Pages project as its
  custom domain.
- `www.tradebook.cc` redirects to `tradebook.cc`.
- `decoupledlane.com/tradebook` redirects permanently to `tradebook.cc`.
- After launch: the TOC's `X-Website` and the CurseForge description point to tradebook.cc
  (GitHub stays linked from the About page).
- Support email stays `support@decoupledlane.com`.

## 8. Look and branding

- Colours from the Decoupled Lane Studio logo files: background `#0E1E2E` to `#081420`, panels
  `#11263A`, copper `#E0904F` for headings and prices, cream `#F4F1EA` for text, muted
  `#9FB3C4`, teal `#4CD3B6` for links, buttons and "confirmed" tags (`#2E9C86` on light
  backgrounds).
- Item names in the standard WoW quality colours (grey, white, green, blue, purple): this gives
  most of the WoW feel without game art.
- Fonts: Inter for text (as in the logo), a free serif from Google Fonts for page titles only.
  No Friz Quadrata (Blizzard's licensed font).
- The Tradebook icon (flame and book, `Tradebook/Media/icon.png`) is the site logo and favicon.
  Footer: Decoupled Lane Studio icon + "Tradebook by Decoupled Lane Studio", linking to
  decoupledlane.com.
- Item icons (decided 2026-11-30): loaded unmodified from Blizzard's own icon server
  (render.worldofwarcraft.com), never copied onto the site. Blizzard's Legal FAQ allows its images
  on web pages "within certain limits" (non-commercial, unmodified, copyright notice kept,
  revocable); the footer carries Blizzard's copyright line. `SHOW_ICONS` in build_site.py turns
  them all off. New Forever icons not on Blizzard's server yet show the question mark.
- Otherwise no Blizzard map images or textures. Locations are zone + coordinates with a
  "Copy /way" button; an NPC can link to its forever.warcraftdb.com page for a map.
- Dark theme by default, readable on phones (tables turn into cards on narrow screens).
- The addon's own look does not change.

## 9. Privacy and legal

- The site collects nothing: no forms, no accounts, no cookies.
- Visitor counts: Cloudflare Web Analytics (cookie-free), or nothing.
- Footer: "Tradebook is a fan-made addon, not affiliated with or endorsed by Blizzard
  Entertainment. World of Warcraft is a trademark of Blizzard Entertainment."
- Credits: LibProfessionDB (MIT) for recipe source data. QuestieDB data is not used on the site.
- The About page explains what in-game sharing sends (NPC data only; players told apart only by
  a short hash that is never exported).

## 10. Phases and rough effort (guesses)

| Phase | Content | Effort |
|---|---|---|
| 1 | Item names file; build script; Home, Vendors, Vendor, Item, Search, About; workflow; domain | 1-2 weekends |
| 2 | Trainers, Trainer, Disenchanting, Help fill the gaps, growth chart | 1 weekend |
| 3 | Recipes pages (after the data check in section 2) | 1 weekend |
| Later | Faction filter, installable offline version, more languages | as needed |

## 11. Before the first build (for the maintainer)

- Add tradebook.cc to a Cloudflare account and create the Pages project.
- Create the Pages project named `tradebook` (Direct Upload) and attach tradebook.cc to it.
- Create the Pages-only API token and add the three repo secrets (section 6).
- Decide whether to show Cloudflare Web Analytics.
- Pick 3-5 screenshots for the home page.

## 12. First step

Generate `docs/research/items.json` from ItemSparse and check how many of the 1,567 vendor
items get a name. Then build the Vendor page on its own as a test, and look at it together
before doing the rest.

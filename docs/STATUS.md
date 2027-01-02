# Tradebook 2.0 status

Plan: `docs/PLAN.md`. Newest at the top.

## 2027-01-02
- Redesign phase 1 (`docs/REDESIGN_PROGRESS.md`): price server collects US, EU, KR and TW and estimates sales; new website
  published live. Cloudflare: rate limit 10 -> 100 requests per 10 s, browsers follow the server's cache times.

## 2026-12-31
- Item tooltips: "Vendor pays" line above the auction prices (Auction.VendorLine, Prices.VendorPays), left out
  with Auctionator installed or when the game shows its own Sell Price. Setting priceTooltipVendor. Covered by
  tests, not yet confirmed in game.
- **v2.1.0 released** (tag on 3fab816): dry run checked (97 files, 83 TOC entries, 4 libraries, no private
  words); CurseForge + GitHub release uploaded.

## 2026-12-30
- NPC data imported: 988 vendors, 266 trainers, 28 auctioneers, 5,704 disenchants in 44 bands, 1,101 confirmed
  factions. Published live.
- **v2.0.7 released** (tag on 7f9b19c, data only): dry run checked (97 files, 83 TOC entries, 4 libraries, no
  private words); CurseForge + GitHub release uploaded.

## 2026-12-28
- CPU spikes (35-40% for a moment in the AddOns list) reported on 2.0.5. Measured in game with the first fixes
  in: about 2% on average, 1.4% while crafting, slowest crafting redraw 29 ms. 2.0.5 itself wasn't measured.
- Redraws only for item loads Tradebook asked for; an item is asked for at most once a minute; heard reports
  update per NPC (window redraw at most every 10 s); the recipe index is kept between crafts (this last one
  covered by tests, not yet confirmed in game).
- Still slow, once each: making a leveling plan (about 0.13 s), first opening of a profession (about 0.2 s).
- **v2.0.6 released** (tag on ac13bde): dry run checked (97 files, 83 TOC entries, 4 libraries, no private
  words); CurseForge + GitHub release uploaded.

## 2026-12-27
- Disenchant button (Enchanting tab and Professions tab). Professions opened in combat no longer leaves the
  game's window on screen but invisible; Tradebook takes over when combat ends. Covered by tests with a mocked
  client; not yet confirmed in game.
- CurseForge report that Waylaid Crates can't be stocked with Tradebook on: not reproduced. The invisible window
  is a possible cause; the reply asks the reporter for details.
- NPC data imported: 976 vendors, 263 trainers, 28 auctioneers, 5,218 disenchants in 41 bands, 1,066 confirmed
  factions.
- **v2.0.5 released** (tag on 7ee4376): dry run checked (97 files, 83 TOC entries, 4 libraries, no private
  words); CurseForge + GitHub release uploaded.

## 2026-12-22
- NPC data imported twice: 963 vendors, 261 trainers, 27 auctioneers, 4,187 disenchants in 41 bands, 997
  confirmed factions. Translated NPC names fixed by hand from forever.warcraftdb.com. Published live.
- **v2.0.4 released** (tag on f6eba37, data only): dry run checked (97 files, 83 TOC entries, 4 libraries, no
  private words); CurseForge + GitHub release uploaded.

## 2026-12-16
- NPC data imported three times (2026-12-14 to 16): 950 vendors, 255 trainers, 25 auctioneers, 3,571
  disenchants, 915 confirmed factions. Trainer services from other-language clients are left out of the
  shared data (merge_vendor_shares.py keeps English names only). Published live.
- **v2.0.3 released** (tag on fd3818e): dry run checked (97 files, 83 TOC entries, 4 libraries, no private
  words); CurseForge + GitHub release uploaded.

## 2026-12-11
- Play types: PvP (110/116), RP (119/120/121) and RP-PvP (123/125) houses confirmed with dev browse scans
  (docs/research/ah_ingame.md); PvP Horde 113 and RP-PvP Horde 124 by pattern only (Horde creation blocked).
  Website play type picker, published live. Addon Auction.HOUSES has the confirmed ids.
- Prices: limited-stock vendor items no longer price crafting or shopping lists; windows redraw after a scan.
  Performance: redraw throttled to 1.5 s while crafting, vendor index rebuilt only for vendor news (measured in
  Orgrimmar: about 1 redraw per craft, max 19 ms).
- Website: every auction house item has a page (3,274 more named from forever.warcraftdb.com, icons matched the
  game's Item table for all); 9,640 item pages, 13,034 pages in all. Weekly game data update names new ones.
- **v2.0.2 released** (tag on d087c4a): dry run checked (97 files, 83 TOC entries, 4 libraries, no private
  words); CurseForge + GitHub release uploaded.

## 2026-12-10
- **Phase 4 (website) built**, steps 1-8 committed (site/DEPLOY.md): price box and history chart on item pages,
  craft cost on recipe pages, house selector, `/i/<id>`, Blackwater and privacy pages, Web Analytics; Pages
  Functions for character lookup, link previews with live prices and Contribute NPC data (Turnstile, 5/hour,
  D1 `tradebook-contrib`; first submission received from the preview); `/tb export` (TBX1); vendor stack sizes.
- Map (step 8): `/map/` with Leaflet, zone and continent views, filters, search, cards, deep links. Geometry from
  UiMapAssignment (`data/maps.json`); revealed map art extracted with TACTTool (`scripts/map_art.py`), outside
  git, served from Pages project `tradebook-maps` at maps.tradebook.cc. `MAP_ART=off` (repo variable) = grid.
- **Checkpoint I passed** (step 9): preview loads live prices, history, link previews, Functions; with the
  TrueNAS app stopped the item page says "Live prices are offline right now" and the rest works (prices
  Cloudflare already cached are served stale); prices back after restart.
- **Phase 5 started.** Step 1: game-data.yml PRs carry every generated file (VendorStacks, Cooldowns,
  data/maps.json) and an items/recipes added/removed/changed summary; .pkgmeta skips server/tools/data; PR #6
  (1.60.1.71346) waits for review, #2/#4 closed. Step 2: prices on by default; upgrade tested on a copy of
  real SavedVariables made 1.18.3-shaped (14 characters, 2500 recipes, 556 vendors, 160 trainers, settings all
  kept; format version stays 5); size 5.7 MB, prices 0.67 MB for 2 houses x 2 days, about 2.3 MB expected for 3
  houses x 7 days (unmeasured: a real week, login time); "heard" is 2.9 MB (1.x data, may need trimming
  later); no secrets in git; CHANGELOG, CurseForge description, README, docs/AI_USE.md, Auctionator-only
  texts updated.
- **Checkpoint J passed** (release.yml dry run, run 48624729747, commit 6bab4c0): one Tradebook/ folder, 96
  files, 572 KB zipped; all 82 TOC entries present and every addon .lua listed in the TOC; new data files in
  (VendorStacks, Cooldowns, CommunityAuctioneers with 6 auctioneers) plus Auction, PriceShare, Share, Web;
  prices default on; only the 4 allowed libraries; no server/site/data/dev/docs/tests, no private words, no
  @project-version@ left. NPC data the same as v1.18.3 (887 vendors, 239 trainers). The dry-run version
  reads v1.18.0-29 because v1.18.1-3 were tagged on a patch branch; a v2.0.0 tag fixes it.
- NPC data imported (SavedVariables 11:21): 892 vendors (+5), 242 trainers (+3), 36 disenchant bands (1,292
  disenchants), 696 NPC factions (+61), 6 auctioneers; website submission #1 merged (all its NPCs confirmed
  by the in-game scans). 650 of 650 recipes seen at vendors confirmed; 5 limited-stock recipes were missing
  from their windows (sold out), left as they are.
- Game data PR #6 (1.60.1.71346) merged. Every auction house item gets a page: price server GET /v1/items
  (ids listed in the last 30 days, 7,841), site 9,787 files / 67 MB; preview checked.
- **v2.0.0 released** (tag on 39eed51): CurseForge + GitHub release uploaded, tradebook.cc live (map, prices,
  every auction house item), checked after the tag. 24-hour TrueNAS report done (server/DEPLOY.md 9b).
- After the tag: CurseForge description pasted. No r/wowforever post (user's decision; the subreddit may not
  allow AI-generated addons). docs/AI_USE.md is kept for wherever a disclosure is needed.
- Website fixes after the release, each published live and checked:
  - Browsers kept old CSS, JS and data for 4 hours (Cloudflare Browser Cache TTL), so the live site looked
    broken and search missed new items. Static files and data now carry `?v=` stamps (content hash; build
    id for data and JSON fetches), 285730a.
  - That stamp leaked into search result links, which then opened the home page (529ecf6).
  - **New home page** (0ee428e): search first, with results as you type (the search index loads on first
    use), example searches, data counts; tiles for map, recipes, Blackwater, character lookup and
    contributing; the addon pitch with an auction prices card; growth chart and how the data stays fresh.
    The long what's-new section is gone; the hero links the changelog.
  - Changelog page (27ca1d3): paragraphs, bold sub-headings, nested bullets and links now show; the oldest
    release was missing and is back (44 releases).
- Stale game-data PR #1 (1.60.1.70959) closed.
- NPC data imported (SavedVariables 13:42, fd71b39): 906 vendors (+14, all from other players, 2+ agree),
  243 trainers (+1), 1,431 disenchants, 732 NPC factions (+36), 6 auctioneers unchanged; no website
  submissions pending. Vendor 13217 came in with an Italian name, fixed to Thanthaldis Snowgleam
  (forever.warcraftdb.com). Own visits unchanged since the last import (650 of 650 recipes confirmed).
  74 vendors and 30 trainers from one player only left out (8 with non-English names). Published live on
  tradebook.cc; reaches addon players with the next release.
- 47 NPC faction entries had names from other-language clients (mostly Chinese, some Spanish); replaced
  with English names from forever.warcraftdb.com. export_factions.lua now keeps a name once known. The
  names aren't shown anywhere (site and addon use only the faction).
- **v2.0.1 released** (tag on 6b6e931, data only): dry run checked (96 files, 82 TOC entries, 4 libraries,
  no private words); CurseForge + GitHub release uploaded; tradebook.cc shows v2.0.1.

## 2026-12-08
- **Phase 2 started.** Decisions: Scan button + optional auto-scan (off by default); Blackwater told by the
  deposit (5% vs 25%), then auctioneer NPC ids, then the subzone; first build = items 1-3 together.
- Built `Tradebook/Core/Auction.lua`: house detection, browse scan (button under the AH, `/tb scan`), price
  store `TradebookDB.prices["<playType>:<side>"]` (latest lowest price/quantity/time + 7 daily lows, pruned
  after 14 days). Off until 2.0: `/tb prices on`. Tests for the pure parts.
- In-game test passed: Thunder Bluff → `normal:Horde` #114 (deposit), 7,107 items; Booty Bay → `normal:Blackwater`
  #117 (deposit), 4,583 items. Against the API dumps (taken ~20 min earlier): same lowest price for 78% / 88% of
  items, within 10% for 94% / 96%. Size ~290 KB per house now, ~700 KB with 7 days of lows.
- The Scan button is a tab after the AH's tabs (Auctionator's too), built from the AH's own tab template,
  same gap as the AH's tabs, pulsing while scanning. Lessons: the AH window loads on the first AUCTION_HOUSE_SHOW
  (wait for it); Auctionator's tabs are not the AH's direct children; never read positions of frames outside
  the AH (protected frames give secret values). `/tb prices tab` reports where the tab is.
- Items 4-5 built: `Prices.Get` picks your scan, then Auctionator (labelled "your scan, 3 h"); price features
  work without Auctionator when prices are on. Tooltip lines (your house, then the other houses: no Shift, it clashes with Auctionator's stack totals; no "net"
  line (the per-house cut belongs in the profit math: to do); trend vs earlier daily lows). Auctioneer left out (not known to exist for Forever's AH). The
  tradebook.cc history hint waits for the site. Tested in game; committed (b30b3f0).
- Profit cut per house (Prices.Cut: 15% at an open Blackwater AH, else 5%).
- Item 6 step 1 built: `Core/PriceShare.lua` (claim, changed items, profession first, base-36 messages on idle
  lanes, checks, `TradebookDB.sharedPrices`, "shared scan" in the source order and tooltips, `/tb prices sim`).
  Two-account test passed: 7149 items sent in 334 messages, all kept.
  Whisper rate measured (`/tbdev nettest rate`): 660 of 660 full-size whispers arrived, none refused, up to 8/s.
- Item 6 step 2 built: catch-up by whisper (PCATCH / PCLAIM, parts by item ID mod 8, fresher data claims sooner,
  the first claimer takes unclaimed parts after 10 s, 4 whispers/s over 4 prefixes via `Net.Whisper`, stops and
  hides "No player named" when the asker logs off; whispered prices only within 10 min of asking).
  Asks 40 s after joining the channel, once a session, for houses with nothing newer than 30 min;
  `/tb prices catchup` asks now. Two-account test passed (2026-12-09): asked about 2 houses, 11545 of 11545
  whispered prices kept (Blackwater 5398 = the sender's 5398); the sender answered 16 parts in 551 messages.
  **Item 6 done.** `/tb prices` opens a copyable window.
- Item 7 built (decided 2026-12-09: /i/<id> on the site now, Alt+right-click on by default, placement left to me):
  `Web.Prices` = tradebook.cc/i/<id>?h=<house> (house key as normal-horde); recipe cost section line, Alt+right-click
  (bags, chat links; settings.webAltRight; off with AH/mail/trade open), Vendors tab item right-click, `/tb link`.
  All only with prices on. Site: `data/item-links.js` + `i/index.html` forwarding to the item or recipe page (keeps
  `?h=`), `_redirects` rewrite `/i/:id /i/ 200`. No footer line (window already busy). Tested in game 2026-12-09: every
  link works, Alt+right-click shows the box without using the item. `/i/` published live (v1.18.3). **Item 7 done.**
- Item 8 built (decided 2026-12-09: Booty Bay only until Gadgetzan/Everlook are confirmed Blackwater in game; placement
  left to me): `Auction.BLACKWATER_SPOTS` (O'reely 15681, map 1434 26.6/76.4), nearest by world position, route
  hint across continents (Kalimdor: boat from Ratchet), `/tb blackwater` (`/tb bw`) prints and sets a waypoint
  (TomTom or the game's own). Recipe cost section: "Materials X cheaper at Blackwater" when the saving is at least
  50s and 10% of the materials compared; click = directions. Tested in game 2026-12-09 (line, click and
  `/tb blackwater` all work; tooltips left as they are). **Item 8 done.**
- Item 9 built (decided 2026-12-09: record only when the deposit check or a sure-known auctioneer tells the house;
  uses = directions, faster detection, community data file): `db.auctioneers[npc] = { name, loc, side, sides,
  seenAt }` (db.auctionNpcs kept as is), announced like a scan (kind "auctioneer", share line
  `A~npc~name~m~x~y~seenAt~F|B` + `F~A~...`; older copies skip it), caught up and passed along like vendors.
  `Auction.KnownSide`: own visits, Auction.NPCS, `Data/CommunityAuctioneers.lua`, heard 2+ players = sure (decides
  at once, no deposit retries); auctionNpcs (may be a zone guess) = "seen before", after the retries.
  `/tb blackwater` adds any sure Blackwater auctioneer with a location (`Auction.BlackwaterSpots`). New exporter
  `scripts/research/export_auctioneers.lua` (own + heard 2+ + dev probe). Data file: Stampi 8674, Gullem 8722,
  Wabang 8724 (faction), O'reely 15681, Graves 15677 (Booty Bay) and **Beardo 8661, Gadgetzan (Blackwater, deposit-confirmed 2026-12-09)**.
  Tested 2026-12-09: Thunder Bluff, Gadgetzan and Booty Bay visits recorded (deposit); `/tb blackwater` in
  Kalimdor points to Beardo. **Item 9 done.** Everlook still unvisited.
- Item 10 built (decided 2026-12-09: note when 2+ players send a higher version or protocol, once per newer
  version, also in `/tb prices`): `Net.PROTOCOL = 2` as the first letter of the session tag ("g"; protocol 1 =
  hex tags, before 2.0), so it's on every message and older copies' patterns still match. Versions come from
  the TBV1/TBR1 share header (`Net.CountNewer`, `Net.IsNewer`; a dev copy's "@project-version@" is never told).
  Saved as `db.newerSeen = { version, protocol }`. Checked against the released v1.18.3 Net/Share code (old
  copies read the new tags, shares, controls and relays; new reads old). In game 2026-12-09: no errors, messages
  sent. **Item 10 done.**
- Item 11 built: Prices settings page (subcategory "Prices" under Tradebook; `Auction.SetEnabled`): prices on/off,
  priceTooltip, priceTooltipOthers, autoScan + autoScanHours slider (1-24), priceShareSend/Receive, webAltRight;
  sub-options greyed while prices are off. CHANGELOG "What's new in 2.0" (under Unreleased). `.pkgmeta` checked
  against the v1.18.3 zip: only `Tradebook/` + LICENSE/README/CHANGELOG are packaged (server/, tools/ can't get
  in); every addon file is in the TOC. Tested in game 2026-12-09 (page, greying, slider, tips). **Item 11 done:
  Phase 2 complete.**
- **Phase 3 (price server) started 2026-12-09.** Code in `server/` (npm workspaces: packages/shared price math +
  test vectors also checked by the Lua tests, fetcher, api; Postgres 17 roles tb_writer/tb_reader; daily
  partitions; Dockerfiles; docker-compose.dev.yml; .github/workflows/images.yml → GHCR). Local Docker run OK:
  15 houses in ~30 s, ~180 MB, ~44k history rows per Blizzard update (updates seen 90 min apart), projected
  9–12 GB year one; backups keep 7 (user, 2026-12-09). Checkpoints B–H done 2026-12-09 (server/DEPLOY.md):
  GHCR images public; TrueNAS app "tradebook" (server/docker-compose.truenas.yml, data in
  /mnt/smbshare/tradebook, outside the Backblaze-backed misc_apps); tunnel api.tradebook.cc; Cloudflare cache,
  /v1/ rate limit, Full (strict); Uptime Kuma (health + `"stale":false`); backup test restore OK (15 houses,
  63,709 current, 108,989 history rows). Next: 24-hour TrueNAS report, then Phase 4 (website).
- Second-player checks (`/tbdev nettest`, dev addon; second account on another PC): same faction, whispers and
  the channel work both ways. Sender names arrive as "Name Surname" (space) and whispering that string works.
  Horde and Alliance can't hear each other: the channel is split by faction, whispers fail.
- Blackwater deposit (Booty Bay): 65/260/780 copper for 20 Linen Cloth, 5× the faction houses' 13/52/156.
  **Phase 1 done.**
- The dev addon only collects passed-along reports on an account where it already had saved data
  (`/tbdev collector on|off`), so a test account doesn't take the main account's reports.

## 2026-12-07
- Step 0 review done; answers to 7 design questions recorded in PLAN.md section 2.
- PLAN.md approved. Release decision: no betas, one v2.0.0 when everything is tested.
- Phase 1 started: checkpoint A (Blizzard API client "Tradebook Forever") **passed**: token 200,
  rulesets 1/2/3/15, 15 houses, 304 works, static namespace works. Details: docs/research/blizzard_api.md.
- Found: the API doesn't say which ruleset a house belongs to (5 sets of A/H/B, one set empty).
  The map must be confirmed from in-game listings.
- Character professions endpoint returns `known_recipes` (verified).
- Built the in-game AH probe (`/tbdev ah`, dev addon only: dev/TradebookDev/AhProbe.lua) and
  tools/probe-api/match-house.mjs (tested on samples taken from two API houses: 60/60, right house).
  **Waiting for the in-game run** at a Horde, an Alliance and a Blackwater auction house (Normal).
- First in-game run (2026-12-07, Thunder Bluff, auctioneer NPC 8674, Horde, Normal): **ReplicateItems works**;
  data after 32 s (one REPLICATE_ITEM_LIST_UPDATE), **344,349 rows**, no secret values, ~40% of rows not
  fully loaded (item info not cached; itemID/count/buyout still there). The read stopped at row 43,998:
  a joke listing of 11,999,999,999,880 copper overflowed string.format %d (fixed: %.0f). Lesson for the
  real scanner: prices can pass 2^31, so never format them with %d.
- ReplicateItems cooldown: >13.75 min, shared by the account's characters (length unknown). Auctionator's
  Full Scan is a browse scan (no long cooldown), now the planned main scan. Details: docs/research/ah_ingame.md.
- Browse scan: ~45 s for the whole AH, complete prices, no cooldown. ReplicateItems: cooldown <= ~20 min and
  rows mostly empty until items load: optional extra only.
- **House map: Normal = Alliance 111, Horde 114, Blackwater 117** (all confirmed in game). Other rulesets unknown.

## Verified
- Forever UI source (Gethe/wow-ui-source, branch `forever`) documents `C_AuctionHouse.ReplicateItems`,
  `GetReplicateItemInfo` and `REPLICATE_ITEM_LIST_UPDATE` (documentation only; not tried in game).

## Not verified yet
- House -> ruleset map (5 house sets for 4 rulesets).
- AH scan behaviour, auctioneer ids, Everlook, waypoint and menu APIs in the Forever client.
- Whispers to "Name-Surname"; faction-split custom channels.

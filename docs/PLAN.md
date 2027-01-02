# Tradebook 2.0 plan: auction prices, price server and tradebook.cc

Status: **approved 2026-12-07**; Phase 1 (checkpoint A) started.
Source brief: `TRADEBOOK_PRICES_AND_SITE_PROMPT.md` (local, not committed). Progress: `docs/STATUS.md`.

## 1. Where we start (review, 2026-12-07, at v1.18.0)

| Brief section | Already there | Plan |
|---|---|---|
| Static game data (items, recipes, professions) | Yes. `scripts/update_game_data.py` builds it from Forever's own DB2 tables (wago.tools), checked against 2,494 recipes read in game. Weekly "Game data check" workflow opens a PR. | Keep it as the main source (decided). Add the Blizzard static API as a second source for icons and item class, and as a cross-check in the weekly PR. |
| Baked addon data (2a) | Mostly. `Data/RecipeItems.lua`, `ItemPrices.lua`, `SellPrices.lua`, `SkillLevels.lua`, `SourceData.lua`, etc. | Add only the missing pieces: a "used in" index and item class/subclass, if the UI needs them. Report the size added. |
| Crowd sharing | Yes. `Core/Net.lua`: 5 lanes at 0.75/s each, tested clean in game. Priority lanes, login catch-up with one responder, per-sender cap, collector relay. Wire format TBV1/TBR1 plus CTL messages. | Prices become a new low-priority message type on the same lanes, so NPC/profession messages always go first. Protocol version is bumped and old copies ignore the new type. |
| NPC collection, 2+ player rule, `/tbdev` | Yes. Vendors and trainers (with factions) are recorded, shared and imported ("import npc data"); `dev/TradebookDev` has alerts, the thanks tally and the rate test. | Add auctioneers (role "A", Blackwater flag). Add `/tbdev ah` probes for the checks in section 4. |
| Auction prices | Auctionator only (`Core/Prices.lua`, public API, pcall). | Becomes fallback no. 1 behind Tradebook's own scans. Auctioneer is added as fallback no. 2. |
| AH scanner | No. The Forever UI source documents the modern `C_AuctionHouse` (including `ReplicateItems`, `GetReplicateItemInfo` and `REPLICATE_ITEM_LIST_UPDATE`); `Core/Mail.lua` already uses `C_AuctionHouse` in game. | New `Core/Auction.lua`, after the live check. |
| tradebook.cc | Live. `scripts/build_site.py` (Python static generator) and `site.yml` (deploys on every `v*` tag). Has item/recipe/vendor/trainer pages, search, disenchanting, gaps, growth chart, faction filter, Open Graph, sitemap and a privacy word check. | Extend it (decided). No rebuild. |
| Website links in the addon | Yes. `Core/Web.lua`: URLs, copy box, right-click "web" entries, `/tb web`. | Add `/i/<id>?h=<house>`, the footer line, Alt+right-click and `/tb link`. |
| Settings, SavedVariables migrations | Yes. `UI/Settings.lua`; `Core/DB.lua` with numbered migrations. | Add a Prices section and a migration for the new price tables. |
| Price server, D1 submissions, character lookup, map | No. | New. |

## 2. Decisions (maintainer answers, 2026-12-07)

1. **Layout:** the addon stays in `Tradebook/` (packaging unchanged). New top-level folders sit next to it (section 3).
2. **Website:** keep and extend `build_site.py`. Interactive parts (price box, uPlot chart, Leaflet map) are small TypeScript modules built with esbuild into `site/static/`. Pages Functions live in `site/functions/`.
3. **Game data:** wago.tools DB2 stays the main source. The Blizzard static API adds icons and item class, and cross-checks names, reagents and counts (a second source, per the 2+ source rule).
4. **Order:** Blizzard API check (checkpoint A) and the in-game AH probe come first, then the addon scanner and price sharing, then the price server, then the website.
5. **Icons:** keep hotlinking Blizzard's icon server, served through Cloudflare's cache. No copies are stored. `SHOW_ICONS` still turns them off.
6. **NPC data:** `docs/research/community_*.json` and the import pipeline stay the source of truth. A new step writes `data/npcs.json` plus per-zone chunks `site/dist/data/npcs/<uiMapId>.json` from them.
7. **Map geometry:** from Forever's `UiMap` / `UiMapAssignment` tables (wago.tools), already used for `Data/Zones.lua`. It is written to `data/maps.json`. `/tbdev` only spot-checks a few zones in game.

Settled by the brief (not re-opened): no companion app; WoW: Forever only, US first, EU by config; three houses per ruleset (Alliance, Horde, Blackwater 15%/25%); TrueNAS holds AH data only; the D1 paste form; extracted map art with a one-switch takedown.

**Release (maintainer, 2026-12-07): no betas. Everything (addon, server, website) is built and tested first, then released together as one v2.0.0.** Until then, v1.x data-only releases can continue as before.

Previous decisions this brief replaces (from `docs/SITE_PLAN.md`, 2026-11-30): "no server or database", "no uploads through the website" and "no Blizzard map art". SITE_PLAN.md is updated to point here when Phase 4 starts.

## 3. Repo layout

```
Tradebook/                 addon (unchanged path; .pkgmeta unchanged except new Data files)
dev/TradebookDev/          maintainer collector (never packaged)
data/                      NEW generated JSON for the site and addon: npcs.json, maps.json,
                           items-api.json (Blizzard API extras), used-in.json
server/                    NEW price server (TypeScript, Node 22, npm workspaces)
  packages/shared/         types, market-price math, house config
  fetcher/  api/           one Dockerfile each (multi-stage, non-root, healthcheck)
  db/init/                 roles + schema SQL
  docker-compose.dev.yml   local stack (Docker Desktop); .env.example (secrets never committed)
  DEPLOY.md
tools/                     NEW Node/TS: probe-api (checkpoint A), fetch-static (Blizzard API extras)
scripts/                   existing Python/Lua build and import scripts (stay)
site/                      existing generator templates/static; NEW site/src (TS), site/functions
.github/workflows/         + images.yml (GHCR); game-data.yml extended
```

`.pkgmeta` ignores `server`, `tools` and `data` (the addon gets data through generated `Tradebook/Data/*.lua` files only).
Suggestion: add `TRADEBOOK_PRICES_AND_SITE_PROMPT.md` to `.gitignore` (it has local paths, like the build prompt).

## 4. Phase 1: live checks (before any design is fixed)

**Checkpoint A: Blizzard API client** (guided, one step at a time; secrets go in `server/.env` only).
Then `tools/probe-api` reports (status codes and counts only, never secrets) into `docs/research/blizzard_api.md`:
- token; `/data/wow/ruleset/index` (`dynamic-forever-us`): rulesets, house list per ruleset, whether every ruleset lists the same houses;
- one house dump and its commodities: size, row shape, `Last-Modified`, a 304 with `If-Modified-Since`;
- whether plain `static-forever-us` answers or only the versioned namespace does;
- `/profile/wow/character/{name}-{surname}/professions` for a public test character: does it have `known_recipes`?
- the house → (ruleset, faction) map, recorded in `server/packages/shared/houses.ts`.

**In-game probe (`/tbdev ah`, dev addon only)**, run once at an Alliance, a Horde and a Blackwater auctioneer:
- `ReplicateItems`: does it work, how long it takes, row count, the cooldown (and what happens if Auctionator used it first);
- auctioneer NPC ids, uiMapIds and coordinates (Gadgetzan, Booty Bay, Everlook; is Everlook in Forever?);
- `C_Map.GetWorldPosFromMapPos`, `C_SuperTrack` / user waypoint support, and the `Menu`/`MenuUtil` vs `UIDropDownMenu` menu API.

**Sharing checks** (needs a second player):
- do whispers reach "Name-Surname" (bare names failed in 2026-11)?
- are custom channels split by faction (affects Blackwater sharing)?

**Results (2026-12-08):** API check passed; `known_recipes` present; the AH API exists. `ReplicateItems` works but
has a cooldown (~14–20 min, shared by the account) and rows are mostly empty until items load. A **browse scan**
(empty search, page by page, waiting for the throttle) reads the whole AH in ~45 s with no cooldown: it becomes the
main scan. Normal ruleset = houses 111/114/117 (Alliance/Horde/Blackwater), confirmed in game; other rulesets
unknown. Blackwater deposit is 5× the faction houses' (65/260/780 vs 13/52/156 copper for 20 Linen Cloth).
Details: `docs/research/ah_ingame.md`. **Phase 1 is done.**

**Sharing checks (2026-12-08, `/tbdev nettest`, two accounts on two PCs):** same faction, addon whispers and the
channel work both ways. The game writes the sender as **"Name Surname" (a space, no dash)**, and whispering to
exactly that string works; that is why bare names failed in 2026-11. **Across factions nothing gets through:** the
channel is split by faction (each side got only its own echo) and whispers fail. So prices (Blackwater included)
are shared within one faction only; each faction's players fill in their own Blackwater prices.

**If a check fails, stop and decide together.** Examples: if there's no AH API, the server phase changes; if `ReplicateItems` fails, the scanner uses targeted searches only; if whispers fail, catch-up goes over the channel at a lower rate.

## 5. Phase 2: addon, Tradebook v2.0.0

Each item is confirmed with the maintainer before it starts. No beta tags: the work stays on `main` unreleased (or behind a setting that is off) until the whole of 2.0 is tested.

1. **House detection** (`Core/Auction.lua`): house = (ruleset, side), side = the player's faction or Blackwater
   (auctioneer NPC id from the probe, zone as backup). A small table maps it to the API house id where confirmed
   (Normal: 111/114/117); unknown rulesets still work locally and are keyed by (ruleset, side) until confirmed.
2. **Scanner: browse scan.** A "Scan" button on the AH frame (and `/tb scan`): empty browse search, then the next
   page each time the throttle says ready, results read in batches across frames, ~45 s for the whole AH; progress
   shown, stops cleanly if the AH closes. No cooldown, so no auto-scan fight with other addons. Optional extras:
   reading the results of another addon's browse or `ReplicateItems` scan passively (no extra queries), and an
   opt-in `ReplicateItems` scan that only runs off cooldown. Setting: scanner off.
3. **Price store** (`TradebookDB.prices[house]`): per item the latest lowest unit buyout, total quantity, time and
   source, plus 7 daily points (daily low). In game "price" means **lowest buyout**: the browse scan gives the
   lowest price and total quantity per item, not every listing, so the cheapest-15% average is computed only on the
   server from full API dumps and labelled differently on the site. Pruned on login. Migration vN keeps all
   existing data. The SavedVariables size is reported after a week of use.
4. **Price source order** in `Core/Prices.lua`: own scan → shared scan → Auctionator → Auctioneer → "No price yet". Source and age are always labelled. Fallback prices are display only.
   Built: own scan → Auctionator (Auctioneer left out: not known for Forever's AH). Profit and disenchant
   value use the cut of the house you'd sell at (Prices.Cut: 15% at an open Blackwater AH, else 5%).
5. **Tooltips:** Tradebook's own lines only (every house's lowest price, age, trend vs earlier days; Shift over a stack = stack totals; no "net" line), plus the "History: tradebook.cc/i/<id>" hint. Each line has a setting.
6. **Price sharing** (decided 2026-12-08): share **every item**, profession items (materials, crafted items, recipe
   scrolls, Trade Goods/Recipe classes) **first**. Each player keeps only the latest shared price per item for the
   houses they play (local SavedVariables). Catch-up: the asker says how new its data is per house; players with
   newer data claim **parts (item ID mod 8)**, freshest scan first, one part each, whispering them at once; parts
   unclaimed after ~10 s go to the first claimer; one player alone sends all.
   **Whisper rate (2026-12-08, `/tbdev nettest rate`, two accounts, 255-character whispers):** every one arrived,
   660 of 660, none refused: 1 prefix at 1/s and 2/s, 4 prefixes at 1/s each, 8 at 1/s each (8/s), 8 at 0.75/s
   for a minute. Unlike the channel (about 1/s per prefix, a burst of 10), whispers showed no limit up to 8/s.
   So one player can whisper a full house (~330 messages) in about 40 s at 8/s; split in parts, a few seconds.
   **Built:** step 1 (channel sharing after a scan; tested, 7149 of 7149 kept) and step 2 (catch-up: asks 40 s
   after joining, once a session, for houses with nothing newer than 30 min; answerers whisper 4/s over 4 prefixes;
   whispered prices only taken in within 10 min of asking; `/tb prices catchup`). Both tested in game with two accounts (2026-12-09: 11545 of 11545 kept).
   Own scans keep 7 daily lows for every item (about 9 MB worst case for 12 houses; trim later if needed).
   Original notes:
6. **Price sharing** (`Net.lua`, new message type, low priority):
   - after a completed scan only, claim first (5–30 s; the newest scan wins), then changed items only, base-36 packed (~20 per message);
   - login catch-up: request, then exactly one responder (≤3 at once), whispered if the check passes;
   - checks: future or >7-day times rejected; >10× or <0.1× off your own recent scan is ignored unless several senders agree; your own scan always wins; per-sender caps; houses you don't use are dropped before decoding; decoding is batched and paused in combat;
   - separate send/receive settings; a debug mode that simulates many senders.
7. **Website links:** "Price history" button and copy box, right-click menu in the Tradebook window, Alt+right-click (configurable) on bags/bank/chat links without overriding the plain right-click, footer line, `/tb link`, and URLs with `?h=<house>`. **Built and tested 2026-12-09** (no footer line; `/i/<id>` on the site forwards until the price pages exist).
8. **Blackwater directions:** baked auctioneer spots (probe data), nearest by world position, a boat/zeppelin hint across continents, "Show me" → native waypoint (if supported) plus TomTom. **Built and tested 2026-12-09:** Booty Bay only until Gadgetzan/Everlook are seen; `/tb blackwater` and a "Materials X cheaper at Blackwater" line in recipe cost.
9. **Auctioneers** join vendor/trainer recording and sharing (role A). Same 2+ player rule.
10. **Protocol version** in every message, with a gentle "newer Tradebook seen" note.
11. Settings section "Prices", CHANGELOG "What's new in 2.0", `.pkgmeta` check (checkpoint J before release).

## 6. Phase 3: price server (TrueNAS)

As the brief describes, with these refinements:
- `server/` npm workspaces; `stream-json` parsing; Fastify API; `pg` with the two roles (`tb_writer`, `tb_reader` SELECT only); no host ports for the database.
- `price_hourly` is partitioned by day (`pg_partman` isn't in `postgres:17`, so the fetcher creates tomorrow's partition and drops old ones itself: 30 days since 2027-01-02, server/DEPLOY.md section 12). One index: `(house_id, item_id, ts)`.
- The market-price math lives in `packages/shared` with test vectors that the addon's Lua tests also use, so both compute the same number.
- Images go to GHCR via `images.yml` (amd64; `latest` + SHA).
- Checkpoints B–H, guided, recorded in `server/DEPLOY.md`.
- Reports after 1 h locally and 24 h on TrueNAS (houses, map, rows per update, CPU/memory per dump, projected 90-day size).
- Blizzard API terms: serve only what the site shows (current price, history, per item). No bulk export endpoint. Credit/trademark line on the site.

## 7. Phase 4: website

- Price box per item (my house, "All houses" table, "Blackwater is X% cheaper" using the seller-fee logic), uPlot history (24h/7d/30d/90d/All, volume bars, min line, compare houses), craft cost calculator on recipe pages. All have a 3 s timeout and show "Live prices are offline right now" on failure.
- House selector (localStorage, `?h=` preselects), `/i/<id>` redirect (a `_redirects` rule), Blackwater page, privacy page, Cloudflare Web Analytics (cookieless).
- Pages Functions: character lookup (Blizzard credentials as Pages secrets, 1 h Cache API) and "Contribute NPC data" (Turnstile, rate limit, size limit, D1 pending table). `/tb export` in the addon (versioned and checksummed; NPC records only).
- Map: Leaflet `CRS.Simple`, zone and continent views, role pins (own SVG), filters, cards with a "Copy /way" button, deep links, search, mobile bottom sheet. Map art comes from a guided extraction checkpoint, stored apart (`site/maps/` or R2) behind one `MAP_ART` switch with a placeholder grid fallback.
- Checkpoint I: the Pages project already exists and deploys by direct upload from Actions. Only Functions, D1 bindings and secrets are new.

## 8. Phase 5: patch sync and release

- `game-data.yml` also refreshes `data/maps.json` and the site's game data, with an added/changed/removed summary in the PR. It never releases.
- Dropped (2026-12-10, maintainer): `data/items-api.json` (tools/fetch-static), `data/used-in.json` and `data/npcs.json`. The site and addon already get names, icons, recipes, "used in" and NPCs from wago.tools, warcraftdb and the community NPC files.
- Release v2.0.0 once everything is tested: CHANGELOG, CurseForge description, AI-use disclosure for r/wowforever.

## 9. Concerns and suggestions

- **Size of the job:** this is several months of evenings, released as one v2.0.0 (decided). While it's in progress, data-only v1.x releases need care: unreleased 2.0 code on `main` must stay switched off, or those releases are made from a branch at the last v1 tag.
- **Faction-split channels:** if they are split, Blackwater prices are shared within each faction only. That's acceptable; the server covers it.
- **Whisper catch-up** depends on the live check.
- **`/tb export` + D1:** a new single-player path. It still needs a second source before data ships (the 2+ rule applies to submissions too). Submissions hold no names; the stored IP hash is used only for rate limiting and expires.
- **Map art:** gray area, accepted in the brief. Keep the site free, non-commercial and with the notice, plus the takedown switch.
- **Character lookup:** shows only public Blizzard profile data. The privacy page says so; nothing is stored.

## 10. Later ideas (not built; rough effort)

Check first: wowfah, Umbral Market, Forever AH, ForeverDB and CurseForge addons, to see what they already do well (not done yet; done before these are planned).

| Idea | Effort |
|---|---|
| Cheapest profession leveling path with live prices (the existing leveling planner + price source) | 1–2 weekends |
| Shopping list minus alts' stock, priced | 1 weekend (Shopping.lua exists) |
| "What should I craft?" profit ranking | 1 weekend |
| Opt-in crafter directory per ruleset | 2 weekends + privacy design |
| Guild pages | 2 weekends (needs the profile API) |
| Hardcore ruleset | small, if houses come from config |
| EU region | done 2027-01 with KR and TW (docs/REDESIGN_PROGRESS.md) |

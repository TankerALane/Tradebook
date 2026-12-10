# tradebook.cc: deploying the website

The site is static pages (`scripts/build_site.py` → `site/dist`) plus a few Cloudflare Pages
Functions (`site/functions`). `.github/workflows/site.yml` builds it and uploads both to the Pages
project **tradebook** (custom domain tradebook.cc):

- a pushed version tag (`v*`) publishes the live site;
- running the workflow by hand publishes a preview, or the live site when "Publish live" is ticked.

## Secrets

| Where | Name | What for |
|---|---|---|
| GitHub repo secrets | `CLOUDFLARE_API_TOKEN` (Pages edit only), `CLOUDFLARE_ACCOUNT_ID` | Uploading to Pages |
| GitHub repo secrets | `TB_PRIVATE_WORDS` | Words that must never appear on the site (the build fails if one does) |
| Pages project → Settings → Variables and Secrets | `BLIZZARD_CLIENT_ID`, `BLIZZARD_CLIENT_SECRET` (type **Secret**, Production and Preview) | The character lookup (`functions/api/character.ts`) |
| Pages project → Settings → Variables and Secrets | `TURNSTILE_SECRET` (type **Secret**, Production and Preview) | Checking the Turnstile answer on `/contribute/` |
| Pages project → Settings → Bindings | D1 database `tradebook-contrib`, variable name `DB` (Production and Preview) | Storing contribute submissions |
| Repo `.env` (git-ignored, the maintainer's PC) | `TB_D1_ACCOUNT_ID`, `TB_D1_DATABASE_ID`, `TB_D1_TOKEN` (an API token with **D1 Edit** only) | `scripts/merge_vendor_shares.py --d1` reading and marking submissions |

Never put a secret value in the repo, a workflow file or a chat. For local testing, copy the two
Blizzard lines from `server/.env` into `site/.dev.vars` (git-ignored).

The Turnstile **site key** is public (it's in the page): `TURNSTILE_SITEKEY` in
`scripts/build_site.py` (widget "Tradebook contribute"; `TB_TURNSTILE_SITEKEY` overrides it). For local
testing, build with `TB_TURNSTILE_SITEKEY=1x00000000000000000000AA` (Cloudflare's always-pass test key).

## Functions

| Address | File | What it does |
|---|---|---|
| `/api/character?n=name-surname` | `functions/api/character.ts` | A character's public profile and professions from Blizzard's profile API (`profile-forever-us`), cached 1 hour, nothing stored |
| `/item/*` | `functions/item/_middleware.ts` | For link-preview bots only: adds the current auction prices to the description tags |
| `/i/<id>` | `functions/i/[id].ts` | Forwards in-game short links to the item page, keeping `?h=` (`_redirects` is the fallback) |
| `POST /api/contribute` | `functions/api/contribute.ts` | An `/tb export` string from `/contribute/`: size limit (256 KB), Turnstile, 5 per hour per connection, checksum and contents checked, stored as a pending submission in D1 |

## Contribute NPC data (D1)

- Schema: `site/d1/schema.sql`. Create the tables once (safe to run again):
  `npx wrangler@4 d1 execute tradebook-contrib --remote --file d1/schema.sql` (from `site/`).
- Stored per submission: the share text (NPC data only), its counts, the addon version and the
  time. The rate limit keeps a daily-changing keyed hash of the address, deleted after 24 hours.
- Merging: `python -I scripts/merge_vendor_shares.py --d1` (with `--file` from "import npc data" in
  the same run, so in-game reports count as the second source). An NPC from website submissions is
  merged only once two sources report it; what it merged is recorded per submission, and a
  submission becomes `merged` when nothing in it waits. Reject spam by hand:
  `npx wrangler@4 d1 execute tradebook-contrib --remote --command "UPDATE submissions SET status = 'rejected' WHERE id = N"`.
- Free D1 limits (5 GB, 100,000 writes a day) are far above what this needs.

Cloudflare's free plan allows 100,000 Function runs a day; every `/item/` page view counts (people
are passed straight through).

## Map art

`/map/` shows Blizzard's zone and continent maps behind the pins. The art comes from the game client
and is **not in git**: it's served from its own Pages project, `tradebook-maps`, at `maps.tradebook.cc`
(one `<uiMapID>.webp` per map, revealed, 1002×668). The site stays free and non-commercial.

Making it (after a game patch that changes the maps):

1. `python scripts/update_game_data.py` writes `data/maps.json` (each zone's place on its continent).
2. `python scripts/map_art.py list` writes `tiles.txt` in `D:/Claude Code/tradebook-map-art`
   (the tables come from wago.tools).
3. Extract them from the installed client with TACTTool:
   `TACTTool.exe -p wowf -d "<WoW folder>" -m list -i tiles.txt -o raw` (in that folder).
4. `python scripts/map_art.py build` stitches the tiles, lays the explored-area overlays on top and
   writes `web/`. Run with plain `python` (Pillow is in the user site).
5. Upload: `npx wrangler@4 pages deploy "D:/Claude Code/tradebook-map-art/web" --project-name tradebook-maps --branch main`.

The site reads the art from `TB_MAP_ART_URL` (default `https://maps.tradebook.cc/`).

**Takedown (one switch):** set the repository variable `MAP_ART` to `off` (Settings → Secrets and
variables → Actions → Variables) and run the Website workflow live. The map then shows a plain grid
with the same pins. To remove the files too, delete the `tradebook-maps` project's deployments in the
Cloudflare dashboard (or the whole project).

## Auction house items

Besides profession items, every item listed at an auction house in the last 30 days gets a page and a
search entry. The build reads the list from the price server's `GET /v1/items` (item IDs only, cached
an hour). `TB_API_URL` changes the server (default `https://api.tradebook.cc`); `TB_AH_ITEMS=required`
(the Website workflow) fails the build when the list can't be read, `off` skips it, and unset builds
without those pages after a warning. The build also fails past 120 MB or 19,000 files (Cloudflare
Pages allows 20,000 files per deployment).

## Checkpoint I (2026-12-10)

The Pages project `tradebook` already existed and deploys by direct upload from the Website workflow
(no Git connection). New for 2.0: the Functions, the D1 binding `DB`, and the secrets above, set for
Production and Preview. Verified on the preview (`preview.tradebook-4wn.pages.dev`):

- Item pages load live prices and history; `/i/<id>` forwards; link previews show prices.
- Character lookup, contribute and map pages load; the map art comes from maps.tradebook.cc.
- Offline test: with the TrueNAS app stopped (`/v1/health` 502), an item page says "Live prices are
  offline right now" and the rest of the page works. Prices Cloudflare had already cached keep being
  served (stale) until the server is back. After restarting the app, prices returned.

## Web Analytics

Turned on in the Pages project (Metrics → Web Analytics): Cloudflare adds its cookieless script to
every page. Nothing in the repo.

## Local test

```sh
cd site
npm ci && npm run check && npm test && npm run build
cd .. && python -I scripts/build_site.py
cd site && npx wrangler@4 pages dev dist --port 8788
```

For `/contribute/`, add a local D1 and Cloudflare's always-pass test secret:
`--d1 DB=<any id> --persist-to .wrangler/state --binding TURNSTILE_SECRET=1x0000000000000000000000000000000AA`,
and create the tables in that local database with `wrangler d1 execute ... --local --persist-to .wrangler/state`.

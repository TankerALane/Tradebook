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

Never put a secret value in the repo, a workflow file or a chat. For local testing, copy the two
Blizzard lines from `server/.env` into `site/.dev.vars` (git-ignored).

## Functions

| Address | File | What it does |
|---|---|---|
| `/api/character?n=name-surname` | `functions/api/character.ts` | A character's public profile and professions from Blizzard's profile API (`profile-forever-us`), cached 1 hour, nothing stored |
| `/item/*` | `functions/item/_middleware.ts` | For link-preview bots only: adds the current auction prices to the description tags |
| `/i/<id>` | `functions/i/[id].ts` | Forwards in-game short links to the item page, keeping `?h=` (`_redirects` is the fallback) |

Cloudflare's free plan allows 100,000 Function runs a day; every `/item/` page view counts (people
are passed straight through).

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

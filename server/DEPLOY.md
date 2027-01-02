# Tradebook price server: setup record

A step-by-step record of how the server was set up, written as each step was done. Secrets
never appear here: only where they are kept.

## 1. Blizzard API client (checkpoint A, started 2026-12-07)

1. Open https://develop.battle.net and sign in with Battle.net.
2. Click **API Access** (top menu), then **Create Client**.
3. Fill in the form:
   - Client Name: `Tradebook`
   - Redirect URLs: empty (only app tokens, client-credentials flow)
   - Service URL: `https://tradebook.cc`
   - Intended Use: free, non-commercial auction price history and profession data for WoW: Forever
     players (Tradebook addon and tradebook.cc); public data only, no logins or player data stored.
   - Accept the API terms, then **Save**.
   - If Save gives "500 INTERNAL_SERVER_ERROR": check API Access for the client first (it may
     have been created anyway); otherwise the name is probably taken. Use another name, e.g.
     `Tradebook Forever`. The name is only shown on Blizzard's side.
4. Put the credentials in `server/.env` (git-ignored; made from `server/.env.example`):
   `BLIZZARD_CLIENT_ID=` and `BLIZZARD_CLIENT_SECRET=`. Never paste them into chat, a commit or a doc.
5. Test: `node tools/probe-api/probe.mjs` (in Git Bash, `MSYS_NO_PATHCONV=1` first). It prints only
   the token status and the ruleset index. 2026-12-07: token 200, 4 rulesets, 15 houses
   (findings: `docs/research/blizzard_api.md`). Client name: **Tradebook Forever**.

### If the secret leaks (rotate it)
1. develop.battle.net → API Access → Tradebook Forever → **Generate new secret** (the old one stops working).
2. Put the new secret in every place that holds it: `server/.env` on the PC, the TrueNAS app's
   environment, the GitHub repo secret and the Cloudflare Pages secret (once they exist).
3. Re-run the test above, restart the fetcher, and check `/v1/health`.
If someone copied the client ID only, nothing needs doing: the ID alone can't get a token.

## 2. Local test on the PC (Docker Desktop, 2026-12-09)

1. Docker Desktop from https://www.docker.com/products/docker-desktop/ ("Download for Windows – AMD64"),
   **All-users installation**, "Use WSL 2 instead of Hyper-V" ticked. Signing in to Docker is optional (not needed).
2. If Docker says WSL isn't installed and `wsl --install` (or `wsl --install --web-download --no-distribution`, in an
   admin terminal) answers **Forbidden (403)**: download `wsl.<version>.x64.msi` from
   https://github.com/microsoft/WSL/releases, check it's signed by Microsoft (file Properties → Digital Signatures),
   run it, restart. Docker Desktop then shows **Engine running**.
3. `server/.env` holds the Blizzard credentials and three local database passwords (`POSTGRES_PASSWORD`,
   `TB_WRITER_PASSWORD`, `TB_READER_PASSWORD`; letters and digits, made up, never leave the PC).
4. Start: `cd server`, `docker compose -f docker-compose.dev.yml up --build -d`. Check:
   `docker compose -f docker-compose.dev.yml ps` (all healthy), `... logs -f fetcher` (one `house_updated` line per
   house per Blizzard update), `curl http://localhost:8080/v1/health` (`"stale":false`).
   Made-up prices for website work without real data: `... run --rm fetcher node fetcher/dist/seed.js`.
5. First run: all 15 houses in about 30 s, about 180 MB memory while working. One-hour report (2 Blizzard updates,
   90 min apart): about 44,000 history rows per update across all houses; projected database about 9–12 GB in
   year one. Backups: 7 kept (`BACKUP_KEEP`).

## 3. GitHub images (checkpoint B, 2026-12-09)

Pushing `server/` to main runs `.github/workflows/images.yml`: tests, then `ghcr.io/tankeralane/tradebook-fetcher`
and `ghcr.io/tankeralane/tradebook-api` (tags `latest` and the commit SHA). The repo is public, so the packages are
public too: TrueNAS pulls them with no login or token (checked with `docker logout ghcr.io` then `docker pull`).
If they ever turn private: github.com → your profile → Packages → the package → Package settings → Change
visibility → Public (preferred), or a read-only PAT (`read:packages`) as a TrueNAS registry credential.

## 4. TrueNAS folders (checkpoint C, 2026-12-09)

Datasets → `smbshare` → Add Dataset `tradebook` (preset Generic), then inside it `db`, `raw`, `backups` (Generic).
**`/mnt/smbshare/tradebook`, not under misc_apps**: misc_apps goes to Backblaze and this shouldn't (the database
backups stay on the TrueNAS only; losing them loses history, nothing else). Owners (System → Shell):

    sudo chown 999:999 /mnt/smbshare/tradebook/db && sudo chmod 700 /mnt/smbshare/tradebook/db
    sudo chown 1000:1000 /mnt/smbshare/tradebook/raw /mnt/smbshare/tradebook/backups
    sudo chmod 750 /mnt/smbshare/tradebook/raw /mnt/smbshare/tradebook/backups
    ls -ln /mnt/smbshare/tradebook   # db 999 999 drwx------, raw and backups 1000 1000 drwxr-x---

999 = the postgres image's user, 1000 = the fetcher's (node). The `+` after the modes is TrueNAS's ACL; fine.

## 5. TrueNAS app (checkpoint D, 2026-12-09)

1. Passwords: System → Shell, `openssl rand -hex 24` three times (database admin, writer, reader). Kept only in
   the app's YAML on the TrueNAS (and the user's private notes), never in git or chat. `server/.env` has different,
   local-only passwords.
2. Apps → Discover → Custom App (install via YAML), name **`tradebook`**, paste `server/docker-compose.truenas.yml`,
   replace the 7 `CHANGE_ME` values: lines 19–21 (the three passwords), 44 (writer password inside the fetcher's
   DATABASE_URL), 45–46 (Blizzard client id and secret, from `server/.env`), 64 (reader password inside the API's
   DATABASE_URL). Save.
3. Apps → Installed → tradebook: **Running**. The database roles are made on the first start only (empty `db`
   folder); changing a password later means changing it in the database too (ask before doing that).
4. Check from the PC: `curl http://192.168.1.252:8780/v1/health` → `"ok":true`, `"stale":false`. First round
   2026-12-09 23:22 UTC: 15 houses in about 70 s; Linen Cloth at Normal Horde 20c (18,479 listed).
5. Logs: Apps → Installed → tradebook → the fetcher container → Logs: one `house_updated` line per house per
   Blizzard update; `fetch_error` / `house_error` lines say what went wrong.
6. Limits (2026-12-09, in the YAML under each service's `deploy: resources: limits`): db 2 GB / 2 cores, fetcher
   1 GB / 1 core, api 256 MB / 0.5 core. To change them on a running app: Apps → Installed → tradebook → Edit,
   change only those lines (don't paste the whole file again: the secrets would be lost), Save.

## 6. Cloudflare Tunnel (checkpoint E, 2026-12-09)

cloudflared runs as a TrueNAS app on the same box. Zero Trust (one.dash.cloudflare.com) → Networks → Tunnels →
the TrueNAS tunnel → Edit → Public Hostname → Add: subdomain `api`, domain `tradebook.cc`, path empty, type HTTP,
URL `192.168.1.252:8780` (the TrueNAS's address and the API's port). No Cloudflare Access on this hostname (public).
Check: `curl https://api.tradebook.cc/v1/health` → `"ok":true`.

## 7. Cloudflare caching, rate limit, SSL (checkpoint F, 2026-12-09)

1. Cache rule: tradebook.cc → Caching → Cache Rules → Create: name `api cache`, Hostname equals `api.tradebook.cc`,
   Eligible for cache, Edge TTL "Use cache-control header if present, bypass cache if not", Browser TTL "Respect origin TTL" (since
   2027-01-02; the default made browsers keep prices for 4 hours), rest default. The API
   says 5 min for prices, 15 for history, no-store for health and errors. Check: the same price URL twice →
   `cf-cache-status: MISS` then `HIT`; `/v1/health` → `BYPASS`.
2. Rate limit: Security → (Security rules) → Rate limiting rules → Create rule: name `api rate limit`,
   **URI Path starts with `/v1/`** (the free plan can't match the hostname; the website has no `/v1/` pages),
   IP, 100 requests per 10 seconds (10 until 2027-01-02: one recipe page makes 13, so visitors were blocked and saw
   "Live prices are offline"), Block for 10 seconds, Active. Uses the free plan's one rate-limiting rule.
   Check: 250 quick requests → some `429`, back to `200` seconds later (Cloudflare counts approximately).
3. SSL/TLS → Overview: **Full (strict)**. Edge Certificates: **Always Use HTTPS** on (`http://` → 301). HSTS left off.

## 8. Uptime Kuma (checkpoint G, 2026-12-09)

1. HTTP(s) monitor `Tradebook API`: `https://api.tradebook.cc/v1/health`, every 60 s, 2 retries, the usual
   notification. Red = the API (or the tunnel, or the TrueNAS) is down.
2. HTTP(s) - Keyword monitor `Tradebook prices fresh`: same URL, keyword `"stale":false` (not inverted), every
   300 s, 1 retry. Red = up, but a house with listings hasn't had a Blizzard update for 2 hours (or no answer).
3. Tested: Apps → tradebook → Stop → both went red and alerted; Start → API green at once, prices fresh green at
   its next check. Prices just pause while stopped; the fetcher catches up on start.

## 9. Backups and a test restore (checkpoint H, 2026-12-09)

The fetcher writes `tradebook-YYYYMMDD.dump` (pg_dump custom format) into `/mnt/smbshare/tradebook/backups` once a
day after 09:00 UTC (and on its first start), keeping the newest 7. The folder is outside misc_apps, so it isn't in
the Backblaze backup: these copies live on the TrueNAS only (an off-site copy can be added later if wanted).

Container names on TrueNAS: `ix-tradebook-db-1`, `ix-tradebook-fetcher-1`, `ix-tradebook-api-1`
(`sudo docker ps --format '{{.Names}}' | grep -i tradebook`).

Test restore into a scratch database (doesn't touch the real one), System → Shell:

    sudo docker exec ix-tradebook-db-1 createdb -U postgres restore_test
    sudo cat /mnt/smbshare/tradebook/backups/tradebook-20261209.dump | sudo docker exec -i ix-tradebook-db-1 pg_restore -U postgres -d restore_test --no-owner
    sudo docker exec ix-tradebook-db-1 psql -U postgres -d restore_test -c "select (select count(*) from houses) houses, (select count(*) from price_current) current_prices, (select count(*) from price_hourly) history_rows"
    sudo docker exec ix-tradebook-db-1 dropdb -U postgres restore_test

2026-12-09: 15 houses, 63,709 current prices, 108,989 history rows restored, no errors.

**Real restore** (after losing the database): Apps → tradebook → Stop; move the old `db` folder's contents aside (or
make a new empty `db` dataset, owner 999:999, mode 700); Start (the roles are made again on the empty folder: same
passwords as in the YAML); then, with the fetcher stopped for a moment (`sudo docker stop ix-tradebook-fetcher-1`):

    sudo cat /mnt/smbshare/tradebook/backups/<newest>.dump | sudo docker exec -i ix-tradebook-db-1 pg_restore -U postgres -d tradebook --no-owner --role=tb_writer
    sudo docker start ix-tradebook-fetcher-1

The fetcher fills in from Blizzard's newest dumps; history between the backup and the restore is missing.

## 9b. Report after a day on TrueNAS (2026-12-10, 20 hours)

Read-only queries in the TrueNAS shell (`psql` in `ix-tradebook-db-1` on `houses`, `fetch_log`, `price_hourly`;
`docker stats`). From 2026-12-09 23:22 to 2026-12-10 19:37 UTC:

- **Houses:** 15 found, 12 with listings. Normal (confirmed in game): Alliance 111 (7,285 items listed), Horde 114
  (7,195), Blackwater 117 (4,678). set-a: 110 / 113 / 116 (7,230 / 7,126 / 3,914). set-d: 119 / 120 / 121
  (5,908 / 5,336 / 808). set-e: 123 / 124 / 125 (5,702 / 5,735 / 1,163). set-c (112, 115, 118) has no auctions.
- **Updates:** 21 per house, one Blizzard update about every 58 minutes. No errors, no failed fetches.
- **Rows per update:** about 45,300 history rows across all houses (1.13 million a day); big faction houses about
  6,200 each, Blackwater 350–2,900.
- **Time per update:** the big faction houses about 15 s each (20 s at most), the rest 0.2–3.6 s; about 77 s for
  all 15, once an hour. Between rounds: fetcher 24 MiB, API 36 MiB, database 58 MiB, CPU idle (memory while
  working was about 180 MB in the local test).
- **Database:** 130 MB for 952k history rows, 72k current and 64k daily rows (about 125 bytes per row with its index).
- **Projection:** 90 days of hourly history about 12.7 GB, daily summaries about 2.8 GB a year: about **13 GB at 90
  days, 16 GB after a year**, well under the 100 GB limit.

## 10. Updating

Pushing changes in `server/` to main builds new `latest` images (GitHub Actions, "Price server images"). To take
them: Apps → Installed → tradebook → **Restart** (`pull_policy: always` pulls the new images on start). The
database and folders stay. Check `/v1/health` afterwards.

### Switching on more regions (2027-01, one step at a time)

The new images start with whatever regions the YAML names. The old YAML says `BLIZZARD_REGION: us`, which still
works, so the update and the new regions are two separate steps.

1. Apps → Installed → tradebook → **Restart** (new images). On its first start the fetcher writes
   `backups/tradebook-<date>-before-regions.dump` and only then changes the database; that file is never pruned (delete it
   by hand within 30 days, see section 12). US prices go on as before, and the sales estimates start.
   Check: `/v1/health` says `"stale":false`; `/v1/houses` lists four regions, only `us` enabled.
2. Apps → Installed → tradebook → **Edit**: in the fetcher's `environment`, replace the line `BLIZZARD_REGION: us` with
   `REGIONS: us,eu,kr,tw`. Change nothing else (the secrets are in the same YAML). Save.
   Check after 5 minutes: `/v1/houses` shows all four enabled; `/v1/items/2589/prices?region=eu` has prices.
3. To switch a region off: take it out of `REGIONS`, Save. Its stored history stays until it ages out.

Going back: put the old images' commit tag in the YAML instead of `latest`. The old code runs on the changed database (new
columns and tables are simply not used), so nothing needs restoring.

Cloudflare needs no change: the region is part of the address, so its cache keeps regions apart.

## 12. How long data is kept

Blizzard's API terms (read 2027-01-02, "last updated October 1, 2019") say data from the API is kept "no longer than 30 days".
Decided 2027-01-02: hourly prices 30 days (`HOURLY_DAYS`), hourly sales estimates 14 (`SALES_HOURLY_DAYS`), our own daily
summaries 90 (`DAILY_DAYS`), raw dumps 7 (`RAW_DAYS`), backups 7 copies. Single listings are only in each house's
`state.bin.gz`, replaced every hour.

## 13. Troubleshooting

- `"stale":true` / Uptime Kuma "prices fresh" red: fetcher logs. `fetch_error` with HTTP 401/403 = Blizzard
  credentials (rotate: section 1) or the namespace; 429 = Blizzard throttling (backs off by itself); no lines at all =
  the fetcher container is stopped or unhealthy.
- API 503 "prices are offline": the database is down or the reader password in the YAML doesn't match.
- Disk: raw dumps about 1.6–2.4 GB (7 days), database about 13 GB at 90 days and 16 GB after a year (section 9b), backups 7 copies.
  `sudo du -sh /mnt/smbshare/tradebook/*`.
- A container "unhealthy": the fetcher's healthcheck fails when no round started in 30 minutes (stuck or crashing:
  see its logs); the API's when `/v1/health` fails (database).

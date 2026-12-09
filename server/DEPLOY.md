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

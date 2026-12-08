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

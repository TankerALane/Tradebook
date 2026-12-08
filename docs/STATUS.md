# Tradebook 2.0 status

Plan: `docs/PLAN.md`. Newest at the top.

## 2026-12-07
- Step 0 review done; answers to 7 design questions recorded in PLAN.md section 2.
- PLAN.md approved. Release decision: no betas, one v2.0.0 when everything is tested.
- Phase 1 started: checkpoint A (Blizzard API client "Tradebook Forever") **passed**: token 200,
  rulesets 1/2/3/15, 15 houses, 304 works, static namespace works. Details: docs/research/blizzard_api.md.
- Found: the API doesn't say which ruleset a house belongs to (5 sets of A/H/B, one set empty).
  The map must be confirmed from in-game listings.
- Character professions endpoint returns `known_recipes` (verified).

## Verified
- Forever UI source (Gethe/wow-ui-source, branch `forever`) documents `C_AuctionHouse.ReplicateItems`,
  `GetReplicateItemInfo` and `REPLICATE_ITEM_LIST_UPDATE` (documentation only; not tried in game).

## Not verified yet
- House -> ruleset map (5 house sets for 4 rulesets).
- AH scan behaviour, auctioneer ids, Everlook, waypoint and menu APIs in the Forever client.
- Whispers to "Name-Surname"; faction-split custom channels.

# Auction house in the Forever client: in-game findings

From the dev addon's AH probe (`/tbdev ah`, dev/TradebookDev/AhProbe.lua). Newest at the bottom.

## 2026-12-07 (Normal ruleset)

- **APIs present:** C_AuctionHouse.ReplicateItems / GetNumReplicateItems / GetReplicateItemInfo, SendBrowseQuery,
  SearchForItemKeys, SendSearchQuery, GetCommoditySearchResultInfo, IsThrottledMessageSystemReady,
  CalculateCommodityDeposit, C_Map.GetWorldPosFromMapPos / GetMapRectOnMap / SetUserWaypoint,
  C_SuperTrack.SetSuperTrackedUserWaypoint, Menu.ModifyMenu, MenuUtil.CreateContextMenu, UIDropDownMenu_Initialize,
  C_GameRules.IsGameRuleActive. None missing.
- **Full scan works** (Thunder Bluff, Horde): one REPLICATE_ITEM_LIST_UPDATE 32 s after the call; 344,349 rows;
  no secret values; ~40% of rows without full item info yet (itemID, count, buyout always there).
- **Prices can pass 2^31 copper** (a listing of 11,999,999,999,880): never format them with %d.
- **ReplicateItems cooldown:** after the one scan that got data (20:49), calls were refused (no event, no
  data) at 2, 6.5, 10 and 13.75 minutes, the last one on **another character** (Alliance) of the account. So the
  cooldown is longer than 13.75 min and not per character. Length, and whether a refused call restarts it:
  not known yet. No API tells whether it's over. A call at 21:22:44 (33.5 min after the first success,
  19.8 min after the last refused call) got data: so the cooldown is at most ~20 min.
- **ReplicateItems rows are mostly empty until the item is loaded:** the 21:22 scan had 345,905 rows but
  97% had no buyout and 98% no full info (only 3,032 items had prices). The first scan (Thunder Bluff) had
  prices for nearly all rows read. Auctionator's replicate mode loads every item
  (C_Item.RequestLoadItemDataByID) and re-reads the row. So a usable replicate scan means loading ~6k items:
  slow, and the cooldown on top. **Not the main scan.**
- **Auctionator's "Full Scan" here is a browse scan, not ReplicateItems:** its `replicate_scan` option is off
  (the default), so the button sends an empty-text `SendBrowseQuery` and pages with `RequestMoreBrowseResults`
  through the AH's throttled message system. No long cooldown (ran twice in a few minutes); about
  32,700 results, one per item key (lowest price, total quantity).
- **Browse scan measured** (Undercity, 21:20 Auctionator's and 21:21 ours): 67 pages of ~500 results,
  **~45 s for the whole AH**, one page per ~0.7 s; ours waited for AUCTION_HOUSE_THROTTLED_SYSTEM_READY before
  66 of 67 requests; 0 dropped, 0 failures; ~33,000 results = ~7,250 items (item + commodity items),
  3.75 M units. Same pace as Auctionator's.
- **Design consequence:** the browse scan is Tradebook's main scan: every AH visit, lowest price and quantity
  per item. ReplicateItems, when it isn't on cooldown, adds the per-listing data for the cheapest-15% market
  price. Tradebook also reads browse results and replicate data that another addon asked for (the events go
  to every addon), and never spends ReplicateItems when a scan came in recently.
- **Auctioneers:** Thunder Bluff: Stampi 8674 (map 1456, 40.3, 52.1), Gullem 8722 (39.1, 50.5). Stormwind:
  Jaxon 15659 (map 1453, 61.1, 70.7). Booty Bay (Blackwater): Auctioneer O'reely 15681 (map 1434, 26.6, 76.4).
- **Deposit** for 20 Linen Cloth (12/24/48 h): 13/52/156 at the Horde and Alliance houses. The first call
  returned nothing (item not cached yet). Blackwater (Booty Bay, 2026-12-08, after the probe
  learned to load the item and retry): **65/260/780, exactly 5× the faction houses**, as in classic (25% vs 5%).

## House map (2026-12-07)

Matched by tools/probe-api/match-house.mjs against the API dumps:
- **Normal, Horde = house 114.** Undercity browse: same lowest price for 75.5% of items (next best 4.1%);
  Undercity replicate samples: 60 of 60 (next best 12).
- **Normal, Alliance = house 111.** Stormwind browse (22:16): same lowest price for 80.4% of items (next best 4.1%).
- **Normal, Blackwater = house 117.** Booty Bay browse (2026-12-08 16:35 UTC, 13 pages, 4,448 items in about
  7 s): same lowest price for 94.5% of items (next best 3.7%), matched within 15 minutes of the API dump.
- So **Normal is set b (111/114/117)**, all three confirmed. The other sets (a 110/113/116, d 119/120/121, e 123/124/125, c 112/115/118 empty) belong to
  PvP, RP and RP-PvP in some order: needs a scan by a player on those rulesets.
- The match fades as the dump ages: run 11 hours later, the Undercity and Stormwind browses still pick their
  house but at only ~26% (next best ~4%). Match soon after the scan.
- One faction's houses (Thunder Bluff, Undercity) are one house: both Horde auctioneers seen so far are Normal Horde.

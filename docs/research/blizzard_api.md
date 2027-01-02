# Blizzard API for WoW: Forever: live findings

Checked with `tools/probe-api/probe.mjs` (client "Tradebook Forever", US). Newest at the bottom.

## 2026-12-07 (US)

- **Token:** client credentials, HTTP 200, lasts 24 h.
- **Rulesets:** `/data/wow/ruleset/index` (`dynamic-forever-us`) lists ids **1, 15, 3, 2**:
  1 = PvP, 2 = Normal, 3 = Roleplay, 15 = Roleplay PvP. All have status UP. (`/ruleset/4` is 404: the ids aren't 1–4.)
- **Houses:** every ruleset's `auctions/` index (trailing slash) lists the **same 15 houses**,
  5 sets of Alliance/Horde/Blackwater:

  | Set | Alliance | Horde | Blackwater | Item auctions (A / H / B) |
  |---|---|---|---|---|
  | a | 110 | 113 | 116 | 170k / 192k / 17k |
  | b | 111 | 114 | 117 | 187k / 198k / 24k |
  | c | 112 | 115 | 118 | **empty** (0 / 0 / 0) |
  | d | 119 | 120 | 121 | 45k / 30k / 1k |
  | e | 123 | 124 | 125 | 39k / 40k / 1.5k |

  (122 is not listed.)
- **The API does not say which ruleset a house belongs to.** A house's dump is the same whichever
  ruleset id is in the URL, and its `ruleset` / `commodities` links just echo the URL's ruleset. So the house →
  ruleset map has to be worked out some other way (see "Open").
- **Dumps:** item auctions are about 2–20 MB of JSON (up to ~200k auctions, ~5.9k distinct items).
  Fields: `id`, `item{id, context, bonus_lists, modifiers}`, `buyout`, optional `bid`, `quantity`, `time_left`.
  Commodities (`.../auctions/110/commodities`) are a separate dump: 10.9 MB, 124k auctions, 1,375 items,
  `unit_price` + `quantity`. All houses refreshed within about a minute of each other in this sample
  (Last-Modified 04:04:27–04:05:06 GMT).
- **If-Modified-Since:** answered **304** when the dump hadn't changed.
- **Static namespace:** plain `static-forever-us` works (item 2589 Linen Cloth: 200, quality, sell price).

## Open
- **House → ruleset map.** Confirmed in game 2026-12-07/08: **Normal = set b: Alliance 111, Horde 114, Blackwater 117**
  (docs/research/ah_ingame.md). Guess from the sizes: a and b are the two big rulesets (Normal, PvP); d and e
  are RP and RP-PvP; c (empty) is held back (Hardcore?). **Not confirmed.** Plan: the in-game
  `/tbdev ah` probe records a few exact listings (item, buyout, quantity) at a known ruleset and faction,
  and a script finds which house dump contains them.

## 2026-12-07: character profile (one test character; name not recorded)

- `/profile/wow/character/{name}-{surname}` (`profile-forever-us`): HTTP 200. Has `surname`, faction,
  race, class, guild, level and **`ruleset` {id, name}**, so a character lookup shows the right ruleset.
- `/professions`: HTTP 200. Primaries and secondaries, each with `tiers[]` {skill_points, max_skill_points,
  tier {id, name}, **known_recipes[] {id, name}**}. **Forever does return known recipes** (test: 82 Tailoring,
  51 Enchanting, 25 Cooking, 3 Fishing). The ids are API recipe ids, not spell ids: map them through
  `/data/wow/recipe/{id}` or by name before linking to recipe pages.
- The profile is as of the character's last logout (Last-Modified a day old), not live.
- Plan for the house map: the user plays Normal (ruleset 2), Horde and Alliance, so Normal's three
  houses can be confirmed in game; the others wait for other players' scans or a guess marked unconfirmed.

## 2027-01-02: four regions, listing ids, time_left (for the sales estimates)

- **Regions:** `us`, `eu`, `kr`, `tw` all answer with the same client, `dynamic-forever-{region}`. Rulesets: US and EU 1, 2, 3, 15;
  KR and TW 1 and 2. Every ruleset lists the same 15 houses with the same ids and names in every region. 112 / 115 / 118 are empty
  everywhere; in KR and TW 119-125 are empty too. So 36 houses. The names confirm 113 and 124 as Horde; the play type is never
  stated (by elimination in US, by the same ids elsewhere).
- **Updates:** about hourly in each region, all within about 3 minutes of a quarter past.
- **Listing ids** (34 million matches between hourly dumps, US 111, 114, 117, 120): the same id never changed item, price,
  bonuses or modifiers; quantity only went down; time_left never went up. New ids are always above the last dump's highest (3
  exceptions in 740,000, by at most 35). After the 2026-12-29 maintenance about 1,400 old commodity listings came back in each of 117 and 120.
- **time_left** fits SHORT < 30 min, MEDIUM 30 min - 2 h, LONG 2 - 12 h, VERY_LONG > 12 h: unsold listings last 2, 8 or 24 hours.
- **Relists by the same item, quantity and same-or-lower price:** no better than chance for the cheapest listings (23-28% match
  in the same hour, 26-29% against the new listings 3 hours away). Better than chance only for listings already undercut (gear 68%
  against 50%, commodities 43% against 27%), so only those are treated as relists.

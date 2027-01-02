# Redesign progress

For picking the work up in a new session. The brief is the user's prompt of 2027-01-01 (five phases: website regions and
look, data pages, money making and guides, addon fees and plan, sales figures in game). One phase at a time; stop and show the
result at the end of each. Branch: `redesign`. Nothing is merged, deployed or released without the user's OK.

## Decisions (user, 2027-01-02)

- **Relists** are only looked for among listings that were already undercut. The brief's rule (any match in the same hour)
  was measured to be no better than chance.
- **2-hour listings:** one that vanished before its length was up goes through the normal sold / cancelled rules, though its
  time left was under 2 hours. Everything else under 2 hours stays "expired or unclear".
- **History:** hourly prices 30 days, our own daily summaries 90 (Blizzard's API terms say 30 days; the daily ones are a
  judgement call the user made).
- **Server first:** the server part of Phase 1 goes live before the website part, after a separate OK.

## Phase 1

### Server part: built and tested on the branch, not live
- Four regions, 36 houses, set by `REGIONS`. Each region has its own loop. House ids in our database: Blizzard's id + 1000 per
  region (US unchanged, so no history row was rewritten). `packages/shared/src/houses.ts`.
- Automatic backup before the first change to an old database; rollback to the version before tested.
- Sales estimates from every pair of dumps: `fetcher/src/sales.ts` (rules in its header), tables `sales_hourly`, `sales_daily`,
  `sales_runs`. `price_steps`: what's listed at each price, newest dump only.
- A sale with a cheaper listing posted the same hour counts as sold but doubtful (it may have been cancelled).
- API: `?region=` on every route (US when absent), `/v1/houses` lists the regions collected and since when, `/v1/health`
  names late regions, `/v1/items?region=all`.
- The "Live prices are offline" message beside working prices: 30 and 90 day history took over 5 s on TrueNAS. Finished days
  are now sorted by item each night, and 90 days uses daily values.

- **Hourly check, 2027-01-02 04:22 UTC:** 36 of 36 houses compared in all four regions, no errors, no impossible counts.
- **Database size, four regions, from measured rows:** hourly prices about 250 MB a day (30 days: 7.6 GB), hourly sales about
  440 MB a day (14 days: 6.2 GB), daily prices and sales about 3 GB at 90 days (rough). About 17 GB in all, plus about
  4-5 GB of raw dumps (7 days) and the backups. Sales rows: 163 bytes each, about 113,000 an hour.

### Website part: built and tested, not committed, not live
- Region and play type picker (header, every page), saved in the browser; a link's `?region=&type=` lasts for that tab.
- Menu with panels, one header row; phone menu sheet; search in the header. New pages: `/auction-house/`, `/addon/`.
- One shared table (`site/src/table.ts`, `table()` in `build_site.py`): sorting, filters, pages, two-line rows on phones.
- API: `/v1/browse` and `/v1/browse/items` (the Auction House page and the home lists). **The server needs these and the
  regions live before the website is published.**
- Text removed or moved: `docs/REDESIGN_TEXT.md`.
- Shades changed for contrast: epic purple `#b968f5`, grey skill-ups `#9a9a9a`, error red `#e0705c`.
- Checked: 1440, 768 and 390 px; panels by mouse, keyboard and touch; Back and Forward; reduced motion; all regions and play
  types; server offline; an item nobody sells; addon links; every link on all 13,307 pages.
- Waiting for: a real screenshot of the addon from the user (`site/static/img/addon.png`); pages go without until then.

## Known, for later phases
- Sell rates run high in a region's first days: sold listings end sooner than ones that expire after 24 hours. Show low
  confidence until there are enough measured hours (Phase 2).
- Gear market prices mix versions (random stats) of an item; the sales rules keep them apart.
- The addon's "price" is the lowest buyout (a browse scan has no more); the website's is the cheapest 15%.
- Phase 4: the addon's plan prefers guaranteed (orange) skill-ups today; the brief's cheapest-per-point rule changes that.
- Phase 5: the API terms limit handing data on outside "authorized Applications": ask Blizzard before building the data pack.
- 77 items listed somewhere in the four regions have no page yet (rebuild the item list with `region=all`).

# Tradebook

A profession companion for **World of Warcraft: Forever**.

> For WoW Forever 1.60.1. Please report problems on GitHub.

## Features

- **Auction house prices** (2.0): a Scan tab on the auction house reads every item's lowest price in about a minute, for the Alliance, Horde and Blackwater houses apart. Prices are shared with other Tradebook players of your faction, shown in item tooltips, and used for craft cost and profit after the house's cut (15% at Blackwater, 5% at your faction's). `/tb prices off` turns it all off.
- **[tradebook.cc](https://tradebook.cc)**: every vendor, trainer and recipe, a map of where they stand, live auction prices with history charts (from Blizzard's auction house API, through the price server in [server/](server/)), craft cost per recipe and a character lookup. Alt+right-click an item in game for its page.
- A profession window laid out like the modern Professions window (recipe list on the left, details on the right). It replaces the default window, with a one-click switch back to the default UI.
- A bottom tab for every Forever profession, plus a **Camp** tab for campsite recipes.
- Crafting from Tradebook for the character you're logged into: Craft, quantity, Craft All. Enchants go straight onto an item you choose, one press each, with "Replace enchant?" answered when it's the same enchant.
- Every character's professions, skill levels and known recipes saved account-wide, with a fast **"Who can craft this?"** search.
- Reagent counts from bags, bank and mail (including mail you send to your own characters), missing-reagent highlights, an expandable reagent tree with the nearest vendors for each material, and shopping lists split into vendor and auction house.
- A **leveling plan**: a sure way to a profession's skill cap (orange recipes, cheapest first), with materials, cost and a shopping list.
- Where to get every recipe in Forever: trainers, vendors (with Merchant's Favor costs and reputation), the mobs that drop it with drop chances, world drops and quests; and the vendor price next to the auction house price.
- A **Vendors** tab: search any item a vendor sells, nearest vendors first, with prices and waypoints (or Alt+click an item in your bags or in chat). It ships with a community database of vendors and trainers scanned in game, and the vendors and trainers you open are scanned and shared in game with other Tradebook users (NPC data only; can be turned off).
- **Profession cooldowns** (transmutes, Mooncloth, Salt Shaker) for all your characters: on the Professions tab, each character card, the recipe details, a login chat line and the minimap button.
- **Train the next rank**: when a character can train Journeyman, Expert or Artisan, the requirements, cost, and the trainers, books or quests that teach it in Forever. Specializations (Gnomish/Goblin Engineering, Dragonscale/Elemental/Tribal Leatherworking) too.
- **Browse any profession**, even one none of your characters have, and see which of your characters **could learn** a recipe.
- A Camp tab for campsite recipes across all your characters.
- A read-only view of your Legacy profession perks.
- Friends' profession ranks if you use Fellowship Ledger, and where to farm materials if you use Questie.
- A minimap button and a Data Broker launcher.

## Optional addons

Tradebook works on its own; these add more when installed:

- **Questie**: vendors nobody has scanned yet, the mobs and gathering nodes for each material, and the nearest trainers and vendors for unlearned recipes, with waypoints (click an NPC nearby to target and mark it).
- **TomTom**: waypoints use TomTom's arrow (otherwise the game's map pin).
- **Fellowship Ledger**: friends' profession ranks.
- **Auctionator**: its prices when you have no recent scan of your own, and sending a shopping list to Auctionator. (Since 2.0 Tradebook reads auction prices itself.)

## Help build the vendor database

Tradebook shares the vendors and trainers you open with other Tradebook users in game, on a hidden channel (setting on by default; `/tb net` for status; see [docs/DATA.md](docs/DATA.md), "In-game sharing"). What your copy hears is exported by the maintainer's "import npc data" step. Or type `/tb export` in game, copy the string and paste it on [tradebook.cc/contribute](https://tradebook.cc/contribute/) (older copies: `/tb share` and the [Vendor data form](https://github.com/TankerALane/Tradebook/issues/new?template=vendor-data.yml)). Submissions are merged with `python -I scripts/merge_vendor_shares.py --d1 --issues` (an NPC from the website needs a second report) into `Tradebook/Data/CommunityVendors.lua` for the next release. Only vendor data is shared.

## Install

Install from CurseForge (search "Tradebook"), or download the zip from [GitHub Releases](https://github.com/TankerALane/Tradebook/releases) and extract the `Tradebook` folder into `World of Warcraft\_forever_\Interface\AddOns`.

## Credits

- Developed by **Decoupled Lane Studio**.
- Recipe source data adapted from **LibProfessionDB** by Pmptasty (MIT License).
- Classic disenchanting table from the **Warcraft Wiki** "Disenchanting tables" page (CC BY-SA 4.0), shown as classic until confirmed in WoW Forever.
- Skill-up ranges, map geometry and item data from WoW Forever's game data (via wago.tools).
- Auction prices on the website from Blizzard's World of Warcraft API. Map art © Blizzard Entertainment, shown on tradebook.cc for players' reference.

## License

MIT. See [LICENSE](LICENSE). Embedded libraries keep their own licenses.

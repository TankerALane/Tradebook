# Tradebook — CurseForge description

Keep this up to date as features ship. To paste it into the CurseForge project page, run
`python -I scripts/curseforge_html.py`: it opens this as a web page with buttons that copy the
summary and the description with their formatting (CurseForge's editor doesn't read Markdown).
Every optional addon below must also be listed as an optional dependency on CurseForge.

**Summary** (the one line under the project name):

> Professions for WoW Forever: auction house prices and profit, a better Professions window, every character's recipes, where to get every recipe, leveling plans, and a shared vendor database.

---

## Tradebook

The profession companion for **World of Warcraft: Forever**. A better Professions window, all your characters' professions in one place, **where to get every recipe in Forever**, checked in game, and **what everything costs at the auction house**.

### Auction house prices (new in 2.0)
- **Scan the auction house** with the **Tradebook: Scan** tab: the lowest price and quantity of every item in about a minute. Tradebook tells the Alliance, Horde and **Blackwater** houses apart by itself and keeps each one's prices, with the lowest price of each of the last 7 days. Works on every realm type: Normal, PvP, RP and RP-PvP.
- **Craft cost and profit** everywhere: recipe details, the profit column, leveling plans, shopping lists and rank-up costs, after the auction house's cut (15% at Blackwater, 5% at your faction's). Each price says where it's from and how old it is ("your scan, 3 h"). A vendor item that's only in limited stock is priced from the auction house instead. No other addon needed.
- **Prices in item tooltips**: what a vendor pays, your house's lowest price, how it compares with the last days, and the other houses of your ruleset.
- **Shared between players**: your scans are shared with other Tradebook users of your faction, and theirs with you, so you have prices before you've scanned. Odd prices wait until a second player agrees. Turn either way off in the settings.
- **Blackwater directions**: `/tb blackwater` gives the way to the nearest neutral auction house, and a recipe whose materials are clearly cheaper there says so.
- **Price history on [tradebook.cc](https://tradebook.cc)**: every item listed at an auction house has a page there with live prices and history charts for your realm type. Alt+right-click an item (or `/tb link <item>`) for a link to its page at your house.

### Professions tab (press K)
- **Your professions at a glance**, like the game's Professions book: your **two primary profession slots** (an empty box while one is free) and your **secondary professions** (Cooking, First Aid, Fishing; greyed out until learned), each with its rank and skill bar. Click one to open it.
- **Profession spells** (Alchemy, Smelting, Fishing...), **Find Herbs / Find Minerals** and **Disenchant**: Forever's spellbook doesn't list them, so drag them from here to your action bars, or click Find Herbs / Find Minerals to start tracking. Disenchant is on the Enchanting tab too: click it, then the item in your bags.
- **Free profession slot?** Click it for the nearest trainer of each profession you could learn, with a waypoint (Questie needed). Unlearned secondary professions show their nearest trainer too.
- **Unlearn a profession** with the red cross next to its skill bar (primary professions only). The game still asks you to type UNLEARN to confirm.
- **Profession cooldowns** for all your characters (transmutes, Mooncloth, Salt Shaker): what's ready, and when the rest will be ("tomorrow 09:30"). Click one to open the recipe. A chat line at login and the minimap button tell you when one is ready.
- Rather have K open the tab you had last? Turn off **K opens on Professions** in the options.
- **Characters**, **Legacy** and **Vendors** sit beside it as icon tabs down the right side of the window.

### Where to get every recipe
- **Every source, checked for Forever**: trainers, vendors, the **mobs that drop it** (with drop chances), world drops and quests. Wrong classic sources are gone, Forever's new vendors are in, and recipes that aren't in Forever say so.
- **Merchant's Favor recipes**: their cost and the supply camp reputation you need.
- **Vendor price vs auction house price**, with the cheaper one marked.
- **Real skill levels and training costs**, read from Forever's own trainers.
- Click any vendor, trainer or mob for a waypoint. If it's nearby, it's also targeted and marked.
- **Only NPCs you can use**: vendors and trainers the game has shown to be the other faction's (seen by Tradebook players in game) are left out of suggestions and marked hostile in the Vendors tab.

### Vendors tab: a community vendor database
- Search **any item** and see the **nearest vendors** that sell it, their price (gold, Merchant's Favor or other currency), zone and distance. Items no vendor sells show their **auction price** (with Questie). Filter like the auction house: **level range**, **rarity**, **usable by this character**, item type, zone and more.
- **Alt+click any item** in your bags or in chat to see it here straight away, with its nearest vendors.
- **Vendor > Auction**: items listed at the auction house for less than a vendor pays for them, biggest profit first. It checks every item Tradebook and Questie know, not just what vendors sell.
- **Limited-supply items**: the vendor's tooltip shows how many were left and, from your own visits, when it was sold out and how soon it was back in stock.
- Ships with **988 vendors and 266 trainers** scanned in game, from Orgrimmar to Teldrassil, and grows with every update. Search it all outside the game at **[tradebook.cc](https://tradebook.cc)**: vendors, trainers, every recipe, where to train each rank, limited-stock items, a **map** of every vendor, trainer and auctioneer, live auction prices with history charts, craft cost and profit per recipe, and any character's professions. **Right-click** an item or vendor (or a recipe's icon in the recipe details) for its page on the website, ready to copy.
- **Built by players**: every vendor and trainer you open is scanned and **shared in game** with other Tradebook users while you play. Log in later and the players online **catch you up** on what was shared in the last week. It runs on a hidden channel (nothing in your chat) and pauses in combat and dungeons. Only NPC data is shared (plus whether an Alliance or Horde character opened the NPC, so neutral vendors can be told apart), never your names or anything else about your characters, and you can turn it off in the settings.

### A better Professions window
- **Replaces the default window** (switch back any time with **Default UI**).
- **A tab for every profession** plus **Camp**, with a skill bar like the default. **Right-click a tab** to move it, hide it or show hidden ones again, hide every profession none of your characters have in one click, or give a character its own tab layout.
- **Recipe list** with search, Starred and Pinned sections, and filters: learned, not learned (learnable now, from a trainer, from a vendor, from a mob, nearest first), have materials (or everything but what a vendor sells), skill-up colour, and the crafted item's rarity, required level and whether you can use it.
- **Recipe details**: materials with bag, bank and **mailbox** counts (and which of your characters have them; mail you send to your own characters counts straight away), the **nearest vendors** that sell each one with their price, a tree of craftable materials, and skill-up ranges ("orange until 125").
- **Craft, quantity and Craft All**, and each cooldown recipe's time left.
- **Level Enchanting faster**: choose the item to enchant once, then each press of Craft (or a key you bind) enchants it again: no targeting, and "Replace enchant?" is answered for you when it's the same enchant.
- **Shift-click into search boxes**: while you're typing in the auction house's (or Auctionator's) search box, shift-clicking an item in Tradebook puts its name there instead of linking it in chat.
- **Disenchanting**: item tooltips show what an item disenchants into, its value and whether to disenchant or sell; enchanting materials show what they're disenchanted from. Results are recorded from real disenchants in Forever and shared between Tradebook users, so the table gets confirmed for Forever. Don't want it? Turn it off in the options.
- **Profession links**: click another player's profession link in chat and their recipes open in Tradebook, with materials, where to buy them and prices. The **link button** next to the skill bar posts your own profession in chat.

### Level up faster
- **Leveling plan**: a sure way to your skill cap (orange recipes, a skill-up every craft, cheapest first), step by step, with the materials you need, what you already have, the cost and a shopping list.
- **Train the next rank**: a button when you can train Journeyman, Expert or Artisan, with the requirements and the nearest trainers, books or quests.
- **Specializations**: Gnomish/Goblin Engineering and Dragonscale/Elemental/Tribal Leatherworking, with their quests.
- **Shopping lists**, split into what to buy from a vendor and what to buy at the auction house.

### All your characters
- Every character's professions, recipes, bags and bank, saved account-wide.
- **"Who can craft…?"** search across all of them, and **Could learn it** for recipes nobody knows yet.
- **Characters view**: who is next to rank up, missing recipes, profession cooldowns, stale-data warning.
- **Browse any profession**, even one none of your characters have.
- **Camp tab** for campsite recipes, and **Legacy** for your Legacy profession perks.

### Optional addons
Tradebook works on its own. These add more when installed:

| Addon | What it adds |
|---|---|
| **Questie** | Vendors nobody has scanned yet in the Vendors tab, finding items no vendor sells there, and many more items for the Vendor > Auction filter. The nearest trainers and vendors for recipes you haven't learned. For each material: the mobs that drop it and the nodes it's gathered from. |
| **Auctionator** | Its prices when you have no recent scan of your own, and **Send to Auctionator** for shopping lists. (Tradebook reads auction prices itself since 2.0.) |
| **TomTom** | Waypoints use TomTom's arrow (otherwise the game's map pin). |
| **Fellowship Ledger** | Your **friends' profession ranks** on each profession tab. |

### Notes
- **WoW Forever only.**
- Recipe sources are checked against Forever's own game data, QuestieDB (read while you play, nothing copied) and Forever websites. Anything only one source names is marked "(unconfirmed)".
- Commands: `/tb` opens Tradebook, `/tb scan` scans the auction house, `/tb prices` shows saved prices, `/tb blackwater` points the way to Blackwater, `/tb web <item>` gives its tradebook.cc link, `/tb help` lists the rest. `/tb export` gives your scans as a string to paste on [tradebook.cc/contribute](https://tradebook.cc/contribute/) if you'd like to help that way too.
- Website: https://tradebook.cc. Free and open source (MIT): https://github.com/TankerALane/Tradebook. Bug reports welcome on GitHub.

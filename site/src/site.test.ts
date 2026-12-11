import { test } from "node:test";
import assert from "node:assert/strict";
import { coins, moneyHtml, moneyText } from "./money.ts";
import { agoText } from "./age.ts";
import { type Choice, readChoice, toggled, compareHouse, houseKey, playType, siteHouse, SITE_HOUSES, SITE_RULESETS } from "./houses.ts";
import { blackwaterNotes, extremes } from "./compare.ts";
import type { Price } from "./api.ts";
import { adler32, summarize, unpack } from "./tbexport.ts";
import { describe } from "./contribute.ts";
import { type Filter, type MapInfo, type Names, type Pin, bestMap, keeps, place, search, wayText, zonesOn } from "./mapcalc.ts";

function price(house: string, market: number, cut: number, quantity = 10): Price {
    return {
        house, min: market, market, quantity, auctions: 1, updated_at: 0, seen_at: 0, cut,
        net_min: Math.floor(market * (1 - cut) + 0.5), net_market: Math.floor(market * (1 - cut) + 0.5),
    };
}

test("money: gold, silver and copper", () => {
    assert.deepEqual(coins(124005), { g: 12, s: 40, c: 5 });
    assert.equal(moneyText(124005), "12g 40s 5c");
    assert.equal(moneyText(0), "0c");
    assert.equal(moneyText(10000), "1g");
    assert.equal(moneyText(12345678), "1,234g 56s 78c");
    assert.equal(moneyHtml(105), '<span class="money"><span class="coin silver">1</span><span class="coin copper">5</span></span>');
});

test("age text", () => {
    assert.equal(agoText(30), "just now");
    assert.equal(agoText(5 * 60), "5 min ago");
    assert.equal(agoText(3 * 3600), "3 h ago");
    assert.equal(agoText(86400 * 2), "2 days ago");
});

test("houses: any mix, remembered; the address marks your house without saving it", () => {
    const keys = (c: Choice) => c.shown.map(houseKey);
    assert.deepEqual(SITE_RULESETS, ["normal", "pvp", "rp", "rppvp"]);
    assert.deepEqual(SITE_HOUSES.map(houseKey), ["pvp-alliance", "pvp-horde", "pvp-blackwater",
        "normal-alliance", "normal-horde", "normal-blackwater", "rp-alliance", "rp-horde", "rp-blackwater",
        "rppvp-alliance", "rppvp-horde", "rppvp-blackwater"]);
    const fresh = readChoice("", null);
    assert.equal(fresh.ruleset, "normal");
    assert.deepEqual(fresh.houses.map(houseKey), ["normal-alliance", "normal-horde", "normal-blackwater"]);
    assert.deepEqual(keys(fresh), ["normal-alliance", "normal-horde"]);
    assert.equal(fresh.saved, false);
    assert.deepEqual(keys(readChoice("", "normal-blackwater,normal-horde")), ["normal-horde", "normal-blackwater"]);
    assert.deepEqual(keys(readChoice("", "nonsense")), ["normal-alliance", "normal-horde"]);
    const linked = readChoice("?h=normal-blackwater", "normal-alliance");
    assert.deepEqual(keys(linked), ["normal-blackwater", "normal-alliance"]);
    assert.equal(linked.mine?.faction, "Blackwater");
    assert.equal(readChoice("?h=set-c-horde", null).mine, undefined); // not on the site: ignored
    // Toggling: on, off, and never all off.
    const bw = siteHouse("normal-blackwater")!, ally = siteHouse("normal-alliance")!;
    assert.equal(toggled(fresh.shown, bw), "normal-alliance,normal-horde,normal-blackwater");
    assert.equal(toggled(fresh.shown, ally), "normal-horde");
    assert.equal(toggled([ally], ally), "normal-alliance");
    // Blackwater note compares with your house, or the only faction house shown.
    assert.equal(compareHouse(readChoice("?h=normal-horde", null))?.faction, "Horde");
    assert.equal(compareHouse(readChoice("", "normal-alliance,normal-blackwater"))?.faction, "Alliance");
    assert.equal(compareHouse(fresh), undefined);
    assert.equal(compareHouse(readChoice("?h=normal-blackwater", null)), undefined);
});

test("play types: saved in the header, factions carry across, an addon link wins for its page", () => {
    const keys = (c: Choice) => c.shown.map(houseKey);
    assert.equal(playType("", null), "normal");
    assert.equal(playType("", "pvp"), "pvp");
    assert.equal(playType("", "rp"), "rp");
    assert.equal(playType("", "rppvp"), "rppvp");
    assert.equal(playType("", "hardcore"), "normal"); // not on the site
    assert.equal(playType("?h=pvp-horde", "normal"), "pvp");
    assert.equal(playType("?h=normal-horde", "pvp"), "normal");
    const pvp = readChoice("", "normal-alliance,normal-blackwater", "pvp");
    assert.deepEqual(keys(pvp), ["pvp-alliance", "pvp-blackwater"]);
    assert.deepEqual(keys(readChoice("?h=pvp-horde", null, "normal")), ["pvp-horde", "pvp-alliance"]);
    assert.equal(siteHouse("pvp-horde")?.confirmed, false); // shown, tagged "Not confirmed"
    assert.equal(siteHouse("pvp-alliance")?.confirmed, true);
});

test("blackwater: cheaper to buy on price; better to sell only after its 15% cut", () => {
    // Blackwater 80c vs 100c: 20% cheaper to buy; selling there keeps 68 vs 95.
    assert.deepEqual(blackwaterNotes(price("normal-horde", 100, 0.05), price("normal-blackwater", 80, 0.15)), { buy: 20 });
    // Blackwater 105c: dearer, and 105 * 0.85 = 89 < 95 kept at home: no notes.
    assert.deepEqual(blackwaterNotes(price("normal-horde", 100, 0.05), price("normal-blackwater", 105, 0.15)), {});
    // Blackwater 130c: 111 kept vs 95, 16% more.
    assert.deepEqual(blackwaterNotes(price("normal-horde", 100, 0.05), price("normal-blackwater", 130, 0.15)), { sell: 16 });
    // Nothing listed on one side: nothing said.
    assert.deepEqual(blackwaterNotes(price("normal-horde", 100, 0.05), price("normal-blackwater", 50, 0.15, 0)), {});
});

test("cheapest and dearest marks", () => {
    const p = [price("a", 10, 0.05), price("b", 30, 0.05), price("c", 10, 0.15), price("d", 99, 0.05, 0)];
    assert.deepEqual(extremes(p), { cheapest: ["a", "c"], dearest: ["b"] });
    assert.deepEqual(extremes([price("a", 10, 0.05)]), { cheapest: [], dearest: [] });
});

test("history: one point per update, steps carried on to now, houses on one time axis", async () => {
    const { merge, tableRows } = await import("./history.ts");
    const H = 3600;
    // Horde at 0 and 2 h (gone at 2 h); Alliance's copy of the same updates comes 20 s later.
    const a = { resolution: "hourly" as const, t: [0, 2 * H], min: [9, null], market: [10, null], qty: [5, 0] };
    const b = { resolution: "hourly" as const, t: [H + 20], min: [18], market: [20], qty: [7] };
    const m = merge([a, b], [null, { min: 17, market: 19, quantity: 8 }], 3 * H);
    assert.deepEqual(m.t, [0, H + 20, 2 * H, 3 * H]);
    assert.deepEqual(m.market[0], [10, 10, null, null]); // stopped being listed at 2 h
    assert.deepEqual(m.market[1], [null, 20, 20, 19]); // nothing before; now = current price
    assert.deepEqual(m.qty[1], [null, 7, 7, 8]);
    // Updates seconds apart are one point (the later time); the values are those after both.
    const close = merge([{ ...a, t: [H, H + 15] , market: [10, 11], min: [1, 1], qty: [1, 1] }, { ...b, t: [H + 30] }], [undefined, undefined], 3 * H);
    assert.deepEqual(close.t, [H + 30, 3 * H]);
    assert.deepEqual(close.market, [[11, 11], [20, 20]]);
    const daily = { resolution: "daily" as const, t: [0, 86400 * 2], min: [1, 2], market: [3, 4], qty: [1, 1] };
    assert.deepEqual(merge([daily], [undefined], 86400 * 3).market[0], [3, 4, null]); // no current: gap at now
    assert.deepEqual(merge([{ ...a, t: [], min: [], market: [], qty: [] }], [undefined], 400).t, []);
    // Table: newest first; many points fold to the last of each day.
    assert.deepEqual(tableRows(m).map((r) => r.t), [3 * H, 2 * H, H + 20, 0]);
    const many = merge([{ resolution: "hourly", t: Array.from({ length: 100 }, (_, i) => i * H), min: Array(100).fill(1),
        market: Array(100).fill(2), qty: Array(100).fill(1) }], [undefined], 100 * H);
    assert.equal(tableRows(many).length, 5); // 100 hours + now = parts of 5 days
});

test("chart axis money", async () => {
    const { axisMoney } = await import("./money.ts");
    assert.equal(axisMoney(12345), "1g 23s");
    assert.equal(axisMoney(10000), "1g");
    assert.equal(axisMoney(4510), "45s 10c");
    assert.equal(axisMoney(8), "8c");
});

test("craft: cheapest of vendor and auction, total, profit after the cut", async () => {
    const { column, cheapest } = await import("./craftcalc.ts");
    assert.deepEqual(cheapest(50, 60), [50, "vendor"]);
    assert.deepEqual(cheapest(50, 50), [50, "vendor"]);
    assert.deepEqual(cheapest(50, 40), [40, "auction"]);
    assert.equal(cheapest(undefined, undefined), null);
    const p = (market: number, quantity = 10): Price => ({ house: "h", min: market, market, quantity, auctions: 1, updated_at: 0,
        seen_at: 0, cut: 0.05, net_min: 0, net_market: 0 });
    const d = { made: 9, count: [1, 1] as [number, number], reagents: [
        { id: 1, qty: 2, name: "a", q: 1, href: "" }, { id: 2, qty: 1, name: "b", q: 1, href: "", vendor: 30 }] };
    // 2 × 100 at auction + 30 from a vendor (the auction's 40 is dearer) = 230; sells 300, keeps 285 at 5%.
    assert.deepEqual(column(d, { 1: p(100), 2: p(40), 9: p(300) }, 0.05),
        { cost: [200, 30], source: ["auction", "vendor"], total: 230, unpriced: 0, sells: 300, keep: 285, profit: 55, vendor: null, vendorProfit: null });
    // A vendor pays 40 each: 2 made = 80, less 230 = −150; no cut, and it works with nothing listed.
    const v = column({ ...d, count: [1, 3], vendorSell: 40 }, { 1: p(100), 2: p(40) }, 0.05);
    assert.deepEqual([v.vendor, v.vendorProfit, v.profit], [80, -150, null]);
    // Blackwater keeps 255; a reagent with no price makes the total a floor.
    const bw = column(d, { 2: p(40), 9: p(300) }, 0.15);
    assert.deepEqual([bw.total, bw.unpriced, bw.keep, bw.profit], [30, 1, 255, 225]);
    // Makes 1–3: about 2 sold. Nothing listed for the made item: no sell or profit.
    assert.equal(column({ ...d, count: [1, 3] }, { 9: p(300) }, 0.05).sells, 600);
    assert.equal(column(d, { 9: p(300, 0) }, 0.05).profit, null);
});

test("craft over time: cost and keep per house from the items' history", async () => {
    const { craftSeries, calcItems } = await import("./craftcalc.ts");
    const { merge } = await import("./history.ts");
    const H = 3600;
    const d = { made: 9, count: [1, 1] as [number, number], reagents: [
        { id: 1, qty: 2, name: "a", q: 1, href: "" }, { id: 2, qty: 1, name: "b", q: 1, href: "", vendor: 30 }] };
    const items = calcItems(d);
    assert.deepEqual(items, [1, 2, 9]);
    const h = (t: number[], market: (number | null)[]) => ({ resolution: "hourly" as const, t, market, min: market, qty: market.map((m) => (m ? 5 : 0)) });
    // One house: reagent 1 listed from H (100, then 120 at 2H); reagent 2 never listed (vendor 30);
    // the made item sells for 300 from H, gone at 2H.
    const m = merge([h([H, 2 * H], [100, 120]), h([], []), h([H, 2 * H], [300, null])], [undefined, undefined, undefined], 3 * H);
    const c = craftSeries(d, items, [0.05], m);
    assert.deepEqual(c.t, [H, 2 * H, 3 * H]);
    assert.deepEqual(c.cost[0], [230, 270, 270]);
    assert.deepEqual(c.keep[0], [285, null, null]);
    // A reagent with no price and no vendor: no cost then.
    const gap = merge([h([2 * H], [100]), h([], []), h([H], [300])], [undefined, undefined, undefined], 3 * H);
    assert.deepEqual(craftSeries(d, items, [0.05], gap).cost[0], [null, 230, 230]);
});

test("character: names, the profile cut down, recipes matched by name", async () => {
    const { characterSlug, shapeCharacter, matchRecipes } = await import("./character.ts");
    assert.equal(characterSlug("  Aria Brightwind "), "aria-brightwind");
    assert.equal(characterSlug("aria-brightwind"), "aria-brightwind");
    assert.equal(characterSlug("Élodie Vane"), "élodie-vane");
    assert.equal(characterSlug("aria"), null);
    assert.equal(characterSlug("aria bright wind"), null);
    assert.equal(characterSlug("a1 b2"), null);
    assert.equal(characterSlug("<script> x"), null);
    const c = shapeCharacter({
        name: "Aria", surname: "Brightwind", level: 35, race: { name: "Undead" }, character_class: { name: "Priest" },
        faction: { name: "Horde" }, ruleset: { name: "Normal", id: 2 }, last_login_timestamp: 1796880071000, experience: 5,
    }, {
        primaries: [{ profession: { name: "Tailoring", id: 197 }, tiers: [{ skill_points: 145, max_skill_points: 225,
            tier: { name: "Tailoring" }, known_recipes: [{ name: "Brown Linen Shirt", id: 1 }, { name: "Bolt of Linen Cloth", id: 2 }] }] }],
        secondaries: [{ profession: { name: "Fishing", id: 356 }, tiers: [{ skill_points: 140, max_skill_points: 225, known_recipes: [] }] }],
    });
    assert.deepEqual([c.name, c.surname, c.level, c.race, c.cls, c.faction, c.ruleset, c.guild, c.lastLogin],
        ["Aria", "Brightwind", 35, "Undead", "Priest", "Horde", "Normal", null, 1796880071]);
    assert.deepEqual(c.professions.map((p) => [p.id, p.primary, p.skill, p.max, p.known.length]), [[197, true, 145, 225, 2], [356, false, 140, 225, 0]]);
    assert.equal(shapeCharacter({ name: "X" }, null).professions.length, 0);
    const rows: [number, string, number, string, number][] = [[3915, "Brown Linen Shirt", 1, "auto", 1], [2963, "Bolt of Linen Cloth", 1, "auto", 1], [7623, "Brown Linen Robe", 30, "trainer", 1]];
    const m = matchRecipes(rows, [...c.professions[0].known, { id: 9, name: "Disenchant" }]);
    assert.deepEqual([m.known.map((r) => r[0]), m.missing.map((r) => r[0])], [[3915, 2963], [7623]]);
});

test("previews: bots only, prices in house order", async () => {
    const { isPreviewBot, previewText } = await import("./preview.ts");
    assert.equal(isPreviewBot("Mozilla/5.0 (compatible; Discordbot/2.0; +https://discordapp.com)"), true);
    assert.equal(isPreviewBot("facebookexternalhit/1.1"), true);
    assert.equal(isPreviewBot("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36"), false);
    assert.equal(previewText([{ house: "normal-horde", market: 9800, quantity: 3 }, { house: "normal-alliance", market: 10200, quantity: 5 },
        { house: "normal-blackwater", market: 500, quantity: 0 }]), "Auction house now: Alliance 1g 2s, Horde 98s (Normal, market price).");
    assert.equal(previewText([]), null);
});

test("export: reads the addon's /tb export string (same string as tests/run.lua)", () => {
    const packed = "TBX1.37de1b03.\nKhCKwxPwxFwxGouHB+GQuGENgh+GAKK0EGQ1GB+IhyMJrMogJhpNxkM5yMpugg0G\n"
        + "Q5Pw0G4uG0sgswGI3G0XGE4nAKJMLGw3hQxjAtgc7ns/glCgY";
    const text = "TBV1~1.15.8~2.0.0~1~0\nV~1250~Drake Lindgren~1429~47.6~41.6~1765000000\nI~2678~10~-1~\nI~2678~10~-1~";
    assert.deepEqual(unpack(packed), { text });
    assert.deepEqual(unpack(`  ${packed.replace(/\n/g, "\r\n  ")}\n`), { text }, "spaces and line breaks don't matter");
    assert.deepEqual(unpack(packed.slice(0, -1) + (packed.endsWith("A") ? "B" : "A")), { error: "checksum" });
    assert.deepEqual(unpack(packed.slice(0, 40)), { error: "checksum" }, "cut short");
    assert.deepEqual(unpack(text), { error: "old" });
    assert.deepEqual(unpack("hello"), { error: "not an export" });
    assert.equal(adler32(new TextEncoder().encode("Wikipedia")), 0x11e60398);
    const sum = summarize(text)!;
    assert.equal(sum.vendors, 1);
    assert.equal(sum.items, 2);
    assert.equal(sum.version, "2.0.0");
    assert.equal(summarize("TBV1~b~v~0~0\nX~1"), null, "no NPC in it");
    assert.equal(summarize("V~1~a"), null, "no header");
    assert.equal(describe(sum), "It holds 1 vendor (2 items), from Tradebook 2.0.0.");
    assert.equal(describe({ ...sum, trainers: 2, services: 9, auctioneers: 1, confirmed: 30 }),
        "It holds 1 vendor (2 items), 2 trainers (9 recipes and ranks), 1 auctioneer and 30 NPCs confirmed unchanged, from Tradebook 2.0.0.");
});

const MAPS: Record<string, MapInfo> = {
    "1415": { n: "Eastern Kingdoms", t: "continent" },
    "1414": { n: "Kalimdor", t: "continent" },
    "1429": { n: "Elwynn Forest", t: "zone", c: 1415, r: [0.4, 0.6, 0.5, 0.8] },
    "1453": { n: "Stormwind City", t: "zone", c: 1415, r: [0.4, 0.5, 0.45, 0.6] },
    "1446": { n: "Tanaris", t: "zone", c: 1414, r: [0.5, 0.7, 0.7, 0.9] },
    "2521": { n: "Zephras Isle", t: "zone" },
};

test("map: a pin on its zone and on the continent", () => {
    const pin: Pin = { i: 1, n: "Vendor", x: 50, y: 25, f: "a", r: "v" };
    assert.deepEqual(place(pin, "1429", "1429", MAPS), [0.5, 0.25]);
    const [x, y] = place(pin, "1429", "1415", MAPS)!;
    assert.ok(Math.abs(x - 0.45) < 1e-9 && Math.abs(y - 0.65) < 1e-9);
    assert.equal(place(pin, "1429", "1414", MAPS), null, "other continent");
    assert.equal(place(pin, "2521", "1415", MAPS), null, "a zone with no continent");
    assert.deepEqual(zonesOn("1415", MAPS), ["1415", "1429", "1453"]);
    assert.deepEqual(zonesOn("2521", MAPS), ["2521"]);
    assert.equal(wayText(pin, "Elwynn Forest"), "/way Elwynn Forest 50.0 25.0 Vendor");
});

test("map: filters", () => {
    const f = (o: Partial<Filter> = {}): Filter => ({ roles: new Set(["v", "t", "a", "b"]), prof: 0, side: "", item: 0, recipe: 0, ...o });
    const vendor: Pin = { i: 1, n: "V", x: 1, y: 1, f: "h", r: "v", it: [10, 20], pr: [171] };
    const trainer: Pin = { i: 2, n: "T", x: 1, y: 1, f: "", r: "t", p: 171, rc: [500] };
    const auction: Pin = { i: 3, n: "A", x: 1, y: 1, f: "n", r: "a" };
    assert.ok(keeps(vendor, f()));
    assert.ok(!keeps(vendor, f({ roles: new Set(["t"]) })));
    assert.ok(!keeps(vendor, f({ side: "a" })), "Horde only");
    assert.ok(keeps(trainer, f({ side: "a" })), "faction unknown: shown");
    assert.ok(keeps(auction, f({ side: "h" })), "both factions");
    assert.ok(keeps(trainer, f({ prof: 171 })) && !keeps(trainer, f({ prof: 164 })));
    assert.ok(keeps(auction, f({ prof: 164 })), "auctioneers ignore the profession");
    assert.ok(keeps(vendor, f({ item: 20 })) && !keeps(vendor, f({ item: 30 })));
    assert.ok(keeps(trainer, f({ recipe: 500 })) && !keeps(vendor, f({ recipe: 500 })));
    assert.ok(keeps(vendor, f({ recipe: 500 }), 10), "sells the recipe item");
});

test("map: search and the best map", () => {
    const names: Names = {
        items: { "10": ["Empty Vial", [1429, 1446]], "11": ["Copper Bar", [1453]] },
        recipes: { "500": ["Elixir of Minor Defense", 171, [1429]] },
        recipeItems: {},
        npcs: [[1, "Alchemist Mallory", 1429, "t"], [2, "Vial Seller", 1446, "v"]],
    };
    const hits = search(names, "vial");
    assert.deepEqual(hits.map((h) => [h.kind, h.name]), [["npc", "Vial Seller"], ["item", "Empty Vial"]]);
    assert.deepEqual(search(names, "v"), [], "needs 2 letters");
    assert.equal(search(names, "elixir")[0].kind, "recipe");
    assert.equal(bestMap([1429, 1446], MAPS, "1415"), "1415", "one is on the map shown");
    assert.equal(bestMap([1446], MAPS, "1415"), "1446");
    assert.equal(bestMap([1429, 1453, 1446], MAPS, "1414"), "1414");
    assert.equal(bestMap([1429, 1453, 1446], MAPS, "2521"), "1415");
    assert.equal(bestMap([], MAPS, "2521"), "2521");
});

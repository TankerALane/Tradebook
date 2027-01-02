import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { summarize, sellerNet, ItemListings } from "./market.js";
import { HOUSES, REGIONS, houseKey, houseByKey, isRegion, CUT } from "./houses.js";

const testDir = fileURLToPath(new URL("../test/", import.meta.url));

interface Vector {
    note: string;
    listings: [number, number][];
    min?: number;
    market?: number;
    quantity?: number;
    auctions?: number;
    empty?: boolean;
}

test("market price vectors", () => {
    const vectors = JSON.parse(readFileSync(testDir + "market_vectors.json", "utf8")) as Vector[];
    for (const v of vectors) {
        const s = summarize(v.listings.map(([unit, qty]) => ({ unit, qty })));
        if (v.empty) {
            assert.equal(s, null, v.note);
        } else {
            assert.deepEqual(s, { min: v.min, market: v.market, quantity: v.quantity, auctions: v.auctions }, v.note);
        }
    }
});

test("seller net vectors (the addon's Lua tests check the same file)", () => {
    const vectors = JSON.parse(readFileSync(testDir + "net_vectors.json", "utf8")) as number[][];
    for (const [unit, count, cut, net] of vectors) assert.equal(sellerNet(unit, count, cut), net, `${unit} x${count} @${cut}`);
});

test("listings collected per item", () => {
    const l = new ItemListings();
    l.add(2589, 30, 20);
    l.add(2589, 25, 5);
    l.add(4306, 0, 1); // no price: no summary
    const s = l.summaries();
    assert.equal(l.size, 2);
    assert.deepEqual(s.get(2589), { min: 25, market: 25, quantity: 25, auctions: 2 });
    assert.equal(s.has(4306), false);
});

test("houses: 36 in four regions; ids unique, US ids unchanged", () => {
    const count = (r: string) => HOUSES.filter((h) => h.region === r).length;
    assert.deepEqual(REGIONS.map(count), [12, 12, 6, 6]);
    assert.equal(new Set(HOUSES.map((h) => h.id)).size, 36);
    assert.equal(new Set(HOUSES.map((h) => `${h.region} ${houseKey(h)}`)).size, 36);
    assert.ok(HOUSES.filter((h) => h.region === "us").every((h) => h.id === h.blizzardId));
    assert.deepEqual(houseByKey("normal-horde"), { id: 114, blizzardId: 114, region: "us", ruleset: "normal", faction: "Horde", confirmed: true });
    assert.deepEqual([houseByKey("normal-horde", "eu")?.id, houseByKey("normal-horde", "eu")?.blizzardId], [1114, 114]);
    assert.equal(houseByKey("pvp-blackwater", "tw")?.id, 3116);
    assert.equal(houseByKey("rp-horde", "kr"), undefined); // KR and TW have no roleplaying rulesets
    assert.equal(houseByKey("nope"), undefined);
    assert.ok(!HOUSES.some((h) => [112, 115, 118].includes(h.blizzardId)));
    const ids = (ruleset: string) => HOUSES.filter((h) => h.region === "eu" && h.ruleset === ruleset).map((h) => h.blizzardId);
    assert.deepEqual([ids("pvp"), ids("normal"), ids("rp"), ids("rppvp")],
        [[110, 113, 116], [111, 114, 117], [119, 120, 121], [123, 124, 125]]);
    assert.ok(isRegion("kr") && !isRegion("cn") && !isRegion(undefined));
    assert.equal(CUT.Blackwater, 0.15);
});

test("price steps: units at each price, cheapest first", () => {
    const l = new ItemListings();
    l.add(1, 30, 20);
    l.add(1, 25, 5);
    l.add(1, 30, 1);
    l.add(2, 0, 4); // bid only
    assert.deepEqual([...l.steps()], [[1, [{ unit: 25, qty: 5 }, { unit: 30, qty: 21 }]]]);
});

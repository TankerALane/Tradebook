import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { summarize, sellerNet, ItemListings } from "./market.js";
import { HOUSES, houseKey, houseByKey, CUT } from "./houses.js";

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

test("houses: 15, keys unique, Normal confirmed", () => {
    assert.equal(HOUSES.length, 15);
    assert.equal(new Set(HOUSES.map(houseKey)).size, 15);
    assert.equal(new Set(HOUSES.map((h) => h.id)).size, 15);
    assert.deepEqual(houseByKey("normal-horde"), { id: 114, region: "us", ruleset: "normal", faction: "Horde", confirmed: true });
    assert.equal(houseByKey("normal-blackwater")?.id, 117);
    assert.equal(houseByKey("nope"), undefined);
    assert.deepEqual(HOUSES.filter((h) => h.ruleset === "pvp").map((h) => [h.id, h.confirmed]),
        [[110, true], [113, false], [116, true]]);
    assert.deepEqual(HOUSES.filter((h) => h.ruleset === "rp").map((h) => [h.id, h.confirmed]),
        [[119, true], [120, true], [121, true]]);
    assert.deepEqual(HOUSES.filter((h) => h.ruleset === "rppvp").map((h) => [h.id, h.confirmed]),
        [[123, true], [124, false], [125, true]]);
    assert.equal(CUT.Blackwater, 0.15);
});

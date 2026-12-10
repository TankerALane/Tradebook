import { test } from "node:test";
import assert from "node:assert/strict";
import { coins, moneyHtml, moneyText } from "./money.ts";
import { agoText } from "./age.ts";
import { type Choice, readChoice, toggled, compareHouse, houseKey, siteHouse, SITE_HOUSES } from "./houses.ts";
import { blackwaterNotes, extremes } from "./compare.ts";
import type { Price } from "./api.ts";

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
    assert.deepEqual(SITE_HOUSES.map(houseKey), ["normal-alliance", "normal-horde", "normal-blackwater"]);
    const fresh = readChoice("", null);
    assert.deepEqual(keys(fresh), ["normal-alliance", "normal-horde"]);
    assert.equal(fresh.saved, false);
    assert.deepEqual(keys(readChoice("", "normal-blackwater,normal-horde")), ["normal-horde", "normal-blackwater"]);
    assert.deepEqual(keys(readChoice("", "nonsense")), ["normal-alliance", "normal-horde"]);
    const linked = readChoice("?h=normal-blackwater", "normal-alliance");
    assert.deepEqual(keys(linked), ["normal-blackwater", "normal-alliance"]);
    assert.equal(linked.mine?.faction, "Blackwater");
    assert.equal(readChoice("?h=set-a-horde", null).mine, undefined); // unconfirmed: ignored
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

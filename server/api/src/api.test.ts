import { test } from "node:test";
import assert from "node:assert/strict";
import { buildApp, regionParam, itemId, housesParam, itemList, BadRequest, type Db } from "./app.js";

const NOW = new Date("2026-12-09T21:00:00Z");

// A fake database: answers by which table the SQL reads, records the parameters.
function fakeDb(data: { houses?: unknown[]; current?: unknown[]; hourly?: unknown[]; daily?: unknown[]; fail?: boolean }) {
    const seen: { sql: string; params?: unknown[] }[] = [];
    const db: Db = {
        async query<T>(sql: string, params?: unknown[]) {
            seen.push({ sql, params });
            if (data.fail) throw new Error("connection refused");
            if (sql.includes("FROM houses")) return { rows: (data.houses ?? []) as T[] };
            if (sql.includes("FROM price_current")) return { rows: (data.current ?? []) as T[] };
            if (sql.includes("FROM price_hourly")) return { rows: (data.hourly ?? []) as T[] };
            if (sql.includes("FROM price_daily")) return { rows: (data.daily ?? []) as T[] };
            return { rows: [] };
        },
    };
    return { db, seen };
}

const current = (house: number, item: number, min: number, market: number) => ({
    house_id: house, item_id: item, min_buyout: String(min), market_price: String(market), quantity: 40, auctions: 3,
    updated_at: new Date("2026-12-09T20:23:12Z"), seen_at: new Date("2026-12-09T20:23:12Z"),
});

test("input checks", () => {
    assert.equal(itemId("2589"), 2589);
    for (const bad of ["0", "-1", "1.5", "abc", "1234567890", "", undefined]) assert.throws(() => itemId(bad), BadRequest);
    assert.equal(housesParam(undefined).length, 12);
    assert.deepEqual(housesParam("normal-horde", "eu").map((h) => h.id), [1114]);
    assert.throws(() => housesParam("rp-horde", "tw"), BadRequest);
    assert.equal(regionParam(undefined), "us");
    assert.equal(regionParam("kr"), "kr");
    assert.throws(() => regionParam("cn"), BadRequest);
    assert.deepEqual(housesParam("normal-horde,normal-horde").map((h) => h.id), [114]);
    assert.throws(() => housesParam("normal-goblins"), BadRequest);
    assert.deepEqual(itemList("1,2,2,3"), [1, 2, 3]);
    assert.throws(() => itemList(Array.from({ length: 101 }, (_, i) => i + 1).join(",")), /at most 100/);
    assert.throws(() => itemList("1,,2"), BadRequest);
});

test("prices: per house, with the seller's net after the cut; cache and CORS headers", async () => {
    const { db, seen } = fakeDb({ current: [current(114, 2589, 100, 120), current(117, 2589, 80, 90)] });
    const app = buildApp(db, { now: () => NOW });
    const r = await app.inject({ url: "/v1/items/2589/prices?houses=normal-horde,normal-blackwater",
        headers: { origin: "https://tradebook.cc" } });
    assert.equal(r.statusCode, 200);
    assert.equal(r.headers["cache-control"], "public, max-age=300");
    assert.equal(r.headers["access-control-allow-origin"], "*");
    assert.equal(r.headers.vary, undefined);
    const body = r.json();
    assert.equal(body.item, 2589);
    assert.deepEqual(body.prices[0], { house: "normal-horde", min: 100, market: 120, quantity: 40, auctions: 3,
        updated_at: 1796847792, seen_at: 1796847792, cut: 0.05, net_min: 95, net_market: 114 });
    assert.equal(body.prices[1].house, "normal-blackwater");
    assert.equal(body.prices[1].net_min, 68); // 80 less 15%
    assert.deepEqual(seen[0].params, [2589, [114, 117]]);
    const other = await app.inject({ url: "/v1/items/2589/prices", headers: { origin: "https://evil.example" } });
    assert.equal(other.headers["access-control-allow-origin"], "*");
    const local = await app.inject({ url: "/v1/items/2589/prices", headers: { origin: "http://localhost:5173" } });
    assert.equal(local.headers["access-control-allow-origin"], "*");
});

test("bad input: 400, not cached; unknown routes 404; writes refused", async () => {
    const app = buildApp(fakeDb({}).db, { now: () => NOW });
    for (const url of ["/v1/items/abc/prices", "/v1/items/1/history?house=all", "/v1/items/1/history?house=normal-horde&range=1y",
        "/v1/prices/bulk?house=normal-horde", "/v1/prices/bulk?house=x&items=1"]) {
        const r = await app.inject({ url });
        assert.equal(r.statusCode, 400, url);
        assert.equal(r.headers["cache-control"], "no-store");
    }
    assert.equal((await app.inject({ url: "/v1/admin" })).statusCode, 404);
    assert.equal((await app.inject({ method: "POST", url: "/v1/items/1/prices" })).statusCode, 405);
    assert.equal((await app.inject({ method: "DELETE", url: "/v1/houses" })).statusCode, 405);
});

test("history: columnar arrays, hourly up to 30 days, daily for 90 and all", async () => {
    const { db, seen } = fakeDb({
        hourly: [{ ts: new Date("2026-12-01T05:00:00Z"), min_buyout: "95", market_price: "99", quantity: 9 }, // before the range
            { ts: new Date("2026-12-09T19:00:00Z"), min_buyout: "100", market_price: "110", quantity: 5 },
            { ts: new Date("2026-12-09T20:00:00Z"), min_buyout: null, market_price: null, quantity: 0 }],
        daily: [{ day: "2026-12-08", low: "90", high: "130", avg_market: "105", avg_qty: 7 }],
    });
    const app = buildApp(db, { now: () => NOW });
    const r = await app.inject({ url: "/v1/items/2589/history?house=normal-horde&range=24h" });
    assert.equal(r.statusCode, 200);
    assert.equal(r.headers["cache-control"], "public, max-age=900");
    // The row in effect at the start moves to the range's start (2026-12-08 21:00).
    assert.deepEqual(r.json(), { item: 2589, house: "normal-horde", range: "24h", resolution: "hourly", from: 1796763600,
        t: [1796763600, 1796842800, 1796846400], min: [95, 100, null], market: [99, 110, null], qty: [9, 5, 0] });
    assert.match(seen[0].sql, /ts < \$3 ORDER BY ts DESC LIMIT 1/);
    assert.equal((seen[0].params?.[2] as Date).toISOString(), "2026-12-08T21:00:00.000Z");
    const all = await app.inject({ url: "/v1/items/2589/history?house=normal-horde&range=all" });
    assert.deepEqual(all.json(), { item: 2589, house: "normal-horde", range: "all", resolution: "daily",
        t: [1796688000], min: [90], high: [130], market: [105], qty: [7] });
    const q = await app.inject({ url: "/v1/items/2589/history?house=normal-horde&range=90d&region=eu" });
    assert.equal(q.json().resolution, "daily");
    assert.deepEqual(seen.at(-1)?.params, [1114, 2589, "2026-09-10"]);
});

test("bulk: one house, keyed by item", async () => {
    const { db, seen } = fakeDb({ current: [current(114, 2589, 100, 120)] });
    const r = await buildApp(db, { now: () => NOW }).inject({ url: "/v1/prices/bulk?house=normal-horde&items=2589,2592" });
    assert.equal(r.statusCode, 200);
    assert.equal(r.json().prices["2589"].market, 120);
    assert.equal(r.json().prices["2592"], undefined);
    assert.deepEqual(seen[0].params, [114, [2589, 2592]]);
});

test("health: stale when a listed house hasn't updated in 2 hours; 503 when the database is down", async () => {
    const fresh = new Date(NOW.getTime() - 3600_000);
    const old = new Date(NOW.getTime() - 3 * 3600_000);
    const ok = buildApp(fakeDb({ houses: [
        { id: 114, updated_at: fresh, checked_at: NOW, listed: true },
        { id: 112, updated_at: old, checked_at: NOW, listed: false }, // empty house: doesn't count
    ] }).db, { now: () => NOW });
    const r = await ok.inject({ url: "/v1/health" });
    assert.equal(r.statusCode, 200);
    assert.equal(r.headers["cache-control"], "no-store");
    assert.equal(r.json().stale, false);
    assert.equal(r.json().houses[0].house, "normal-horde");
    const stale = buildApp(fakeDb({ houses: [{ id: 114, updated_at: old, checked_at: NOW, listed: true }] }).db, { now: () => NOW });
    assert.match((await stale.inject({ url: "/v1/health" })).body, /"stale":true/);
    // Another region's trouble: stale overall (the uptime check), and named. "stale" appears once only.
    const eu = await buildApp(fakeDb({ houses: [{ id: 114, updated_at: fresh, checked_at: NOW, listed: true },
        { id: 1114, updated_at: old, checked_at: NOW, listed: true }] }).db, { now: () => NOW }).inject({ url: "/v1/health" });
    assert.deepEqual([eu.json().stale, eu.json().late], [true, ["eu"]]);
    assert.equal(eu.body.split('"stale"').length, 2);
    const down = buildApp(fakeDb({ fail: true }).db, { now: () => NOW });
    const d = await down.inject({ url: "/v1/health" });
    assert.equal(d.statusCode, 503);
    assert.equal(d.json().db, false);
    const p = await down.inject({ url: "/v1/items/1/prices" });
    assert.equal(p.statusCode, 503);
    assert.doesNotMatch(p.body, /connection refused/); // no internals in answers
});

test("houses: one region's, with the regions collected and since when", async () => {
    const first_at = new Date("2026-12-09T00:00:00Z");
    const app = buildApp(fakeDb({ houses: [{ id: 117, updated_at: new Date("2026-12-09T20:23:12Z"), first_at, enabled: true },
        { id: 1117, updated_at: null, first_at: null, enabled: true }] }).db, { now: () => NOW });
    const us = (await app.inject({ url: "/v1/houses" })).json();
    assert.equal(us.houses.length, 12);
    const bw = us.houses.find((h: { house: string }) => h.house === "normal-blackwater");
    assert.deepEqual(bw, { house: "normal-blackwater", region: "us", ruleset: "normal", faction: "Blackwater", confirmed: true,
        house_id: 117, cut: 0.15, updated_at: 1796847792 });
    assert.deepEqual(us.regions, [{ region: "us", enabled: true, since: 1796774400 }, { region: "eu", enabled: true, since: null },
        { region: "kr", enabled: false, since: null }, { region: "tw", enabled: false, since: null }]);
    const tw = (await app.inject({ url: "/v1/houses?region=tw" })).json();
    assert.deepEqual([tw.houses.length, tw.houses[0].house_id, tw.houses[0].updated_at], [6, 110, null]);
    assert.equal((await app.inject({ url: "/v1/houses?region=cn" })).statusCode, 400);
});

test("prices in another region never come from US houses", async () => {
    const { db, seen } = fakeDb({ current: [current(1114, 2589, 100, 120)] });
    const r = await buildApp(db, { now: () => NOW }).inject({ url: "/v1/items/2589/prices?region=eu" });
    const ids = seen[0].params![1] as number[];
    assert.equal(ids.length, 12);
    assert.ok(ids.every((id) => id >= 1000 && id < 2000));
    assert.equal(r.json().prices[0].house, "normal-horde");
});

test("items seen: ids only, last 30 days, every house of the region, cached an hour", async () => {
    const { db, seen } = fakeDb({ current: [{ item_id: 2589 }, { item_id: 2592 }] });
    const app = buildApp(db, { now: () => NOW });
    const r = await app.inject({ url: "/v1/items" });
    assert.equal(r.statusCode, 200);
    assert.equal(r.headers["cache-control"], "public, max-age=3600");
    assert.deepEqual(r.json(), { region: "us", days: 30, items: [2589, 2592] });
    assert.equal((seen[0].params![0] as number[]).length, 12);
    await app.inject({ url: "/v1/items?region=all" });
    assert.equal((seen[1].params![0] as number[]).length, 36);
    assert.deepEqual(seen[0].params![1], new Date("2026-11-09T21:00:00Z"));
    assert.match(seen[0].sql, /DISTINCT item_id/);
    assert.doesNotMatch(seen[0].sql, /min_buyout|market_price/);
});

test("browse: sorted and paged by the server, narrowed to ids; bad input refused", async () => {
    const { db, seen } = fakeDb({ houses: [{ updated_at: new Date("2026-12-09T20:23:12Z") }], current: [
        { item_id: 2589, market_price: "120", min_buyout: "100", quantity: 40, total: "61", change: 0.20004 },
        { item_id: 2592, market_price: "80", min_buyout: "75", quantity: 9, total: "61", change: null }] });
    const app = buildApp(db, { now: () => NOW });
    const r = await app.inject({ url: "/v1/browse?region=eu&house=normal-horde&page=2&items=2589,2592" });
    assert.equal(r.statusCode, 200);
    assert.deepEqual(r.json(), { house: "normal-horde", updated_at: 1796847792, page: 2, per: 50, total: 61, items: [
        { id: 2589, market: 120, min: 100, quantity: 40, change: 0.2 }, { id: 2592, market: 80, min: 75, quantity: 9, change: null }] });
    const q = seen.find((s) => s.sql.includes("price_current"))!;
    assert.deepEqual(q.params, [1114, new Date(NOW.getTime() - 86_400_000), 50, 50, [2589, 2592]]);
    assert.match(q.sql, /ORDER BY c\.quantity DESC NULLS LAST, c\.item_id LIMIT \$3 OFFSET \$4\) c LEFT JOIN/); // the page first, then the look back
    await app.inject({ url: "/v1/browse?house=normal-horde&sort=change&dir=asc" });
    assert.match(seen.at(-1)!.sql + seen.at(-2)!.sql, /ORDER BY c\.change ASC NULLS LAST/);
    for (const bad of ["", "?house=all", "?house=normal-horde&sort=item_id", "?house=normal-horde&sort=constructor", "?house=normal-horde&dir=up",
        "?house=normal-horde&page=0", "?house=normal-horde&per=51", "?house=normal-horde&items=1,x", "?region=kr&house=rp-horde"]) {
        assert.equal((await app.inject({ url: `/v1/browse${bad}` })).statusCode, 400, bad);
    }
    const ids = await app.inject({ url: "/v1/browse/items?house=normal-horde" });
    assert.deepEqual(ids.json(), { house: "normal-horde", items: [2589, 2592] });
});

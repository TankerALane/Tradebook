import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, writeFile, readdir, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { gzipSync } from "node:zlib";
import { ItemListings } from "@tradebook/shared";
import { readDump, addAuction, stamp, stampTime, oldRaw, rawName, newestRaw } from "./dump.js";
import { diff, pgArray, partitionFor, partitionDay, oldPartitions, daysToRoll, type Current } from "./store.js";
import { backupName, oldBackups } from "./backup.js";
import { Blizzard, backoffMs, retryable } from "./blizzard.js";
import { loadConfig, regionList } from "./config.js";
import { Lock } from "./index.js";

test("dump: streamed from a gzipped file into listings", async () => {
    const dir = await mkdtemp(join(tmpdir(), "tb-"));
    try {
        const items = { _links: {}, auctions: [
            { id: 1, item: { id: 2589, context: 0 }, buyout: 300, quantity: 1, time_left: "LONG" },
            { id: 2, item: { id: 2589 }, buyout: 200, quantity: 1 },
            { id: 3, item: { id: 4306 }, bid: 50, quantity: 1 }, // bid only: left out
        ] };
        const comm = { auctions: [{ id: 9, item: { id: 2592 }, unit_price: 45, quantity: 20 }] };
        await writeFile(join(dir, "a.json.gz"), gzipSync(JSON.stringify(items)));
        await writeFile(join(dir, "b.json.gz"), gzipSync(JSON.stringify(comm)));
        const l = new ItemListings();
        assert.equal(await readDump(join(dir, "a.json.gz"), l), 3);
        assert.equal(await readDump(join(dir, "b.json.gz"), l), 1);
        const s = l.summaries();
        assert.deepEqual(s.get(2589), { min: 200, market: 200, quantity: 2, auctions: 2 });
        assert.deepEqual(s.get(2592), { min: 45, market: 45, quantity: 20, auctions: 1 });
        assert.equal(s.has(4306), false);
    } finally {
        await rm(dir, { recursive: true, force: true });
    }
});

test("dump: odd auctions are skipped", () => {
    const l = new ItemListings();
    addAuction(l, {});
    addAuction(l, { item: { id: 5 }, buyout: 100, quantity: 0 });
    addAuction(l, { item: { id: 1.5 }, buyout: 100, quantity: 1 });
    assert.equal(l.size, 0);
    addAuction(l, { item: { id: 5 }, buyout: 100, quantity: 4 }); // a stack: per unit
    assert.equal(l.summaries().get(5)?.min, 25);
});

test("raw files: names, newest, retention keeps the newest of each kind", async () => {
    const t = new Date(Date.UTC(2026, 11, 9, 20, 23, 12));
    assert.equal(stamp(t), "20261209T202312Z");
    assert.equal(rawName("items", t), "items-20261209T202312Z.json.gz");
    assert.equal(stampTime("commodities-20261209T202312Z.json.gz")?.getTime(), t.getTime());
    assert.equal(stampTime("items-download.json.gz"), undefined);
    const names = ["items-20261201T000000Z.json.gz", "items-20261202T000000Z.json.gz", "items-20261209T000000Z.json.gz",
        "commodities-20261201T000000Z.json.gz", "items-download.json.gz"];
    assert.deepEqual(oldRaw(names, new Date(Date.UTC(2026, 11, 10)), 7),
        ["items-20261201T000000Z.json.gz", "items-20261202T000000Z.json.gz"]); // commodities: only one, kept
    const dir = await mkdtemp(join(tmpdir(), "tb-"));
    try {
        for (const n of names) await writeFile(join(dir, n), "");
        assert.equal((await newestRaw(dir, "items"))?.time.toISOString(), "2026-12-09T00:00:00.000Z");
        assert.equal(await newestRaw(join(dir, "none"), "items"), undefined);
        assert.equal((await readdir(dir)).length, 5);
    } finally {
        await rm(dir, { recursive: true, force: true });
    }
});

test("store: only changes become hourly points; items no longer listed get one empty point", () => {
    const prev = new Map<number, Current>([
        [1, { min: 10, market: 12, quantity: 5 }],
        [2, { min: 20, market: 20, quantity: 1 }],
        [3, { min: 30, market: 30, quantity: 2 }],
        [4, { min: 40, market: 40, quantity: 0 }], // already gone
    ]);
    const next = new Map([
        [1, { min: 10, market: 12, quantity: 5, auctions: 3 }], // same (auctions don't count)
        [2, { min: 19, market: 20, quantity: 1, auctions: 1 }], // cheaper
        [5, { min: 50, market: 50, quantity: 1, auctions: 1 }], // new
    ]);
    const d = diff(prev, next);
    assert.deepEqual(d.hourly, [
        { item: 2, min: 19, market: 20, quantity: 1 },
        { item: 3, min: null, market: null, quantity: 0 },
        { item: 5, min: 50, market: 50, quantity: 1 },
    ]);
    assert.deepEqual(d.gone, [3]);
});

test("store: day partitions, retention and rollup days", () => {
    const p = partitionFor(new Date(Date.UTC(2026, 11, 31, 23, 59)));
    assert.deepEqual(p, { name: "price_hourly_20261231", from: "2026-12-31", to: "2027-01-01" });
    assert.equal(partitionDay("price_hourly_20261231")?.toISOString(), "2026-12-31T00:00:00.000Z");
    assert.equal(partitionDay("price_hourly"), undefined);
    const now = new Date(Date.UTC(2026, 11, 10, 9));
    const names = ["price_hourly_20260910", "price_hourly_20260911", "price_hourly_20260912", "price_hourly_20261209",
        "price_hourly_20261210", "price_hourly_20261211"];
    // Nothing may pass 90 days before the next night: days that began more than 89 days ago go.
    assert.deepEqual(oldPartitions(names, now, 90), ["price_hourly_20260910", "price_hourly_20260911", "price_hourly_20260912"]);
    assert.deepEqual(oldPartitions(names, new Date(Date.UTC(2026, 11, 9, 23)), 90), ["price_hourly_20260910", "price_hourly_20260911"]);
    assert.equal(partitionFor(now, "sales_hourly").name, "sales_hourly_20261210");
    assert.equal(partitionDay("sales_hourly_20261210")?.toISOString(), "2026-12-10T00:00:00.000Z");
    assert.deepEqual(daysToRoll(names, new Set(["2026-09-10", "2026-09-11"]), now), ["2026-09-12", "2026-12-09"]);
});

test("backups: names and keeping the newest 14 (or 7, the default)", () => {
    assert.equal(backupName(new Date(Date.UTC(2026, 11, 9, 9))), "tradebook-20261209.dump");
    const names = Array.from({ length: 16 }, (_, i) => `tradebook-202612${String(i + 1).padStart(2, "0")}.dump`);
    names.push("notes.txt", "tradebook-20261220.dump.part");
    assert.deepEqual(oldBackups(names, 14), ["tradebook-20261201.dump", "tradebook-20261202.dump"]);
});

test("blizzard: backoff, retries, If-Modified-Since, 304, a 200 written gzipped", async () => {
    assert.equal(backoffMs(1, 0), 2000);
    assert.equal(backoffMs(10, 0), 60_000);
    assert.equal(backoffMs(1, 1), 3000);
    assert.equal(backoffMs(1, 0, 30), 30_000);
    assert.equal(retryable(429), true);
    assert.equal(retryable(503), true);
    assert.equal(retryable(404), false);
    const calls: { url: string; ims?: string }[] = [];
    let n = 0;
    const fake = (async (url: string | URL | Request, init?: RequestInit) => {
        const u = String(url);
        if (u.includes("oauth")) return new Response(JSON.stringify({ access_token: "tok", expires_in: 86399 }));
        const headers = (init?.headers ?? {}) as Record<string, string>;
        calls.push({ url: u, ims: headers["If-Modified-Since"] });
        n++;
        if (n === 1) return new Response("slow down", { status: 429 });
        if (headers["If-Modified-Since"]) return new Response(null, { status: 304, headers: { "Last-Modified": "Wed, 09 Dec 2026 20:23:12 GMT" } });
        return new Response(JSON.stringify({ auctions: [{ item: { id: 7 }, unit_price: 3, quantity: 2 }] }),
            { status: 200, headers: { "Last-Modified": "Wed, 09 Dec 2026 20:23:12 GMT" } });
    }) as typeof fetch;
    const waits: number[] = [];
    const api = new Blizzard("id", "secret", "us", fake, async (ms) => { waits.push(ms); });
    const dir = await mkdtemp(join(tmpdir(), "tb-"));
    try {
        const file = join(dir, "x.json.gz");
        const r = await api.dump(2, 114, "/commodities", undefined, file);
        assert.equal(r.status, 200);
        assert.equal(r.lastModified?.toISOString(), "2026-12-09T20:23:12.000Z");
        assert.equal(waits.length, 1); // the 429 was retried once
        assert.match(calls[0].url, /\/data\/wow\/ruleset\/2\/auctions\/114\/commodities\?namespace=dynamic-forever-us/);
        const l = new ItemListings();
        await readDump(file, l);
        assert.deepEqual(l.summaries().get(7), { min: 3, market: 3, quantity: 2, auctions: 1 });
        const r2 = await api.dump(2, 114, "", r.lastModified, join(dir, "y.json.gz"));
        assert.equal(r2.status, 304);
        assert.equal(calls.at(-1)?.ims, "Wed, 09 Dec 2026 20:23:12 GMT");
        assert.deepEqual((await readdir(dir)).sort(), ["x.json.gz"]); // nothing written on 304
    } finally {
        await rm(dir, { recursive: true, force: true });
    }
});

test("config: required settings and defaults", () => {
    assert.throws(() => loadConfig({}), /DATABASE_URL/);
    const c = loadConfig({ DATABASE_URL: "postgres://x", BLIZZARD_CLIENT_ID: "a", BLIZZARD_CLIENT_SECRET: "b" });
    assert.equal(c.pollMinutes, 10);
    assert.equal(c.hourlyDays, 30); // Blizzard's terms
    assert.equal(c.dailyDays, 90);
    assert.equal(c.salesHourlyDays, 14);
    assert.equal(c.fairPercent, 10);
    assert.equal(c.backupKeep, 7);
    assert.deepEqual(c.regions, ["us"]); // no REGIONS: as before
    assert.deepEqual(regionList("us, EU,kr,tw,eu"), ["us", "eu", "kr", "tw"]);
    assert.throws(() => regionList("us,xx"), /unknown region/);
    assert.throws(() => regionList(","), /at least one/);
    assert.throws(() => loadConfig({ DATABASE_URL: "x", BLIZZARD_CLIENT_ID: "a", BLIZZARD_CLIENT_SECRET: "b", POLL_MINUTES: "x" }));
});

test("store: arrays as text", () => {
    assert.equal(pgArray([1, 250000000000]), "{1,250000000000}");
    assert.equal(pgArray([]), "{}");
});

test("lock: one at a time, and a failure doesn't stop the next", async () => {
    const lock = new Lock();
    const seen: string[] = [];
    const work = (name: string, fail = false) => lock.run(async () => {
        seen.push(`${name}+`);
        await new Promise((r) => setTimeout(r, 5));
        seen.push(`${name}-`);
        if (fail) throw new Error(name);
    });
    const a = work("a", true), b = work("b");
    await assert.rejects(a, /a/);
    await b;
    assert.deepEqual(seen, ["a+", "a-", "b+", "b-"]);
});

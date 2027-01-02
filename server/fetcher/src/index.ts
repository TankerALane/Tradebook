// tradebook-fetcher: every POLL_MINUTES, asks Blizzard for each house's item and commodity dumps
// (If-Modified-Since), and takes each new update in once: min price, market price, quantity and
// listings per item into price_current / price_hourly, the listings at each price into price_steps, and
// what was probably posted and sold since the last update into sales_hourly (sales.ts). Each region runs
// on its own: one that fails or hangs doesn't hold up the others. Nightly: daily rollups, retention,
// raw dump cleanup, pg_dump backup. Never crash-loops: errors are logged and the next round tries again.
import { rename, writeFile } from "node:fs/promises";
import { join } from "node:path";
import pg from "pg";
import { HOUSES, RULESET_URL_ID, ItemListings, houseKey, type House, type Region } from "@tradebook/shared";
import { loadConfig, type Config } from "./config.js";
import { log, errorText } from "./log.js";
import { Blizzard, sleep } from "./blizzard.js";
import { SCHEMA } from "./schema.js";
import { houseDir, ensureDir, newestRaw, rawName, readDump, pruneRaw, type Kind } from "./dump.js";
import { loadState, saveState, type Listing, type Snapshot } from "./listings.js";
import { compare } from "./sales.js";
import { writeUpdate, writeSales, ensurePartition, partitions, partitionDay, partitionFor, oldPartitions, rollupDay, rollupSales,
    sortPartition, daysToRoll, type DayTable } from "./store.js";
import { runBackup } from "./backup.js";

const KINDS: { kind: Kind; path: "" | "/commodities" }[] = [
    { kind: "items", path: "" },
    { kind: "commodities", path: "/commodities" },
];
// A house's two dumps come out together. Further apart than this, one of them is still the last
// update's: prices are taken in as before, the sales estimates wait for the pair.
const PAIR_S = 15 * 60;
const DAY_TABLES: readonly DayTable[] = ["price_hourly", "sales_hourly"];

// One at a time: the big dumps are read by one region at once, so memory stays the same with four.
export class Lock {
    private tail: Promise<unknown> = Promise.resolve();

    run<T>(work: () => Promise<T>): Promise<T> {
        const out = this.tail.then(work);
        this.tail = out.catch(() => undefined);
        return out;
    }
}

async function fetchLog(pool: pg.Pool, row: { house: number; kind: string; status?: number; lastModified?: Date;
    rows?: number; ms?: number; error?: string }): Promise<void> {
    await pool.query(
        `INSERT INTO fetch_log (house_id, kind, status, last_modified, rows_written, duration_ms, error)
         VALUES ($1, $2, $3, $4, $5, $6, $7)`,
        [row.house, row.kind, row.status ?? null, row.lastModified ?? null, row.rows ?? null, row.ms ?? null,
            row.error ?? null]).catch((e) => log("fetch_log_failed", { error: errorText(e) }));
}

// One house: both dumps, then (when either is new) one update from the two together.
export async function processHouse(cfg: Config, pool: pg.Pool, api: Blizzard, h: House, lock = new Lock()): Promise<void> {
    const dir = houseDir(cfg.rawDir, h.region, h.blizzardId);
    await ensureDir(dir);
    const files: Partial<Record<Kind, { file: string; time: Date }>> = {};
    let changed = false;
    let failed = false;
    for (const { kind, path } of KINDS) {
        const had = await newestRaw(dir, kind);
        const started = Date.now();
        const tmpName = `${dir}/${kind}-download.json.gz`;
        try {
            const r = await api.dump(RULESET_URL_ID, h.blizzardId, path, had?.time, tmpName);
            if (r.status === 200 && r.lastModified) {
                const file = `${dir}/${rawName(kind, r.lastModified)}`;
                await rename(tmpName, file);
                files[kind] = { file, time: r.lastModified };
                changed = true;
            } else if (r.status === 304 && had) {
                files[kind] = had;
            } else {
                failed = true;
            }
            await fetchLog(pool, { house: h.id, kind, status: r.status, lastModified: r.lastModified, ms: Date.now() - started });
        } catch (e) {
            failed = true;
            await fetchLog(pool, { house: h.id, kind, ms: Date.now() - started, error: errorText(e) });
            log("fetch_error", { house: h.id, kind, error: errorText(e) });
        }
    }
    const now = new Date();
    if (!changed) {
        if (!failed) await pool.query("UPDATE houses SET checked_at = $2 WHERE id = $1", [h.id, now]);
        return;
    }
    if (failed || !files.items || !files.commodities) return; // never write half an update
    const at = new Date(Math.max(files.items.time.getTime(), files.commodities.time.getTime()));
    const last = await pool.query<{ updated_at: Date | null }>("SELECT updated_at FROM houses WHERE id = $1", [h.id]);
    if (last.rows[0]?.updated_at && last.rows[0].updated_at.getTime() >= at.getTime()) return; // taken in already
    const { items, commodities } = files;
    await lock.run(() => takeIn(cfg, pool, h, dir, items, commodities, at, now));
    await pruneRaw(dir, now, cfg.rawDays);
}

interface DumpFile {
    file: string;
    time: Date;
}

async function takeIn(cfg: Config, pool: pg.Pool, h: House, dir: string, items: DumpFile, commodities: DumpFile, at: Date,
    now: Date): Promise<void> {
    const started = Date.now();
    const listings = new ItemListings();
    const rows: Listing[] = [];
    const auctions = (await readDump(items.file, listings, rows)) + (await readDump(commodities.file, listings, rows, true));
    const db = await pool.connect();
    try {
        if (auctions === 0) {
            const had = await db.query<{ n: string }>("SELECT count(*) AS n FROM price_current WHERE house_id = $1 AND quantity > 0", [h.id]);
            if (Number(had.rows[0].n) > 0) { // an empty answer for a house with listings: not a real update
                await fetchLog(pool, { house: h.id, kind: "update", lastModified: at, error: "empty dump, skipped" });
                log("empty_dump", { house: h.id, region: h.region, key: houseKey(h) });
                return;
            }
        }
        const summaries = listings.summaries();
        const hourly = await writeUpdate(db, h.id, at, summaries, now, listings.steps());
        const ms = Date.now() - started;
        await fetchLog(pool, { house: h.id, kind: "update", status: 200, lastModified: at, rows: hourly, ms });
        log("house_updated", { house: h.id, region: h.region, key: houseKey(h), auctions, items: summaries.size, hourlyRows: hourly, ms,
            rssMb: Math.round(process.memoryUsage().rss / 1048576) });
        // Prices are in. A failure from here on costs one hour of estimates, never prices.
        if (Math.abs(items.time.getTime() - commodities.time.getTime()) <= PAIR_S * 1000) {
            await estimateSales(cfg, db, h, join(dir, "state.bin.gz"), rows, at, summaries)
                .catch((e) => log("sales_error", { house: h.id, region: h.region, error: errorText(e) }));
        }
    } finally {
        db.release();
    }
}

async function estimateSales(cfg: Config, db: pg.PoolClient, h: House, file: string, rows: Listing[], at: Date,
    summaries: ReadonlyMap<number, { market: number }>): Promise<void> {
    const started = Date.now();
    const atS = Math.floor(at.getTime() / 1000);
    let prev: Snapshot | undefined = await loadState(file);
    // The state must be the one the database has reached (not one from before a crash or a restore).
    const reached = (await db.query<{ sales_at: Date | null }>("SELECT sales_at FROM houses WHERE id = $1", [h.id])).rows[0]?.sales_at;
    if (prev && (!reached || Math.floor(reached.getTime() / 1000) !== prev.at || prev.at >= atS)) prev = undefined;
    const before = new ItemListings();
    for (const l of prev?.listings ?? []) before.add(l.item, l.unit, l.qty);
    const c = compare(prev, rows, atS, before.summaries(), summaries, cfg);
    await writeSales(db, h.id, at, c);
    await saveState(file, c.state);
    let sold = 0, posted = 0, unclear = 0;
    for (const t of c.items.values()) {
        sold += t.sold;
        posted += t.posted;
        unclear += t.unclear;
    }
    log("sales_estimated", { house: h.id, region: h.region, key: houseKey(h), ok: c.ok, reason: c.reason, gapS: c.gap, items: c.items.size,
        posted, sold, unclear, ms: Date.now() - started });
}

// The tables, and the houses of the regions collected (houses.enabled: what the API and the website go by).
// A database from before regions is backed up first (beforeRegions).
export async function migrate(pool: pg.Pool, regions: readonly Region[], beforeRegions?: () => Promise<void>): Promise<void> {
    const old = await pool.query(
        `SELECT 1 FROM pg_class c WHERE c.oid = to_regclass('houses')
         AND NOT EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attname = 'blizzard_id')`);
    if (old.rowCount && beforeRegions) await beforeRegions();
    for (const sql of SCHEMA) await pool.query(sql);
    const on = HOUSES.filter((h) => regions.includes(h.region));
    for (const h of on) {
        await pool.query(
            `INSERT INTO houses (id, blizzard_id, region, ruleset, faction, confirmed, ruleset_id, enabled)
             VALUES ($1, $2, $3, $4, $5, $6, $7, true)
             ON CONFLICT (id) DO UPDATE SET blizzard_id = EXCLUDED.blizzard_id, region = EXCLUDED.region, ruleset = EXCLUDED.ruleset,
                faction = EXCLUDED.faction, confirmed = EXCLUDED.confirmed, ruleset_id = EXCLUDED.ruleset_id, enabled = true`,
            [h.id, h.blizzardId, h.region, h.ruleset, h.faction, h.confirmed, RULESET_URL_ID]);
    }
    await pool.query("UPDATE houses SET enabled = false WHERE enabled AND NOT (id = ANY($1::int[]))", [on.map((h) => h.id)]);
    const db = await pool.connect();
    try {
        await nextPartitions(db, new Date());
    } finally {
        db.release();
    }
}

async function nextPartitions(db: pg.PoolClient, now: Date): Promise<void> {
    for (const table of DAY_TABLES) {
        for (let d = 0; d <= 2; d++) await ensurePartition(db, new Date(now.getTime() + d * 86_400_000), table);
    }
}

async function days(db: pg.PoolClient, sql: string): Promise<Set<string>> {
    return new Set((await db.query<{ day: string }>(sql)).rows.map((r) => r.day));
}

export async function nightly(cfg: Config, pool: pg.Pool, now: Date): Promise<void> {
    const db = await pool.connect();
    try {
        await nextPartitions(db, now);
        for (const [table, done, keep, roll] of [
            ["price_hourly", "rollup_done", cfg.hourlyDays, rollupDay],
            ["sales_hourly", "sales_rollup_done", cfg.salesHourlyDays, rollupSales],
        ] as const) {
            const names = await partitions(db, table);
            const rolled = await days(db, `SELECT to_char(day, 'YYYY-MM-DD') AS day FROM ${done}`);
            for (const day of daysToRoll(names, rolled, now)) {
                const rows = await roll(db, day);
                log("rollup", { table, day, rows });
            }
            const old = new Set(oldPartitions(names, now, keep));
            for (const name of old) {
                await db.query(`DROP TABLE IF EXISTS ${name}`);
                log("partition_dropped", { name });
            }
            const sorted = await days(db, `SELECT to_char(day, 'YYYY-MM-DD') AS day FROM ${done} WHERE sorted`);
            const today = partitionFor(now).from;
            for (const name of names.filter((n) => !old.has(n)).sort()) {
                const day = partitionDay(name)?.toISOString().slice(0, 10);
                if (!day || day >= today || sorted.has(day)) continue;
                const t = Date.now();
                await sortPartition(db, name);
                await db.query(`UPDATE ${done} SET sorted = true WHERE day = $1`, [day]);
                log("partition_sorted", { name, ms: Date.now() - t });
            }
        }
        for (const table of ["price_daily", "sales_daily"]) {
            await db.query(`DELETE FROM ${table} WHERE day < $1::date - $2::int`, [now.toISOString().slice(0, 10), cfg.dailyDays]);
        }
        await db.query("DELETE FROM sales_runs WHERE ts < now() - make_interval(days => $1)", [cfg.dailyDays]);
        // Last seen prices of items nobody has listed for as long as hourly prices are kept.
        await db.query("DELETE FROM price_current WHERE quantity = 0 AND seen_at < now() - make_interval(days => $1)", [cfg.hourlyDays]);
        await db.query("DELETE FROM fetch_log WHERE at < now() - interval '30 days'");
    } finally {
        db.release();
    }
    const file = await runBackup(cfg.databaseUrl, cfg.backupDir, now, cfg.backupKeep);
    log("backup", { file });
}

// One region, forever: its own API session, its own rounds.
async function regionLoop(cfg: Config, pool: pg.Pool, region: Region, lock: Lock): Promise<void> {
    const api = new Blizzard(cfg.clientId, cfg.clientSecret, region);
    const houses = HOUSES.filter((h) => h.region === region);
    await sleep(cfg.regions.indexOf(region) * 20_000); // spread the requests out
    for (;;) {
        const round = Date.now();
        for (const h of houses) {
            try {
                await processHouse(cfg, pool, api, h, lock);
            } catch (e) {
                log("house_error", { house: h.id, region, error: errorText(e) });
            }
            // The container's healthcheck looks at this file's age (fetcher/Dockerfile).
            await writeFile(cfg.heartbeatFile, new Date().toISOString()).catch(() => undefined);
        }
        await sleep(Math.max(5000, cfg.pollMinutes * 60_000 - (Date.now() - round)));
    }
}

async function nightlyLoop(cfg: Config, pool: pg.Pool): Promise<void> {
    let done = "";
    for (;;) {
        const now = new Date();
        const today = now.toISOString().slice(0, 10);
        if (now.getUTCHours() >= cfg.nightlyHourUtc && done !== today) {
            try {
                await nightly(cfg, pool, now);
                done = today;
            } catch (e) {
                log("nightly_error", { error: errorText(e) }); // tried again in 10 minutes
            }
        }
        await sleep(10 * 60_000);
    }
}

export async function main(): Promise<void> {
    const cfg = loadConfig();
    const pool = new pg.Pool({ connectionString: cfg.databaseUrl, max: 6 });
    pool.on("error", (e) => log("db_pool_error", { error: errorText(e) }));
    const beforeRegions = async (): Promise<void> => {
        log("backup", { file: await runBackup(cfg.databaseUrl, cfg.backupDir, new Date(), cfg.backupKeep, "before-regions") });
    };
    // Wait for the database (it may still be starting).
    for (let attempt = 1; ; attempt++) {
        try {
            await pool.query("SELECT 1");
            await migrate(pool, cfg.regions, beforeRegions);
            break;
        } catch (e) {
            log("db_not_ready", { attempt, error: errorText(e) });
            await sleep(Math.min(60_000, 2000 * attempt));
        }
    }
    log("started", { regions: cfg.regions, houses: HOUSES.filter((h) => cfg.regions.includes(h.region)).length,
        pollMinutes: cfg.pollMinutes });
    const lock = new Lock();
    await Promise.all([...cfg.regions.map((r) => regionLoop(cfg, pool, r, lock)), nightlyLoop(cfg, pool)]);
}

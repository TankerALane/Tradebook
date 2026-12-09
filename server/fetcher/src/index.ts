// tradebook-fetcher: every POLL_MINUTES, asks Blizzard for each house's item and commodity dumps
// (If-Modified-Since), and takes each new update in once: min price, market price, quantity and
// listings per item into price_current / price_hourly. Nightly: daily rollup, 90-day retention,
// raw dump cleanup, pg_dump backup. Never crash-loops: errors are logged and the next round tries again.
import { rename, writeFile } from "node:fs/promises";
import pg from "pg";
import { HOUSES, RULESET_URL_ID, ItemListings, houseKey, type House } from "@tradebook/shared";
import { loadConfig, type Config } from "./config.js";
import { log, errorText } from "./log.js";
import { Blizzard, sleep } from "./blizzard.js";
import { SCHEMA } from "./schema.js";
import { houseDir, ensureDir, newestRaw, rawName, readDump, pruneRaw, type Kind } from "./dump.js";
import { writeUpdate, ensurePartition, partitions, oldPartitions, rollupDay, daysToRoll } from "./store.js";
import { runBackup } from "./backup.js";

const KINDS: { kind: Kind; path: "" | "/commodities" }[] = [
    { kind: "items", path: "" },
    { kind: "commodities", path: "/commodities" },
];

async function fetchLog(pool: pg.Pool, row: { house: number; kind: string; status?: number; lastModified?: Date;
    rows?: number; ms?: number; error?: string }): Promise<void> {
    await pool.query(
        `INSERT INTO fetch_log (house_id, kind, status, last_modified, rows_written, duration_ms, error)
         VALUES ($1, $2, $3, $4, $5, $6, $7)`,
        [row.house, row.kind, row.status ?? null, row.lastModified ?? null, row.rows ?? null, row.ms ?? null,
            row.error ?? null]).catch((e) => log("fetch_log_failed", { error: errorText(e) }));
}

// One house: both dumps, then (when either is new) one update from the two together.
export async function processHouse(cfg: Config, pool: pg.Pool, api: Blizzard, h: House): Promise<void> {
    const dir = houseDir(cfg.rawDir, cfg.region, h.id);
    await ensureDir(dir);
    const files: Partial<Record<Kind, { file: string; time: Date }>> = {};
    let changed = false;
    let failed = false;
    for (const { kind, path } of KINDS) {
        const had = await newestRaw(dir, kind);
        const started = Date.now();
        const tmpName = `${dir}/${kind}-download.json.gz`;
        try {
            const r = await api.dump(RULESET_URL_ID, h.id, path, had?.time, tmpName);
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
    const started = Date.now();
    const listings = new ItemListings();
    const auctions = (await readDump(files.items.file, listings)) + (await readDump(files.commodities.file, listings));
    const summaries = listings.summaries();
    const db = await pool.connect();
    try {
        const rows = await writeUpdate(db, h.id, at, summaries, now);
        const ms = Date.now() - started;
        await fetchLog(pool, { house: h.id, kind: "update", status: 200, lastModified: at, rows, ms });
        log("house_updated", { house: h.id, key: houseKey(h), auctions, items: summaries.size, hourlyRows: rows, ms,
            rssMb: Math.round(process.memoryUsage().rss / 1048576) });
    } finally {
        db.release();
    }
    await pruneRaw(dir, now, cfg.rawDays);
}

export async function migrate(pool: pg.Pool): Promise<void> {
    for (const sql of SCHEMA) await pool.query(sql);
    for (const h of HOUSES.filter((x) => x.region === "us")) {
        await pool.query(
            `INSERT INTO houses (id, region, ruleset, faction, confirmed, ruleset_id) VALUES ($1, $2, $3, $4, $5, $6)
             ON CONFLICT (id) DO UPDATE SET region = EXCLUDED.region, ruleset = EXCLUDED.ruleset,
                faction = EXCLUDED.faction, confirmed = EXCLUDED.confirmed, ruleset_id = EXCLUDED.ruleset_id`,
            [h.id, h.region, h.ruleset, h.faction, h.confirmed, RULESET_URL_ID]);
    }
    const db = await pool.connect();
    try {
        const now = new Date();
        for (let d = 0; d <= 2; d++) await ensurePartition(db, new Date(now.getTime() + d * 86_400_000));
    } finally {
        db.release();
    }
}

export async function nightly(cfg: Config, pool: pg.Pool, now: Date): Promise<void> {
    const db = await pool.connect();
    try {
        for (let d = 0; d <= 2; d++) await ensurePartition(db, new Date(now.getTime() + d * 86_400_000));
        const names = await partitions(db);
        const done = new Set((await db.query<{ day: string }>("SELECT to_char(day, 'YYYY-MM-DD') AS day FROM rollup_done"))
            .rows.map((r) => r.day));
        for (const day of daysToRoll(names, done, now)) {
            const rows = await rollupDay(db, day);
            log("rollup", { day, rows });
        }
        for (const name of oldPartitions(names, now, cfg.hourlyDays)) {
            await db.query(`DROP TABLE IF EXISTS ${name}`);
            log("partition_dropped", { name });
        }
        await db.query("DELETE FROM fetch_log WHERE at < now() - interval '30 days'");
    } finally {
        db.release();
    }
    const file = await runBackup(cfg.databaseUrl, cfg.backupDir, now, cfg.backupKeep);
    log("backup", { file });
}

export async function main(): Promise<void> {
    const cfg = loadConfig();
    const pool = new pg.Pool({ connectionString: cfg.databaseUrl, max: 4 });
    pool.on("error", (e) => log("db_pool_error", { error: errorText(e) }));
    const api = new Blizzard(cfg.clientId, cfg.clientSecret, cfg.region);
    // Wait for the database (it may still be starting).
    for (let attempt = 1; ; attempt++) {
        try {
            await migrate(pool);
            break;
        } catch (e) {
            log("db_not_ready", { attempt, error: errorText(e) });
            await sleep(Math.min(60_000, 2000 * attempt));
        }
    }
    log("started", { houses: HOUSES.length, pollMinutes: cfg.pollMinutes, region: cfg.region });
    let nightlyDone = "";
    for (;;) {
        const round = Date.now();
        // The container's healthcheck looks at this file's age (fetcher/Dockerfile).
        await writeFile(cfg.heartbeatFile, new Date().toISOString()).catch(() => undefined);
        for (const h of HOUSES.filter((x) => x.region === cfg.region)) {
            try {
                await processHouse(cfg, pool, api, h);
            } catch (e) {
                log("house_error", { house: h.id, error: errorText(e) });
            }
        }
        const now = new Date();
        const today = now.toISOString().slice(0, 10);
        if (now.getUTCHours() >= cfg.nightlyHourUtc && nightlyDone !== today) {
            try {
                await nightly(cfg, pool, now);
                nightlyDone = today;
            } catch (e) {
                log("nightly_error", { error: errorText(e) }); // tried again next round
            }
        }
        await sleep(Math.max(5000, cfg.pollMinutes * 60_000 - (Date.now() - round)));
    }
}

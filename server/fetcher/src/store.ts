// Writing one house's update: price_current always, price_hourly only where min, market or
// quantity changed (and once, with nulls and 0, when an item stops being listed).
import type { PoolClient } from "pg";
import type { Step, Summary } from "@tradebook/shared";
import type { Comparison, Tally } from "./sales.js";

export interface Current {
    min: number;
    market: number;
    quantity: number;
}

export interface HourlyRow {
    item: number;
    min: number | null;
    market: number | null;
    quantity: number;
}

export interface Changes {
    hourly: HourlyRow[];
    gone: number[]; // listed before, not now
}

// PURE. What changed between the house's current prices and a new update.
export function diff(prev: ReadonlyMap<number, Current>, next: ReadonlyMap<number, Summary>): Changes {
    const hourly: HourlyRow[] = [];
    for (const [item, s] of next) {
        const p = prev.get(item);
        if (!p || p.min !== s.min || p.market !== s.market || p.quantity !== s.quantity) {
            hourly.push({ item, min: s.min, market: s.market, quantity: s.quantity });
        }
    }
    const gone: number[] = [];
    for (const [item, p] of prev) {
        if (p.quantity > 0 && !next.has(item)) {
            gone.push(item);
            hourly.push({ item, min: null, market: null, quantity: 0 });
        }
    }
    gone.sort((a, b) => a - b);
    hourly.sort((a, b) => a.item - b.item);
    return { hourly, gone };
}

// The tables split by day (UTC).
export type DayTable = "price_hourly" | "sales_hourly";

// PURE. The day partition of a table a time belongs to: name, start, end.
export function partitionFor(t: Date, table: DayTable = "price_hourly"): { name: string; from: string; to: string } {
    const from = new Date(Date.UTC(t.getUTCFullYear(), t.getUTCMonth(), t.getUTCDate()));
    const to = new Date(from.getTime() + 86_400_000);
    const day = from.toISOString().slice(0, 10);
    return { name: `${table}_${day.replace(/-/g, "")}`, from: day, to: to.toISOString().slice(0, 10) };
}

// PURE. The day back from a partition's name, or undefined.
export function partitionDay(name: string): Date | undefined {
    const m = name.match(/^(?:price|sales)_hourly_(\d{4})(\d{2})(\d{2})$/);
    return m ? new Date(Date.UTC(+m[1], +m[2] - 1, +m[3])) : undefined;
}

// PURE. Partitions to drop so that nothing gets older than `days` days before the next nightly run:
// those with any hour older than days - 1 days now.
export function oldPartitions(names: string[], now: Date, days: number): string[] {
    const cutoff = now.getTime() - (days - 1) * 86_400_000;
    return names.filter((n) => {
        const d = partitionDay(n);
        return d !== undefined && d.getTime() < cutoff;
    }).sort();
}

export async function ensurePartition(db: PoolClient, t: Date, table: DayTable = "price_hourly"): Promise<void> {
    const p = partitionFor(t, table);
    await db.query(`CREATE TABLE IF NOT EXISTS ${p.name} PARTITION OF ${table} FOR VALUES FROM ('${p.from}') TO ('${p.to}')`);
}

export async function partitions(db: PoolClient, table: DayTable = "price_hourly"): Promise<string[]> {
    const r = await db.query<{ relname: string }>(
        `SELECT c.relname FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid
         JOIN pg_class p ON p.oid = i.inhparent WHERE p.relname = $1`, [table]);
    return r.rows.map((x) => x.relname);
}

export async function loadCurrent(db: PoolClient, houseId: number): Promise<Map<number, Current>> {
    const r = await db.query<{ item_id: number; min_buyout: string; market_price: string; quantity: number }>(
        "SELECT item_id, min_buyout, market_price, quantity FROM price_current WHERE house_id = $1", [houseId]);
    const out = new Map<number, Current>();
    for (const x of r.rows) out.set(x.item_id, { min: Number(x.min_buyout), market: Number(x.market_price), quantity: x.quantity });
    return out;
}

// PURE. An array as Postgres text ("{1,2}"): lets one parameter hold arrays of different lengths.
export function pgArray(v: readonly number[]): string {
    return `{${v.join(",")}}`;
}

// What's listed at each price, replacing the house's last dump. Rows that didn't change aren't touched.
async function writeSteps(db: PoolClient, houseId: number, steps: ReadonlyMap<number, readonly Step[]>): Promise<void> {
    const items = [...steps.keys()];
    const units = items.map((i) => pgArray(steps.get(i)!.map((s) => s.unit)));
    const qtys = items.map((i) => pgArray(steps.get(i)!.map((s) => s.qty)));
    await db.query("DELETE FROM price_steps WHERE house_id = $1 AND NOT (item_id = ANY($2::int[]))", [houseId, items]);
    await db.query(
        `INSERT INTO price_steps AS p (house_id, item_id, units, qtys)
         SELECT $1, t.item, t.units::bigint[], t.qtys::int[] FROM unnest($2::int[], $3::text[], $4::text[]) AS t(item, units, qtys)
         ON CONFLICT (house_id, item_id) DO UPDATE SET units = EXCLUDED.units, qtys = EXCLUDED.qtys
         WHERE p.units <> EXCLUDED.units OR p.qtys <> EXCLUDED.qtys`, [houseId, items, units, qtys]);
}

const SALES_COLUMNS: readonly [string, (t: Tally) => number][] = [
    ["posted", (t) => t.posted], ["posted_fair", (t) => t.postedFair], ["relisted", (t) => t.relisted], ["sold", (t) => t.sold],
    ["sold_doubt", (t) => t.soldDoubt], ["cancelled", (t) => t.cancelled], ["unclear", (t) => t.unclear],
    ["fair_sold", (t) => t.fairSold], ["fair_doubt", (t) => t.fairDoubt], ["fair_unclear", (t) => t.fairUnclear],
    ["sales", (t) => t.sales],
];
const SALES_NAMES = SALES_COLUMNS.map(([n]) => n);

// One comparison's estimates in one transaction (houses.sales_at says how far they've come).
export async function writeSales(db: PoolClient, houseId: number, at: Date, c: Comparison): Promise<void> {
    await db.query("BEGIN");
    try {
        await ensurePartition(db, at, "sales_hourly");
        const rows = [...c.items];
        if (rows.length > 0) {
            const ints = SALES_COLUMNS.map((_, i) => `$${i + 6}::int[]`).join(", ");
            await db.query(
                `INSERT INTO sales_hourly (house_id, item_id, ts, sold_prices, sold_units, ${SALES_NAMES.join(", ")})
                 SELECT $1, t.item, $2, t.prices::bigint[], t.units::int[], ${SALES_NAMES.map((n) => `t.${n}`).join(", ")}
                 FROM unnest($3::int[], $4::text[], $5::text[], ${ints}) AS t(item, prices, units, ${SALES_NAMES.join(", ")})
                 ON CONFLICT DO NOTHING`,
                [houseId, at, rows.map(([item]) => item),
                    rows.map(([, t]) => (t.prices.size ? pgArray([...t.prices.keys()]) : null)),
                    rows.map(([, t]) => (t.prices.size ? pgArray([...t.prices.values()]) : null)),
                    ...SALES_COLUMNS.map(([, get]) => rows.map(([, t]) => get(t)))]);
        }
        await db.query(`INSERT INTO sales_runs (house_id, ts, gap_s, ok, reason) VALUES ($1, $2, $3, $4, $5) ON CONFLICT DO NOTHING`,
            [houseId, at, Math.round(c.gap), c.ok, c.reason ?? null]);
        await db.query("UPDATE houses SET sales_at = $2 WHERE id = $1", [houseId, new Date(c.state.at * 1000)]);
        await db.query("COMMIT");
    } catch (e) {
        await db.query("ROLLBACK");
        throw e;
    }
}

// One house's update in one transaction. Returns the number of hourly rows written.
export async function writeUpdate(db: PoolClient, houseId: number, at: Date, next: ReadonlyMap<number, Summary>,
    checkedAt: Date, steps?: ReadonlyMap<number, readonly Step[]>): Promise<number> {
    await db.query("BEGIN");
    try {
        await ensurePartition(db, at);
        const prev = await loadCurrent(db, houseId);
        const { hourly, gone } = diff(prev, next);
        if (hourly.length > 0) {
            await db.query(
                `INSERT INTO price_hourly (house_id, item_id, ts, min_buyout, market_price, quantity)
                 SELECT $1, t.item, $2, t.min, t.market, t.qty
                 FROM unnest($3::int[], $4::bigint[], $5::bigint[], $6::int[]) AS t(item, min, market, qty)
                 ON CONFLICT DO NOTHING`,
                [houseId, at, hourly.map((h) => h.item), hourly.map((h) => h.min), hourly.map((h) => h.market),
                    hourly.map((h) => h.quantity)]);
        }
        const ids: number[] = [], mins: number[] = [], markets: number[] = [], qtys: number[] = [], auctions: number[] = [];
        for (const [id, s] of next) {
            ids.push(id);
            mins.push(s.min);
            markets.push(s.market);
            qtys.push(s.quantity);
            auctions.push(s.auctions);
        }
        if (ids.length > 0) {
            await db.query(
                `INSERT INTO price_current (house_id, item_id, min_buyout, market_price, quantity, auctions, updated_at, seen_at)
                 SELECT $1, t.item, t.min, t.market, t.qty, t.auctions, $2, $2
                 FROM unnest($3::int[], $4::bigint[], $5::bigint[], $6::int[], $7::int[]) AS t(item, min, market, qty, auctions)
                 ON CONFLICT (house_id, item_id) DO UPDATE SET min_buyout = EXCLUDED.min_buyout,
                    market_price = EXCLUDED.market_price, quantity = EXCLUDED.quantity, auctions = EXCLUDED.auctions,
                    updated_at = EXCLUDED.updated_at, seen_at = EXCLUDED.seen_at`,
                [houseId, at, ids, mins, markets, qtys, auctions]);
        }
        if (gone.length > 0) {
            await db.query(
                `UPDATE price_current SET quantity = 0, auctions = 0, updated_at = $2
                 WHERE house_id = $1 AND item_id = ANY($3::int[])`, [houseId, at, gone]);
        }
        if (steps) await writeSteps(db, houseId, steps);
        await db.query("UPDATE houses SET updated_at = $2, checked_at = $3, first_at = COALESCE(first_at, $2) WHERE id = $1", [houseId, at, checkedAt]);
        await db.query("COMMIT");
        return hourly.length;
    } catch (e) {
        await db.query("ROLLBACK");
        throw e;
    }
}

// Roll one finished day (UTC) of hourly points into price_daily. Points are only written on a
// change, so an item with no point that day has no daily row: its price didn't change (the site
// carries the previous day forward).
export async function rollupDay(db: PoolClient, day: string): Promise<number> {
    await db.query("BEGIN");
    try {
        const r = await db.query(
            `INSERT INTO price_daily (house_id, item_id, day, low, high, avg_market, avg_qty)
             SELECT house_id, item_id, $1::date, min(min_buyout), max(min_buyout),
                    round(avg(market_price))::bigint, round(avg(quantity))::int
             FROM price_hourly WHERE ts >= $1::date AND ts < $1::date + 1
             GROUP BY house_id, item_id
             ON CONFLICT (house_id, item_id, day) DO UPDATE SET low = EXCLUDED.low, high = EXCLUDED.high,
                avg_market = EXCLUDED.avg_market, avg_qty = EXCLUDED.avg_qty`, [day]);
        await db.query("INSERT INTO rollup_done (day) VALUES ($1) ON CONFLICT DO NOTHING", [day]);
        await db.query("COMMIT");
        return r.rowCount ?? 0;
    } catch (e) {
        await db.query("ROLLBACK");
        throw e;
    }
}

// PURE. Finished days (before today, UTC) that have hourly data and no rollup yet.
export function daysToRoll(partitionNames: string[], done: Set<string>, now: Date): string[] {
    const today = partitionFor(now).from;
    return partitionNames
        .map((n) => partitionDay(n)?.toISOString().slice(0, 10))
        .filter((d): d is string => d !== undefined && d < today && !done.has(d))
        .sort();
}

// Roll one finished day of sales estimates into sales_daily.
export async function rollupSales(db: PoolClient, day: string): Promise<number> {
    await db.query("BEGIN");
    try {
        const r = await db.query(
            `WITH day AS MATERIALIZED (SELECT * FROM sales_hourly WHERE ts >= $1::date AND ts < $1::date + 1),
             sold AS (SELECT house_id, item_id, u.price, sum(u.units) AS units FROM day, unnest(sold_prices, sold_units) AS u(price, units)
                      GROUP BY 1, 2, 3),
             run AS (SELECT house_id, item_id, price, sum(units) OVER (PARTITION BY house_id, item_id ORDER BY price) AS upto,
                            sum(units) OVER (PARTITION BY house_id, item_id) AS total FROM sold),
             med AS (SELECT DISTINCT ON (house_id, item_id) house_id, item_id, price FROM run WHERE upto * 2 >= total
                     ORDER BY house_id, item_id, price)
             INSERT INTO sales_daily (house_id, item_id, day, ${SALES_NAMES.join(", ")}, sold_median)
             SELECT d.house_id, d.item_id, $1::date, ${SALES_NAMES.map((n) => `sum(d.${n})::int`).join(", ")}, max(m.price)
             FROM day d LEFT JOIN med m USING (house_id, item_id) GROUP BY d.house_id, d.item_id
             ON CONFLICT (house_id, item_id, day) DO UPDATE SET ${SALES_NAMES.map((n) => `${n} = EXCLUDED.${n}`).join(", ")},
                sold_median = EXCLUDED.sold_median`, [day]);
        await db.query("INSERT INTO sales_rollup_done (day) VALUES ($1) ON CONFLICT DO NOTHING", [day]);
        await db.query("COMMIT");
        return r.rowCount ?? 0;
    } catch (e) {
        await db.query("ROLLBACK");
        throw e;
    }
}

// Put a finished day's partition in (house, item, time) order. Rows arrive hour by hour, so one item's
// day is spread over 24 pages and a 30-day chart would read 700 of them; sorted, it reads about 30. The day
// can't be read while this runs (seconds), and each day is done once.
export async function sortPartition(db: PoolClient, name: string): Promise<void> {
    if (partitionDay(name) === undefined) throw new Error(`not a day partition: ${name}`);
    await db.query(`CLUSTER ${name} USING ${name}_pkey`);
    await db.query(`ANALYZE ${name}`);
}

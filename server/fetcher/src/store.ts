// Writing one house's update: price_current always, price_hourly only where min, market or
// quantity changed (and once, with nulls and 0, when an item stops being listed).
import type { PoolClient } from "pg";
import type { Summary } from "@tradebook/shared";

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

// PURE. The day (UTC) partition of price_hourly a time belongs to: name, start, end.
export function partitionFor(t: Date): { name: string; from: string; to: string } {
    const from = new Date(Date.UTC(t.getUTCFullYear(), t.getUTCMonth(), t.getUTCDate()));
    const to = new Date(from.getTime() + 86_400_000);
    const day = from.toISOString().slice(0, 10);
    return { name: `price_hourly_${day.replace(/-/g, "")}`, from: day, to: to.toISOString().slice(0, 10) };
}

// PURE. The day back from a partition's name, or undefined.
export function partitionDay(name: string): Date | undefined {
    const m = name.match(/^price_hourly_(\d{4})(\d{2})(\d{2})$/);
    return m ? new Date(Date.UTC(+m[1], +m[2] - 1, +m[3])) : undefined;
}

// PURE. Partitions to drop: their whole day is older than `days` days before now.
export function oldPartitions(names: string[], now: Date, days: number): string[] {
    const cutoff = now.getTime() - days * 86_400_000;
    return names.filter((n) => {
        const d = partitionDay(n);
        return d !== undefined && d.getTime() + 86_400_000 <= cutoff;
    }).sort();
}

export async function ensurePartition(db: PoolClient, t: Date): Promise<void> {
    const p = partitionFor(t);
    await db.query(`CREATE TABLE IF NOT EXISTS ${p.name} PARTITION OF price_hourly FOR VALUES FROM ('${p.from}') TO ('${p.to}')`);
}

export async function partitions(db: PoolClient): Promise<string[]> {
    const r = await db.query<{ relname: string }>(
        `SELECT c.relname FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid
         JOIN pg_class p ON p.oid = i.inhparent WHERE p.relname = 'price_hourly'`);
    return r.rows.map((x) => x.relname);
}

export async function loadCurrent(db: PoolClient, houseId: number): Promise<Map<number, Current>> {
    const r = await db.query<{ item_id: number; min_buyout: string; market_price: string; quantity: number }>(
        "SELECT item_id, min_buyout, market_price, quantity FROM price_current WHERE house_id = $1", [houseId]);
    const out = new Map<number, Current>();
    for (const x of r.rows) out.set(x.item_id, { min: Number(x.min_buyout), market: Number(x.market_price), quantity: x.quantity });
    return out;
}

// One house's update in one transaction. Returns the number of hourly rows written.
export async function writeUpdate(db: PoolClient, houseId: number, at: Date, next: ReadonlyMap<number, Summary>,
    checkedAt: Date): Promise<number> {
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
        await db.query("UPDATE houses SET updated_at = $2, checked_at = $3 WHERE id = $1", [houseId, at, checkedAt]);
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

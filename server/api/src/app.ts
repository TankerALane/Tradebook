// tradebook-api: read-only price endpoints for tradebook.cc (database role tb_reader: SELECT only).
// Only what the website shows (Blizzard's API terms): current prices, history, a short bulk list,
// and which items have been listed (ids only: the site builds a page for each). No write endpoints,
// no admin routes, no bulk export of prices.
import Fastify, { type FastifyInstance, type FastifyReply, type FastifyRequest } from "fastify";
import { HOUSES, CUT, REGIONS, houseKey, isRegion, sellerNet, type House, type Region } from "@tradebook/shared";

export interface Db {
    query<T = Record<string, unknown>>(sql: string, params?: unknown[]): Promise<{ rows: T[] }>;
}

export const STALE_AFTER_S = 2 * 3600;
export const BULK_MAX = 100;
export const SEEN_DAYS = 30;
export const RANGES: Record<string, number | null> = { "24h": 1, "7d": 7, "30d": 30, "90d": null, all: null }; // null: daily values
export const DAILY: Record<string, number> = { "90d": 90 };

export const BROWSE_PER_PAGE = 50;
export const BROWSE_MAX_ITEMS = 1000; // ids in ?items= (a name search or an item type on the site)
// Sort columns of /v1/browse. change: the market price now against 24 hours ago.
export const BROWSE_SORT: Record<string, string> = { market: "c.market_price", min: "c.min_buyout", quantity: "c.quantity", change: "change" };

export class BadRequest extends Error {}

// PURE. An item id from the URL: a positive integer.
export function itemId(v: unknown): number {
    if (typeof v !== "string" || !/^[1-9]\d{0,8}$/.test(v)) throw new BadRequest("item id must be a positive integer");
    return Number(v);
}

// PURE. ?region=eu; US when absent (the addon's links and the site before regions).
export function regionParam(v: unknown): Region {
    if (v === undefined || v === "") return "us";
    if (!isRegion(v)) throw new BadRequest("region: us, eu, kr or tw");
    return v;
}

// PURE. Houses from "normal-horde,normal-blackwater" (or all, when absent or "all").
export function housesParam(v: unknown, region: Region = "us"): House[] {
    const all = HOUSES.filter((h) => h.region === region);
    if (v === undefined || v === "" || v === "all") return all;
    if (typeof v !== "string" || v.length > 400) throw new BadRequest("houses: a comma list of house keys");
    const out: House[] = [];
    for (const key of v.split(",")) {
        const h = all.find((x) => houseKey(x) === key);
        if (!h) throw new BadRequest(`unknown house "${key.slice(0, 40)}"`);
        if (!out.includes(h)) out.push(h);
    }
    return out;
}

export function oneHouse(v: unknown, region: Region = "us"): House {
    if (typeof v !== "string" || v === "" || v === "all" || v.includes(",")) throw new BadRequest("house: one house key");
    return housesParam(v, region)[0];
}

// PURE. "1,2,3" → [1, 2, 3] (unique, at most max).
export function itemList(v: unknown, max = BULK_MAX): number[] {
    if (typeof v !== "string" || v === "") throw new BadRequest("items: a comma list of item ids");
    const ids = [...new Set(v.split(",").map(itemId))];
    if (ids.length > max) throw new BadRequest(`items: at most ${max}`);
    return ids;
}

function secs(d: Date | string | null): number | null {
    return d === null ? null : Math.floor(new Date(d).getTime() / 1000);
}

function num(v: string | number | null): number | null {
    return v === null ? null : Number(v);
}

interface HouseRow {
    id: number;
    updated_at: Date | null;
    checked_at: Date | null;
    listed: boolean;
}

interface CurrentRow {
    house_id: number;
    item_id: number;
    min_buyout: string;
    market_price: string;
    quantity: number;
    auctions: number;
    updated_at: Date;
    seen_at: Date;
}

// PURE. A whole number from the address within [lo, hi]; def when absent.
export function intParam(v: unknown, name: string, lo: number, hi: number, def: number): number {
    if (v === undefined || v === "") return def;
    const n = typeof v === "string" && /^\d{1,6}$/.test(v) ? Number(v) : NaN;
    if (!(n >= lo && n <= hi)) throw new BadRequest(`${name}: ${lo} to ${hi}`);
    return n;
}

interface BrowseRow {
    item_id: number;
    market_price: string;
    min_buyout: string;
    quantity: number;
    total: string;
    change: number | null;
}

// PURE. One price row for the API, with what a seller gets after the house's cut.
export function priceOut(r: CurrentRow, h: House) {
    const cut = CUT[h.faction];
    const min = Number(r.min_buyout);
    const market = Number(r.market_price);
    return {
        house: houseKey(h), min, market, quantity: r.quantity, auctions: r.auctions,
        updated_at: secs(r.updated_at), seen_at: secs(r.seen_at),
        cut, net_min: sellerNet(min, 1, cut), net_market: sellerNet(market, 1, cut),
    };
}

export function buildApp(db: Db, opts: { now?: () => Date } = {}): FastifyInstance {
    const now = opts.now ?? (() => new Date());
    const byId = new Map(HOUSES.map((h) => [h.id, h]));
    const app = Fastify({ logger: false, ignoreTrailingSlash: true, maxParamLength: 20 });

    app.addHook("onRequest", async (req: FastifyRequest, reply: FastifyReply) => {
        // Any site may read: the API is public, read-only and holds no cookies or logins. A
        // per-origin answer would break behind Cloudflare's cache, which ignores Vary: Origin.
        reply.header("Access-Control-Allow-Origin", "*");
        reply.header("X-Content-Type-Options", "nosniff");
        if (req.method !== "GET" && req.method !== "HEAD" && req.method !== "OPTIONS") {
            return reply.code(405).send({ error: "read-only" });
        }
        return undefined;
    });

    app.setErrorHandler((err, _req, reply) => {
        if (err instanceof BadRequest) return reply.code(400).header("Cache-Control", "no-store").send({ error: err.message });
        process.stdout.write(JSON.stringify({ t: now().toISOString(), event: "api_error", error: err instanceof Error ? err.message : String(err) }) + "\n");
        return reply.code(503).header("Cache-Control", "no-store").send({ error: "prices are offline right now" });
    });
    app.setNotFoundHandler((_req, reply) => reply.code(404).header("Cache-Control", "no-store").send({ error: "not found" }));

    app.get("/v1/health", async (_req, reply) => {
        let rows: HouseRow[];
        try {
            rows = (await db.query<HouseRow>(
                `SELECT h.id, h.updated_at, h.checked_at,
                        EXISTS (SELECT 1 FROM price_current c WHERE c.house_id = h.id AND c.quantity > 0) AS listed
                 FROM houses h WHERE h.enabled ORDER BY h.id`)).rows;
        } catch {
            return reply.code(503).header("Cache-Control", "no-store").send({ ok: false, db: false, stale: true });
        }
        const t = now().getTime() / 1000;
        const late = (list: HouseRow[]): boolean => {
            const listed = list.filter((r) => r.listed);
            return listed.length === 0 || listed.some((r) => r.updated_at === null || t - (secs(r.updated_at) ?? 0) > STALE_AFTER_S);
        };
        // One "stale" for everything (the uptime check looks for that word); "late" names the regions.
        const on = REGIONS.filter((region) => rows.some((r) => byId.get(r.id)?.region === region));
        const lateRegions = on.filter((region) => late(rows.filter((r) => byId.get(r.id)?.region === region)));
        const houses = rows.flatMap((r) => {
            const h = byId.get(r.id);
            return h ? [{ region: h.region, house: houseKey(h), listed: r.listed, updated_at: secs(r.updated_at), checked_at: secs(r.checked_at) }] : [];
        });
        return reply.header("Cache-Control", "no-store").send({ ok: true, db: true, stale: on.length === 0 || lateRegions.length > 0,
            late: lateRegions, houses });
    });

    // A region's houses, and which regions are collected. since: its first prices (the site says when
    // there's under a week of history).
    app.get<{ Querystring: { region?: string } }>("/v1/houses", async (req, reply) => {
        const region = regionParam(req.query.region);
        const rows = (await db.query<{ id: number; updated_at: Date | null; first_at: Date | null; enabled: boolean }>(
            "SELECT id, updated_at, first_at, enabled FROM houses")).rows;
        const byHouse = new Map(rows.map((r) => [r.id, r]));
        const mine = HOUSES.filter((h) => h.region === region);
        const houses = mine.map((h) => ({
            house: houseKey(h), region: h.region, ruleset: h.ruleset, faction: h.faction, confirmed: h.confirmed,
            house_id: h.blizzardId, cut: CUT[h.faction], updated_at: secs(byHouse.get(h.id)?.updated_at ?? null),
        }));
        const regions = REGIONS.map((r) => {
            const own = HOUSES.filter((h) => h.region === r).flatMap((h) => byHouse.get(h.id) ?? []);
            const since = own.flatMap((x) => secs(x.first_at) ?? []);
            return { region: r, enabled: own.some((x) => x.enabled), since: since.length ? Math.min(...since) : null };
        });
        return reply.header("Cache-Control", "public, max-age=300").send({ region, regions, houses });
    });

    // Items listed at any house of the region (region=all: of any region) in the last SEEN_DAYS days: ids only, no prices. The
    // website's build makes a page for each (scripts/build_site.py).
    app.get<{ Querystring: { region?: string } }>("/v1/items", async (req, reply) => {
        const region = req.query.region === "all" ? "all" : regionParam(req.query.region);
        const since = new Date(now().getTime() - SEEN_DAYS * 86_400_000);
        const rows = (await db.query<{ item_id: number }>(
            `SELECT DISTINCT item_id FROM price_current WHERE house_id = ANY($1::int[]) AND seen_at >= $2 ORDER BY item_id`,
            [HOUSES.filter((h) => region === "all" || h.region === region).map((h) => h.id), since])).rows;
        return reply.header("Cache-Control", "public, max-age=3600")
            .send({ region, days: SEEN_DAYS, items: rows.map((r) => Number(r.item_id)) });
    });

    app.get<{ Params: { id: string }; Querystring: { houses?: string; region?: string } }>("/v1/items/:id/prices", async (req, reply) => {
        const id = itemId(req.params.id);
        const houses = housesParam(req.query.houses, regionParam(req.query.region));
        const rows = (await db.query<CurrentRow>(
            `SELECT house_id, item_id, min_buyout, market_price, quantity, auctions, updated_at, seen_at
             FROM price_current WHERE item_id = $1 AND house_id = ANY($2::int[]) ORDER BY house_id`,
            [id, houses.map((h) => h.id)])).rows;
        const prices = rows.flatMap((r) => {
            const h = byId.get(r.house_id);
            return h ? [priceOut(r, h)] : [];
        });
        return reply.header("Cache-Control", "public, max-age=300").send({ item: id, prices });
    });

    app.get<{ Params: { id: string }; Querystring: { house?: string; range?: string; region?: string } }>("/v1/items/:id/history",
        async (req, reply) => {
            const id = itemId(req.params.id);
            const h = oneHouse(req.query.house, regionParam(req.query.region));
            const range = req.query.range ?? "7d";
            if (!(range in RANGES)) throw new BadRequest("range: 24h, 7d, 30d, 90d or all"); // 90d and all: daily values
            const days = RANGES[range];
            reply.header("Cache-Control", "public, max-age=900");
            if (days !== null) {
                // Rows are written only when something changes, so the row in effect when the range
                // starts comes too (moved to the range's start): a steady price still has a line.
                const since = new Date(now().getTime() - days * 86_400_000);
                const rows = (await db.query<{ ts: Date; min_buyout: string | null; market_price: string | null; quantity: number }>(
                    `SELECT ts, min_buyout, market_price, quantity FROM (
                       (SELECT ts, min_buyout, market_price, quantity FROM price_hourly
                        WHERE house_id = $1 AND item_id = $2 AND ts < $3 ORDER BY ts DESC LIMIT 1)
                       UNION ALL
                       (SELECT ts, min_buyout, market_price, quantity FROM price_hourly
                        WHERE house_id = $1 AND item_id = $2 AND ts >= $3)
                     ) h ORDER BY ts`, [h.id, id, since])).rows;
                const from = secs(since) as number;
                return reply.send({
                    item: id, house: houseKey(h), range, resolution: "hourly", from,
                    t: rows.map((r) => Math.max(secs(r.ts) as number, from)), min: rows.map((r) => num(r.min_buyout)),
                    market: rows.map((r) => num(r.market_price)), qty: rows.map((r) => r.quantity),
                });
            }
            const rows = (await db.query<{ day: string; low: string | null; high: string | null; avg_market: string | null; avg_qty: number }>(
                `SELECT to_char(day, 'YYYY-MM-DD') AS day, low, high, avg_market, avg_qty FROM price_daily
                 WHERE house_id = $1 AND item_id = $2 AND day >= $3::date ORDER BY day`,
                [h.id, id, range in DAILY ? new Date(now().getTime() - DAILY[range] * 86_400_000).toISOString().slice(0, 10) : "2000-01-01"])).rows;
            return reply.send({
                item: id, house: houseKey(h), range, resolution: "daily",
                t: rows.map((r) => secs(`${r.day}T00:00:00Z`)), min: rows.map((r) => num(r.low)),
                high: rows.map((r) => num(r.high)), market: rows.map((r) => num(r.avg_market)), qty: rows.map((r) => r.avg_qty),
            });
        });

    app.get<{ Querystring: { house?: string; items?: string; region?: string } }>("/v1/prices/bulk", async (req, reply) => {
        const h = oneHouse(req.query.house, regionParam(req.query.region));
        const ids = itemList(req.query.items);
        const rows = (await db.query<CurrentRow>(
            `SELECT house_id, item_id, min_buyout, market_price, quantity, auctions, updated_at, seen_at
             FROM price_current WHERE house_id = $1 AND item_id = ANY($2::int[])`, [h.id, ids])).rows;
        const prices: Record<string, ReturnType<typeof priceOut>> = {};
        for (const r of rows) prices[String(r.item_id)] = priceOut(r, h);
        return reply.header("Cache-Control", "public, max-age=300").send({ house: houseKey(h), prices });
    });

    // The items one house has listed now, a page at a time (the site's Auction House list). Sorted and
    // paged here, so the site never needs a house's whole price list. items= narrows it to those ids
    // (the server has no item names). change = market price now / 24 hours ago - 1, null when it
    // wasn't listed then or there's no history that far back.
    app.get<{ Querystring: Record<string, string | undefined> }>("/v1/browse", async (req, reply) => {
        const q = req.query;
        const h = oneHouse(q.house, regionParam(q.region));
        const sort = q.sort || "quantity";
        if (!Object.hasOwn(BROWSE_SORT, sort)) throw new BadRequest("sort: market, min, quantity or change");
        const dir = q.dir || "desc";
        if (dir !== "asc" && dir !== "desc") throw new BadRequest("dir: asc or desc");
        const page = intParam(q.page, "page", 1, 1000, 1);
        const per = intParam(q.per, "per", 1, BROWSE_PER_PAGE, BROWSE_PER_PAGE);
        const ids = q.items ? itemList(q.items, BROWSE_MAX_ITEMS) : null;
        const params: unknown[] = [h.id, new Date(now().getTime() - 86_400_000), per, (page - 1) * per];
        if (ids) params.push(ids);
        const listed = `SELECT c.house_id, c.item_id, c.market_price, c.min_buyout, c.quantity, count(*) OVER () AS total
             FROM price_current c WHERE c.house_id = $1 AND c.quantity > 0${ids ? " AND c.item_id = ANY($5::int[])" : ""}`;
        const before = `LEFT JOIN LATERAL (SELECT b.market_price FROM price_hourly b
             WHERE b.house_id = c.house_id AND b.item_id = c.item_id AND b.ts <= $2 ORDER BY b.ts DESC LIMIT 1) b ON true`;
        const change = "c.market_price::float8 / NULLIF(b.market_price, 0) - 1";
        const order = `ORDER BY ${BROWSE_SORT[sort]} ${dir === "asc" ? "ASC" : "DESC"} NULLS LAST, c.item_id`;
        const cut = "LIMIT $3 OFFSET $4";
        // The 24-hour look back costs one index lookup per item: only the page's items need it, unless
        // it's what the list is sorted by.
        const sql = sort === "change"
            ? `SELECT * FROM (SELECT c.*, ${change} AS change FROM (${listed}) c ${before}) c ${order.replace("ORDER BY change", "ORDER BY c.change")} ${cut}`
            : `SELECT c.*, ${change} AS change FROM (${listed} ${order} ${cut}) c ${before} ${order}`;
        const [house, rows] = await Promise.all([
            db.query<{ updated_at: Date | null }>("SELECT updated_at FROM houses WHERE id = $1", [h.id]),
            db.query<BrowseRow>(sql, params),
        ]);
        return reply.header("Cache-Control", "public, max-age=300").send({
            house: houseKey(h), updated_at: secs(house.rows[0]?.updated_at ?? null), page, per, total: Number(rows.rows[0]?.total ?? 0),
            items: rows.rows.map((r) => ({ id: r.item_id, market: Number(r.market_price), min: Number(r.min_buyout), quantity: r.quantity,
                change: r.change === null ? null : Math.round(Number(r.change) * 1000) / 1000 })),
        });
    });

    // Which items a house has listed now: ids only (the site sorts them by name).
    app.get<{ Querystring: { house?: string; region?: string } }>("/v1/browse/items", async (req, reply) => {
        const h = oneHouse(req.query.house, regionParam(req.query.region));
        const rows = (await db.query<{ item_id: number }>(
            "SELECT item_id FROM price_current WHERE house_id = $1 AND quantity > 0 ORDER BY item_id", [h.id])).rows;
        return reply.header("Cache-Control", "public, max-age=300").send({ house: houseKey(h), items: rows.map((r) => r.item_id) });
    });

    return app;
}

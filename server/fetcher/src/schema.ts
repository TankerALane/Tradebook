// The price tables, created by the fetcher (tb_writer owns them; tb_reader gets SELECT through the
// default privileges set in db/init-roles.sh). Every statement can run again safely.
// Prices only: no item, recipe, character or NPC tables.

export const SCHEMA: readonly string[] = [
    `CREATE TABLE IF NOT EXISTS houses (
        id integer PRIMARY KEY,               -- Tradebook's house id (packages/shared/src/houses.ts)
        region text NOT NULL,
        ruleset text NOT NULL,
        faction text NOT NULL,
        confirmed boolean NOT NULL,
        ruleset_id integer NOT NULL,          -- the ruleset id used in the URL
        updated_at timestamptz,               -- Last-Modified of the newest dump taken in
        checked_at timestamptz                -- last successful check (200 or 304)
    )`,
    // The latest values per item; quantity 0 = not listed now (min/market are the last seen).
    `CREATE TABLE IF NOT EXISTS price_current (
        house_id integer NOT NULL,
        item_id integer NOT NULL,
        min_buyout bigint NOT NULL,
        market_price bigint NOT NULL,
        quantity integer NOT NULL,
        auctions integer NOT NULL,
        updated_at timestamptz NOT NULL,      -- the dump these values came from
        seen_at timestamptz NOT NULL,         -- last dump that listed it
        PRIMARY KEY (house_id, item_id)
    )`,
    // A point whenever min, market or quantity changed; nulls and 0 = no longer listed.
    // Partitioned by day (UTC) so retention drops whole partitions. One index only.
    `CREATE TABLE IF NOT EXISTS price_hourly (
        house_id integer NOT NULL,
        item_id integer NOT NULL,
        ts timestamptz NOT NULL,
        min_buyout bigint,
        market_price bigint,
        quantity integer NOT NULL,
        PRIMARY KEY (house_id, item_id, ts)
    ) PARTITION BY RANGE (ts)`,
    `CREATE TABLE IF NOT EXISTS price_daily (
        house_id integer NOT NULL,
        item_id integer NOT NULL,
        day date NOT NULL,
        low bigint,                           -- lowest min price of the day
        high bigint,                          -- highest min price of the day
        avg_market bigint,
        avg_qty integer NOT NULL,
        PRIMARY KEY (house_id, item_id, day)
    )`,
    `CREATE TABLE IF NOT EXISTS rollup_done (day date PRIMARY KEY, done_at timestamptz NOT NULL DEFAULT now())`,
    `CREATE TABLE IF NOT EXISTS fetch_log (
        id bigserial PRIMARY KEY,
        at timestamptz NOT NULL DEFAULT now(),
        house_id integer NOT NULL,
        kind text NOT NULL,                   -- items | commodities | update
        status integer,                       -- HTTP status (null: no answer)
        last_modified timestamptz,
        rows_written integer,
        duration_ms integer,
        error text
    )`,
    `CREATE INDEX IF NOT EXISTS fetch_log_at ON fetch_log (at)`,

    // ---- 2027-01: regions and sales estimates ----
    `ALTER TABLE houses ADD COLUMN IF NOT EXISTS blizzard_id integer`, // not NOT NULL: the version before must still start
    `UPDATE houses SET blizzard_id = id WHERE blizzard_id IS NULL`, // rows from before regions: all US
    `ALTER TABLE houses ADD COLUMN IF NOT EXISTS enabled boolean NOT NULL DEFAULT false`, // set from REGIONS at start
    `ALTER TABLE houses ADD COLUMN IF NOT EXISTS sales_at timestamptz`, // the dump the sales estimates have reached
    `ALTER TABLE houses ADD COLUMN IF NOT EXISTS first_at timestamptz`, // the first dump ever taken in
    `UPDATE houses SET first_at = (SELECT min(day) FROM rollup_done) WHERE first_at IS NULL AND updated_at IS NOT NULL`,
    `CREATE UNIQUE INDEX IF NOT EXISTS houses_region_blizzard ON houses (region, blizzard_id)`,
    // sorted: the day's partition has been put in item order (history reads far fewer pages).
    `ALTER TABLE rollup_done ADD COLUMN IF NOT EXISTS sorted boolean NOT NULL DEFAULT false`,

    // What's listed at each price, newest dump only: cheapest first, units[i] copper x qtys[i] listed.
    `CREATE TABLE IF NOT EXISTS price_steps (
        house_id integer NOT NULL,
        item_id integer NOT NULL,
        units bigint[] NOT NULL,
        qtys integer[] NOT NULL,
        PRIMARY KEY (house_id, item_id)
    ) WITH (fillfactor = 70)`,

    // Estimates from comparing each dump with the one before (sales.ts has the rules). All counts are
    // units except sales. fair_*: the units that were fairly priced when posted.
    `CREATE TABLE IF NOT EXISTS sales_hourly (
        house_id integer NOT NULL,
        item_id integer NOT NULL,
        ts timestamptz NOT NULL,              -- the newer of the two dumps
        posted integer NOT NULL,
        posted_fair integer NOT NULL,
        relisted integer NOT NULL,
        sold integer NOT NULL,                -- includes sold_doubt
        sold_doubt integer NOT NULL,          -- may have been cancelled instead
        cancelled integer NOT NULL,
        unclear integer NOT NULL,             -- expired, or sold in its last hours
        fair_sold integer NOT NULL,
        fair_doubt integer NOT NULL,
        fair_unclear integer NOT NULL,
        sales integer NOT NULL,               -- number of sales with a usable price (not units)
        sold_prices bigint[],                 -- unit prices of those sales, and the units at each
        sold_units integer[],
        PRIMARY KEY (house_id, item_id, ts)
    ) PARTITION BY RANGE (ts)`,
    // Which comparisons counted. ok = false: that hour is "no data", not "no sales".
    `CREATE TABLE IF NOT EXISTS sales_runs (
        house_id integer NOT NULL,
        ts timestamptz NOT NULL,
        gap_s integer NOT NULL,               -- time since the dump it was compared with
        ok boolean NOT NULL,
        reason text,                          -- first | gap | mass (why it was skipped)
        PRIMARY KEY (house_id, ts)
    )`,
    `CREATE TABLE IF NOT EXISTS sales_daily (
        house_id integer NOT NULL,
        item_id integer NOT NULL,
        day date NOT NULL,
        posted integer NOT NULL,
        posted_fair integer NOT NULL,
        relisted integer NOT NULL,
        sold integer NOT NULL,
        sold_doubt integer NOT NULL,
        cancelled integer NOT NULL,
        unclear integer NOT NULL,
        fair_sold integer NOT NULL,
        fair_doubt integer NOT NULL,
        fair_unclear integer NOT NULL,
        sales integer NOT NULL,
        sold_median bigint,                   -- median unit price of the day's sales, by units
        PRIMARY KEY (house_id, item_id, day)
    )`,
    `CREATE TABLE IF NOT EXISTS sales_rollup_done (day date PRIMARY KEY, done_at timestamptz NOT NULL DEFAULT now(),
        sorted boolean NOT NULL DEFAULT false)`,
];

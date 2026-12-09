// The price tables, created by the fetcher (tb_writer owns them; tb_reader gets SELECT through the
// default privileges set in db/init-roles.sh). Every statement can run again safely.
// Prices only: no item, recipe, character or NPC tables.

export const SCHEMA: readonly string[] = [
    `CREATE TABLE IF NOT EXISTS houses (
        id integer PRIMARY KEY,               -- Blizzard's house id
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
];

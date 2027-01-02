// Development only: made-up prices for a few items at the Normal houses, so the website can be
// worked on without waiting for real updates. Refuses when real updates are already in the
// database (pass --force to add them anyway).
//   docker compose -f docker-compose.dev.yml run --rm fetcher node fetcher/dist/seed.js
import pg from "pg";
import { HOUSES, summarize } from "@tradebook/shared";
import { migrate } from "./index.js";
import { writeUpdate } from "./store.js";

const ITEMS: Record<number, number> = { 2589: 30, 2592: 120, 4306: 450, 4338: 900, 14047: 1600, 12359: 2500 }; // base copper

async function seed(): Promise<void> {
    const url = process.env.DATABASE_URL;
    if (!url) throw new Error("DATABASE_URL is not set");
    const pool = new pg.Pool({ connectionString: url });
    try {
        await migrate(pool, ["us"]);
        const real = await pool.query("SELECT 1 FROM fetch_log WHERE kind = 'update' LIMIT 1");
        if (real.rowCount && !process.argv.includes("--force")) {
            throw new Error("real updates are already in this database; not adding made-up prices (--force to add anyway)");
        }
        const houses = HOUSES.filter((h) => h.region === "us" && h.ruleset === "normal");
        const hours = 14 * 24;
        const start = Date.now() - hours * 3600_000;
        let rows = 0;
        for (const h of houses) {
            const factor = h.faction === "Blackwater" ? 0.9 : 1;
            for (let i = 0; i <= hours; i++) {
                const at = new Date(start + i * 3600_000);
                const next = new Map<number, NonNullable<ReturnType<typeof summarize>>>();
                for (const [id, base] of Object.entries(ITEMS)) {
                    const wave = 1 + 0.15 * Math.sin((i + Number(id)) / 12) + 0.05 * Math.sin(i / 3);
                    const unit = Math.max(1, Math.round(base * factor * wave));
                    const s = summarize([{ unit, qty: 5 + (i % 7) }, { unit: Math.round(unit * 1.2), qty: 40 }]);
                    if (s) next.set(Number(id), s);
                }
                const db = await pool.connect();
                try {
                    rows += await writeUpdate(db, h.id, at, next, at);
                } finally {
                    db.release();
                }
            }
        }
        console.log(`seeded ${Object.keys(ITEMS).length} items at ${houses.length} houses: ${rows} hourly points`);
    } finally {
        await pool.end();
    }
}

seed().catch((e) => {
    console.error(e instanceof Error ? e.message : e);
    process.exit(1);
});

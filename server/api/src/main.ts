// Entry point of the tradebook-api container. DATABASE_URL uses the tb_reader role (SELECT only).
import pg from "pg";
import { buildApp } from "./app.js";

const url = process.env.DATABASE_URL;
if (!url) {
    process.stdout.write(JSON.stringify({ event: "fatal", error: "DATABASE_URL is not set" }) + "\n");
    process.exit(1);
}
const pool = new pg.Pool({ connectionString: url, max: 10, statement_timeout: 5000, connectionTimeoutMillis: 3000 });
pool.on("error", (e) => process.stdout.write(JSON.stringify({ event: "db_pool_error", error: e.message }) + "\n"));
const app = buildApp(pool, { region: process.env.BLIZZARD_REGION || "us" });
const port = Number(process.env.PORT || 8080);
app.listen({ host: "0.0.0.0", port }).then(() => {
    process.stdout.write(JSON.stringify({ t: new Date().toISOString(), event: "listening", port }) + "\n");
});
for (const sig of ["SIGTERM", "SIGINT"] as const) {
    process.on(sig, () => { void app.close().then(() => pool.end()).then(() => process.exit(0)); });
}

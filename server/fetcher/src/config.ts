// Settings from the environment (the TrueNAS app's YAML, or server/.env locally).
// Secrets are read here and never logged.

import { isRegion, type Region } from "@tradebook/shared";

export interface Config {
    databaseUrl: string;
    clientId: string;
    clientSecret: string;
    regions: Region[]; // REGIONS="us,eu,kr,tw": leave one out to stop collecting it
    rawDir: string;
    backupDir: string;
    pollMinutes: number;
    rawDays: number;
    hourlyDays: number; // hourly prices (Blizzard's API terms: nothing kept longer than 30 days)
    dailyDays: number; // daily price and sales summaries
    salesHourlyDays: number;
    fairPercent: number; // a listing is "fairly priced" up to this much above the market price
    wildTimes: number; // a vanished listing this many times the market price isn't taken as a sale
    backupKeep: number;
    nightlyHourUtc: number;
    heartbeatFile: string;
}

function num(env: NodeJS.ProcessEnv, name: string, fallback: number): number {
    const v = env[name];
    if (v === undefined || v === "") return fallback;
    const n = Number(v);
    if (!Number.isFinite(n) || n < 0) throw new Error(`${name} must be a number`);
    return n;
}

function need(env: NodeJS.ProcessEnv, name: string): string {
    const v = env[name];
    if (!v) throw new Error(`${name} is not set`);
    return v;
}

// PURE. "us,eu" -> ["us", "eu"].
export function regionList(v: string): Region[] {
    const out: Region[] = [];
    for (const r of v.split(",").map((x) => x.trim().toLowerCase()).filter(Boolean)) {
        if (!isRegion(r)) throw new Error(`REGIONS: unknown region "${r.slice(0, 10)}" (us, eu, kr, tw)`);
        if (!out.includes(r)) out.push(r);
    }
    if (out.length === 0) throw new Error("REGIONS: name at least one region (us, eu, kr, tw)");
    return out;
}

export function loadConfig(env: NodeJS.ProcessEnv = process.env): Config {
    return {
        databaseUrl: need(env, "DATABASE_URL"),
        clientId: need(env, "BLIZZARD_CLIENT_ID"),
        clientSecret: need(env, "BLIZZARD_CLIENT_SECRET"),
        regions: regionList(env.REGIONS || env.BLIZZARD_REGION || "us"),
        rawDir: env.RAW_DIR || "/data/raw",
        backupDir: env.BACKUP_DIR || "/backups",
        pollMinutes: num(env, "POLL_MINUTES", 10),
        rawDays: num(env, "RAW_DAYS", 7),
        hourlyDays: num(env, "HOURLY_DAYS", 30),
        dailyDays: num(env, "DAILY_DAYS", 90),
        salesHourlyDays: num(env, "SALES_HOURLY_DAYS", 14),
        fairPercent: num(env, "SALES_FAIR_PERCENT", 10),
        wildTimes: num(env, "SALES_WILD_TIMES", 3),
        backupKeep: num(env, "BACKUP_KEEP", 7),
        nightlyHourUtc: num(env, "NIGHTLY_HOUR_UTC", 9), // 9:00 UTC = early morning in the US
        heartbeatFile: env.HEARTBEAT_FILE || "/tmp/heartbeat",
    };
}

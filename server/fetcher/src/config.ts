// Settings from the environment (the TrueNAS app's YAML, or server/.env locally).
// Secrets are read here and never logged.

export interface Config {
    databaseUrl: string;
    clientId: string;
    clientSecret: string;
    region: string;
    rawDir: string;
    backupDir: string;
    pollMinutes: number;
    rawDays: number;
    hourlyDays: number;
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

export function loadConfig(env: NodeJS.ProcessEnv = process.env): Config {
    return {
        databaseUrl: need(env, "DATABASE_URL"),
        clientId: need(env, "BLIZZARD_CLIENT_ID"),
        clientSecret: need(env, "BLIZZARD_CLIENT_SECRET"),
        region: env.BLIZZARD_REGION || "us",
        rawDir: env.RAW_DIR || "/data/raw",
        backupDir: env.BACKUP_DIR || "/backups",
        pollMinutes: num(env, "POLL_MINUTES", 10),
        rawDays: num(env, "RAW_DAYS", 7),
        hourlyDays: num(env, "HOURLY_DAYS", 90),
        backupKeep: num(env, "BACKUP_KEEP", 7),
        nightlyHourUtc: num(env, "NIGHTLY_HOUR_UTC", 9), // 9:00 UTC = early morning in the US
        heartbeatFile: env.HEARTBEAT_FILE || "/tmp/heartbeat",
    };
}

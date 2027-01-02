// Nightly pg_dump (custom format) into BACKUP_DIR, keeping the newest BACKUP_KEEP (7).
import { spawn } from "node:child_process";
import { readdir, rename, rm } from "node:fs/promises";
import { join } from "node:path";

// PURE. "tradebook-20261209.dump".
export function backupName(d: Date): string {
    return `tradebook-${d.toISOString().slice(0, 10).replace(/-/g, "")}.dump`;
}

// PURE. Backups to delete: all but the newest `keep`.
export function oldBackups(names: string[], keep: number): string[] {
    const mine = names.filter((n) => /^tradebook-\d{8}\.dump$/.test(n)).sort();
    return mine.slice(0, Math.max(0, mine.length - keep));
}

// The password goes in the environment (PGPASSWORD), not on the command line.
export async function runBackup(databaseUrl: string, dir: string, now: Date, keep: number, label = ""): Promise<string> {
    const u = new URL(databaseUrl);
    const file = join(dir, label ? backupName(now).replace(".dump", `-${label}.dump`) : backupName(now)); // labelled ones are never pruned
    const tmp = `${file}.part`;
    await new Promise<void>((resolve, reject) => {
        const p = spawn("pg_dump", ["--format=custom", "--file", tmp, "--host", u.hostname, "--port", u.port || "5432",
            "--username", decodeURIComponent(u.username), "--dbname", u.pathname.slice(1)], {
            env: { ...process.env, PGPASSWORD: decodeURIComponent(u.password) },
            stdio: ["ignore", "ignore", "pipe"],
        });
        let err = "";
        p.stderr.on("data", (c: Buffer) => { err += c.toString(); });
        p.on("error", reject);
        p.on("close", (code) => (code === 0 ? resolve() : reject(new Error(`pg_dump exited ${code}: ${err.trim().slice(0, 300)}`))));
    }).catch(async (e) => {
        await rm(tmp, { force: true });
        throw e;
    });
    await rename(tmp, file);
    for (const n of oldBackups(await readdir(dir), keep)) await rm(join(dir, n), { force: true });
    return file;
}

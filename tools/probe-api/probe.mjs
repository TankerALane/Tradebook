// tools/probe-api/probe.mjs
// Checks the Blizzard API for WoW: Forever (checkpoint A, docs/PLAN.md section 4).
// Reads BLIZZARD_CLIENT_ID / BLIZZARD_CLIENT_SECRET / BLIZZARD_REGION from server/.env.
// Prints status codes, counts and the shape of responses only: never the credentials or the token.
//
//   node tools/probe-api/probe.mjs              token + ruleset index
//   node tools/probe-api/probe.mjs get <path> [namespace]   one GET, shape summary
// In Git Bash, set MSYS_NO_PATHCONV=1 first, or "/data/..." arguments are turned into Windows paths.
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");

function loadEnv() {
    const env = {};
    for (const line of readFileSync(join(root, "server", ".env"), "utf8").split(/\r?\n/)) {
        const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$/);
        if (m) env[m[1]] = m[2];
    }
    return env;
}

const env = loadEnv();
const region = env.BLIZZARD_REGION || "us";
const host = `https://${region}.api.blizzard.com`;

async function token() {
    const basic = Buffer.from(`${env.BLIZZARD_CLIENT_ID}:${env.BLIZZARD_CLIENT_SECRET}`).toString("base64");
    const res = await fetch("https://oauth.battle.net/token", {
        method: "POST",
        headers: { Authorization: `Basic ${basic}`, "Content-Type": "application/x-www-form-urlencoded" },
        body: "grant_type=client_credentials",
    });
    const body = await res.json().catch(() => ({}));
    console.log(`token: HTTP ${res.status}${body.expires_in ? `, expires in ${Math.round(body.expires_in / 3600)} h` : ""}`);
    if (!res.ok || !body.access_token) process.exit(1);
    return body.access_token;
}

// The shape of a JSON value: keys, array lengths, short scalar samples (public game data only).
function shape(v, depth = 0) {
    const pad = "  ".repeat(depth);
    if (Array.isArray(v)) {
        console.log(`${pad}[${v.length} items]`);
        if (v.length && depth < 4) shape(v[0], depth + 1);
    } else if (v && typeof v === "object") {
        for (const [k, x] of Object.entries(v)) {
            if (k === "_links") continue;
            if (x && typeof x === "object") { console.log(`${pad}${k}:`); if (depth < 4) shape(x, depth + 1); }
            else console.log(`${pad}${k}: ${JSON.stringify(x).slice(0, 80)}`);
        }
    }
}

async function get(tok, path, namespace) {
    const url = `${host}${path}${path.includes("?") ? "&" : "?"}namespace=${namespace}&locale=en_US`;
    const res = await fetch(url, { headers: { Authorization: `Bearer ${tok}` } });
    const text = await res.text();
    console.log(`GET ${path} (${namespace}): HTTP ${res.status}, ${text.length} bytes, Last-Modified: ${res.headers.get("last-modified") ?? "-"}`);
    try { return { res, json: JSON.parse(text) }; } catch { return { res, json: null }; }
}

const tok = await token();
const [cmd, path, ns] = process.argv.slice(2);
if (cmd === "get") {
    const { json } = await get(tok, path, ns || `dynamic-forever-${region}`);
    if (json) shape(json);
} else {
    const { json } = await get(tok, "/data/wow/ruleset/index", `dynamic-forever-${region}`);
    if (json) shape(json);
}

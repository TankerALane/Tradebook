// tools/probe-api/match-house.mjs
// Which of the Blizzard API's auction houses did an in-game scan come from? (docs/research/blizzard_api.md, "Open")
//
// The dev addon's AH probe (/tbdev ah scan, dev/TradebookDev/AhProbe.lua) keeps SAMPLES random listings
// per scan in TradebookDevDB.ahProbe.scans[n].match as "faction|ruleset|NPC id|zone|time#itemID:count:buyout,...".
// This fetches every house's item and commodity dumps once and counts, per scan, how many samples each
// house holds: an item listing matches on item + count + buyout, a commodity on item + price per unit.
// The house with nearly all of them is the one. Listings sell and expire, and the API dump is up to an
// hour old, so run it soon after the scan.
// Browse scans (/tbdev ah browse, TradebookDevDB.ahProbe.browses[n].items = "itemID:minPrice:qty;...")
// are matched on each item's lowest price per unit: the share of items whose lowest price equals the
// house's (item auctions buyout/quantity and commodity unit_price).
//
//   node tools/probe-api/match-house.mjs "<path to WTF\Account\<account>\SavedVariables\TradebookDev.lua>"
// Credentials from server/.env, as probe.mjs. Prints counts only.
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const svPath = process.argv[2];
if (!svPath) {
    console.error("Usage: node tools/probe-api/match-house.mjs <path to SavedVariables/TradebookDev.lua>");
    process.exit(2);
}

const env = {};
for (const line of readFileSync(join(root, "server", ".env"), "utf8").split(/\r?\n/)) {
    const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$/);
    if (m) env[m[1]] = m[2];
}
const region = env.BLIZZARD_REGION || "us";

// The scans' sample strings.
const probes = [];
for (const m of readFileSync(svPath, "utf8").matchAll(/\["match"\]\s*=\s*"((?:[^"\\]|\\.)*)"/g)) {
    const [label, list] = m[1].split("#");
    const samples = (list || "").split(",").filter(Boolean).map((s) => s.split(":").map(Number));
    if (samples.length) probes.push({ label, samples, hits: {} });
}
// Browse records: flat tables (no nested braces) holding an "items" string.
const browses = [];
const sv = readFileSync(svPath, "utf8");
for (const m of sv.matchAll(/\{[^{}]*\["items"\]\s*=\s*"([^"]*)"[^{}]*\}/g)) {
    const block = m[0];
    const field = (k) => (block.match(new RegExp(`\\["${k}"\\]\\s*=\\s*"?([^",\\n]*)"?`)) || [])[1];
    if (!/\["pages"\]/.test(block)) continue; // replicate scans' tallies are matched by samples
    const min = new Map();
    for (const e of m[1].split(";")) {
        const [id, p] = e.split(":").map(Number);
        if (p > 0) min.set(id, p);
    }
    browses.push({ label: `${field("faction")}|${field("ruleset")}|NPC ${field("npc")}|${field("zone")}|${field("at")}`, min, hits: {} });
}
if (!probes.length && !browses.length) {
    console.log("No scans with samples in that file yet (/tbdev ah scan at an auction house, then /reload).");
    process.exit(0);
}

const basic = Buffer.from(`${env.BLIZZARD_CLIENT_ID}:${env.BLIZZARD_CLIENT_SECRET}`).toString("base64");
const tokRes = await fetch("https://oauth.battle.net/token", {
    method: "POST",
    headers: { Authorization: `Basic ${basic}`, "Content-Type": "application/x-www-form-urlencoded" },
    body: "grant_type=client_credentials",
});
if (!tokRes.ok) { console.error(`token: HTTP ${tokRes.status}`); process.exit(1); }
const tok = (await tokRes.json()).access_token;

async function get(path) {
    const res = await fetch(`https://${region}.api.blizzard.com${path}?namespace=dynamic-forever-${region}&locale=en_US`,
        { headers: { Authorization: `Bearer ${tok}` } });
    if (!res.ok) return { status: res.status, json: null, lm: null };
    return { status: res.status, json: await res.json(), lm: res.headers.get("last-modified") };
}

// Any ruleset's index lists every house (blizzard_api.md).
const index = await get("/data/wow/ruleset/2/auctions/");
const houses = index.json.auctions.map((h) => ({ id: h.id, name: h.name }));

for (const h of houses) {
    const keys = new Set();
    const items = await get(`/data/wow/ruleset/2/auctions/${h.id}`);
    for (const a of items.json?.auctions ?? []) if (a.buyout) keys.add(`${a.item.id}:${a.quantity}:${a.buyout}`);
    const com = await get(`/data/wow/ruleset/2/auctions/${h.id}/commodities`);
    for (const a of com.json?.auctions ?? []) keys.add(`${a.item.id}:u${a.unit_price}`);
    h.lm = items.lm;
    const hmin = new Map();
    const low = (id, unit) => { if (!hmin.has(id) || unit < hmin.get(id)) hmin.set(id, unit); };
    for (const a of items.json?.auctions ?? []) if (a.buyout && a.quantity) low(a.item.id, Math.floor(a.buyout / a.quantity));
    for (const a of com.json?.auctions ?? []) low(a.item.id, a.unit_price);
    for (const b of browses) {
        let same = 0, both = 0;
        for (const [id, p] of b.min) if (hmin.has(id)) { both++; if (hmin.get(id) === p) same++; }
        b.hits[h.id] = { same, both };
    }
    for (const p of probes) {
        let n = 0;
        for (const [id, count, buyout] of p.samples) {
            if (keys.has(`${id}:${count}:${buyout}`)) n++;
            else if (count > 0 && buyout % count === 0 && keys.has(`${id}:u${buyout / count}`)) n++;
        }
        p.hits[h.id] = n;
    }
    process.stdout.write(".");
}
console.log("");

for (const b of browses) {
    const [faction, ruleset, npc, zone, at] = b.label.split("|");
    const when = new Date(Number(at) * 1000).toISOString().replace("T", " ").slice(0, 16);
    console.log(`
Browse ${when} UTC: ${faction}, ${ruleset}, ${npc}, ${zone} (${b.min.size} items with a price)`);
    const ranked = houses.map((h) => ({ ...h, ...b.hits[h.id], share: b.hits[h.id].both ? b.hits[h.id].same / b.hits[h.id].both : 0 }))
        .sort((x, y) => y.share - x.share);
    for (const h of ranked.slice(0, 4)) {
        console.log(`  house ${h.id} ${h.name}: same lowest price for ${h.same} of ${h.both} shared items (${(h.share * 100).toFixed(1)}%)  (dump ${h.lm})`);
    }
    const [best, next] = ranked;
    console.log(best.share >= 0.5 && best.share >= 2 * next.share ? `  => house ${best.id}` : "  => not clear");
}

for (const p of probes) {
    const [faction, ruleset, npc, zone, at] = p.label.split("|");
    const when = new Date(Number(at) * 1000).toISOString().replace("T", " ").slice(0, 16);
    console.log(`\nScan ${when} UTC: ${faction}, ${ruleset}, ${npc}, ${zone} (${p.samples.length} samples)`);
    const ranked = houses.map((h) => ({ ...h, n: p.hits[h.id] })).sort((a, b) => b.n - a.n);
    for (const h of ranked.slice(0, 4)) console.log(`  house ${h.id} ${h.name}: ${h.n} of ${p.samples.length}  (dump ${h.lm})`);
    const [best, next] = ranked;
    const sure = best.n >= p.samples.length * 0.5 && best.n >= 3 * Math.max(1, next.n);
    console.log(sure ? `  => house ${best.id}` : "  => not clear; scan again closer to the API's hourly update");
}

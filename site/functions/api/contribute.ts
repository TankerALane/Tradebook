// POST /api/contribute: an /tb export string from the "Contribute NPC data" page (/contribute/).
// Checks, in this order: size, Cloudflare Turnstile, the rate limit, then the export itself
// (checksum and share text, src/tbexport.ts). A good one is stored in D1 as a pending submission
// for the maintainer's merge script (scripts/merge_vendor_shares.py --d1); nothing is published
// from here. Stored: the share text (NPC data only), its counts, the addon version and the time.
// No names, no IP addresses: the rate limit keeps a keyed hash of the address that changes every
// day and is deleted after 24 hours.
// Bindings (site/DEPLOY.md): DB (the D1 database), TURNSTILE_SECRET (a Pages secret).

import { MAX_INPUT, MAX_TEXT, summarize, unpack } from "../../src/tbexport.ts";

interface Env {
    DB?: D1Database;
    TURNSTILE_SECRET?: string;
}

const PER_HOUR = 5;
const DAY_S = 86400;

function reply(body: unknown, status: number): Response {
    return new Response(JSON.stringify(body), {
        status,
        headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
    });
}

function hex(buf: ArrayBuffer): string {
    return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

async function rateKey(secret: string, ip: string, now: number): Promise<string> {
    const key = await crypto.subtle.importKey("raw", new TextEncoder().encode("tb-rate:" + secret),
        { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
    const day = Math.floor(now / DAY_S);
    return hex(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(`${day}:${ip}`)));
}

async function turnstileOk(secret: string, token: string, ip: string): Promise<boolean> {
    const form = new FormData();
    form.append("secret", secret);
    form.append("response", token);
    if (ip) form.append("remoteip", ip);
    try {
        const res = await fetch("https://challenges.cloudflare.com/turnstile/v0/siteverify", {
            method: "POST", body: form, signal: AbortSignal.timeout(5000),
        });
        const out = await res.json<{ success?: boolean }>();
        return out.success === true;
    } catch {
        return false;
    }
}

export const onRequestPost: PagesFunction<Env> = async ({ request, env }) => {
    if (!env.DB || !env.TURNSTILE_SECRET) return reply({ error: "offline" }, 503);
    const length = Number(request.headers.get("Content-Length") ?? "0");
    if (length > MAX_INPUT + 4096) return reply({ error: "too big" }, 413);
    let body: { data?: unknown; token?: unknown };
    try {
        const raw = await request.text();
        if (raw.length > MAX_INPUT + 4096) return reply({ error: "too big" }, 413);
        body = JSON.parse(raw);
    } catch {
        return reply({ error: "bad request" }, 400);
    }
    const data = typeof body.data === "string" ? body.data : "";
    const token = typeof body.token === "string" ? body.token : "";
    if (!data || !token || token.length > 4096) return reply({ error: "bad request" }, 400);
    if (data.length > MAX_INPUT) return reply({ error: "too big" }, 413);

    const ip = request.headers.get("CF-Connecting-IP") ?? "";
    if (!(await turnstileOk(env.TURNSTILE_SECRET, token, ip))) return reply({ error: "captcha" }, 403);

    const now = Math.floor(Date.now() / 1000);
    const who = await rateKey(env.TURNSTILE_SECRET, ip, now);
    await env.DB.prepare("DELETE FROM rate WHERE at < ?").bind(now - DAY_S).run();
    const recent = await env.DB.prepare("SELECT COUNT(*) AS n FROM rate WHERE ip_hash = ? AND at > ?")
        .bind(who, now - 3600).first<{ n: number }>();
    if ((recent?.n ?? 0) >= PER_HOUR) return reply({ error: "rate" }, 429);
    await env.DB.prepare("INSERT INTO rate (ip_hash, at) VALUES (?, ?)").bind(who, now).run();

    const got = unpack(data);
    if ("error" in got) return reply({ error: got.error }, 400);
    if (got.text.length > MAX_TEXT) return reply({ error: "too big" }, 413);
    const sum = summarize(got.text);
    if (!sum) return reply({ error: "empty" }, 400);
    const textHash = hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(got.text)));
    const res = await env.DB.prepare(
        `INSERT INTO submissions (received_at, addon_version, game_build, vendors, trainers, auctioneers, confirmed,
            text_hash, share) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT (text_hash) DO NOTHING`)
        .bind(now, sum.version, sum.build, sum.vendors, sum.trainers, sum.auctioneers, sum.confirmed, textHash, got.text)
        .run();
    return reply({ ok: true, duplicate: res.meta.changes === 0, summary: sum }, 200);
};

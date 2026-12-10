// GET /api/character?n=name-surname: a WoW Forever character's public profile and professions from
// Blizzard's profile API, cut down to what /character/ shows (src/character.ts). Nothing is
// stored; answers are cached for an hour (Cloudflare's cache, this data centre only).
// Pages secrets: BLIZZARD_CLIENT_ID, BLIZZARD_CLIENT_SECRET (site/DEPLOY.md; never in the repo).

import { characterSlug, shapeCharacter } from "../../src/character.ts";

interface Env {
    BLIZZARD_CLIENT_ID?: string;
    BLIZZARD_CLIENT_SECRET?: string;
}

const API = "https://us.api.blizzard.com";
const NAMESPACE = "profile-forever-us";
const CACHE_S = 3600;
const MISSING_CACHE_S = 600;
const TIMEOUT_MS = 8000;

// One token per running copy of the function; tokens last about a day.
let token: { value: string; until: number } | null = null;

function reply(body: unknown, status: number, cacheS = 0): Response {
    return new Response(JSON.stringify(body), {
        status,
        headers: {
            "Content-Type": "application/json; charset=utf-8",
            "Cache-Control": cacheS ? `public, max-age=${cacheS}` : "no-store",
        },
    });
}

async function getToken(env: Env): Promise<string> {
    if (token && Date.now() < token.until) return token.value;
    const res = await fetch("https://oauth.battle.net/token", {
        method: "POST",
        headers: {
            Authorization: `Basic ${btoa(`${env.BLIZZARD_CLIENT_ID}:${env.BLIZZARD_CLIENT_SECRET}`)}`,
            "Content-Type": "application/x-www-form-urlencoded",
        },
        body: "grant_type=client_credentials",
        signal: AbortSignal.timeout(TIMEOUT_MS),
    });
    if (!res.ok) throw new Error(`token: HTTP ${res.status}`);
    const body = await res.json() as { access_token?: string; expires_in?: number };
    if (!body.access_token) throw new Error("token: none in the answer");
    token = { value: body.access_token, until: Date.now() + Math.max(60, (body.expires_in ?? 3600) - 600) * 1000 };
    return token.value;
}

function profile(path: string, bearer: string): Promise<Response> {
    return fetch(`${API}/profile/wow/character/${path}?namespace=${NAMESPACE}&locale=en_US`, {
        headers: { Authorization: `Bearer ${bearer}` },
        signal: AbortSignal.timeout(TIMEOUT_MS),
    });
}

export const onRequestGet: PagesFunction<Env> = async ({ request, env, waitUntil }) => {
    const slug = characterSlug(new URL(request.url).searchParams.get("n") ?? "");
    if (!slug) return reply({ error: "name" }, 400);
    const cache = caches.default;
    const key = new Request(`https://tradebook.cc/api/character?n=${encodeURIComponent(slug)}`);
    const hit = await cache.match(key);
    if (hit) return hit;
    if (!env.BLIZZARD_CLIENT_ID || !env.BLIZZARD_CLIENT_SECRET) return reply({ error: "offline" }, 503);
    let out: Response;
    try {
        const bearer = await getToken(env);
        const path = encodeURIComponent(slug); // the hyphen stays as it is
        const [p, pr] = await Promise.all([profile(path, bearer), profile(`${path}/professions`, bearer)]);
        if (p.status === 404) {
            out = reply({ error: "not found" }, 404, MISSING_CACHE_S);
        } else if (!p.ok) {
            return reply({ error: "blizzard", status: p.status }, 502);
        } else {
            out = reply(shapeCharacter(await p.json(), pr.ok ? await pr.json() : null), 200, CACHE_S);
        }
    } catch {
        return reply({ error: "offline" }, 503);
    }
    waitUntil(cache.put(key, out.clone()));
    return out;
};

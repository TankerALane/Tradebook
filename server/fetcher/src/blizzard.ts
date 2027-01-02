// Blizzard's API: an app token (client credentials, cached until shortly before it expires) and
// auction dumps with If-Modified-Since. 429 and 5xx are retried with exponential backoff and jitter.
import { createWriteStream } from "node:fs";
import { rename, rm } from "node:fs/promises";
import { pipeline } from "node:stream/promises";
import { Readable } from "node:stream";
import { createGzip } from "node:zlib";
import type { ReadableStream as WebReadableStream } from "node:stream/web";

export type Fetch = typeof fetch;
export type Sleep = (ms: number) => Promise<void>;

export const sleep: Sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

export const TIMEOUT_MS = 180_000; // one request, download included: a hung one is dropped and retried

// PURE. Wait before retry `attempt` (1, 2, ...): 2^attempt seconds up to a minute, plus up to 50% jitter.
// retryAfter (seconds, from the response) wins when it's longer.
export function backoffMs(attempt: number, random: number, retryAfter?: number): number {
    const base = Math.min(60_000, 1000 * 2 ** attempt);
    const ms = Math.round(base * (1 + random * 0.5));
    return retryAfter && retryAfter * 1000 > ms ? retryAfter * 1000 : ms;
}

export function retryable(status: number): boolean {
    return status === 429 || status >= 500;
}

export interface DumpResult {
    status: number;
    lastModified?: Date;
    bytes?: number;
}

export class Blizzard {
    private token?: string;
    private tokenUntil = 0;

    constructor(
        private readonly clientId: string,
        private readonly clientSecret: string,
        private readonly region: string,
        private readonly doFetch: Fetch = fetch,
        private readonly wait: Sleep = sleep,
        private readonly maxTries = 5,
    ) {}

    private async getToken(): Promise<string> {
        if (this.token && Date.now() < this.tokenUntil) return this.token;
        const basic = Buffer.from(`${this.clientId}:${this.clientSecret}`).toString("base64");
        const res = await this.withRetry(() =>
            this.doFetch("https://oauth.battle.net/token", {
                method: "POST",
                headers: { Authorization: `Basic ${basic}`, "Content-Type": "application/x-www-form-urlencoded" },
                body: "grant_type=client_credentials",
                signal: AbortSignal.timeout(TIMEOUT_MS),
            }),
        );
        if (!res.ok) throw new Error(`token: HTTP ${res.status}`);
        const body = (await res.json()) as { access_token?: string; expires_in?: number };
        if (!body.access_token) throw new Error("token: no access_token in the answer");
        this.token = body.access_token;
        // Refresh an hour early (tokens last about 24 h).
        this.tokenUntil = Date.now() + Math.max(60, (body.expires_in ?? 3600) - 3600) * 1000;
        return this.token;
    }

    private async withRetry(call: () => Promise<Response>): Promise<Response> {
        for (let attempt = 1; ; attempt++) {
            let res: Response | undefined;
            let err: unknown;
            try {
                res = await call();
            } catch (e) {
                err = e; // network error: retried like a 5xx
            }
            if (res && !retryable(res.status)) return res;
            if (attempt >= this.maxTries) {
                if (res) return res;
                throw err;
            }
            const retryAfter = Number(res?.headers.get("retry-after")) || undefined;
            if (res) await res.body?.cancel();
            await this.wait(backoffMs(attempt, Math.random(), retryAfter));
        }
    }

    // GET one dump ("" = item auctions, "/commodities"); on 200 it's written gzipped to `file`
    // (through a temporary file, so a broken download never leaves half a dump).
    async dump(rulesetId: number, houseId: number, kind: "" | "/commodities", since: Date | undefined,
        file: string): Promise<DumpResult> {
        const url = `https://${this.region}.api.blizzard.com/data/wow/ruleset/${rulesetId}/auctions/${houseId}${kind}`
            + `?namespace=dynamic-forever-${this.region}&locale=en_US`;
        const token = await this.getToken();
        const headers: Record<string, string> = { Authorization: `Bearer ${token}` };
        if (since) headers["If-Modified-Since"] = since.toUTCString();
        const res = await this.withRetry(() => this.doFetch(url, { headers, signal: AbortSignal.timeout(TIMEOUT_MS) }));
        if (res.status === 401) this.token = undefined; // fetched again next time
        const lm = res.headers.get("last-modified");
        const lastModified = lm ? new Date(lm) : undefined;
        if (res.status !== 200 || !res.body) {
            await res.body?.cancel();
            return { status: res.status, lastModified };
        }
        const tmp = `${file}.part`;
        let bytes = 0;
        const body = Readable.fromWeb(res.body as unknown as WebReadableStream);
        body.on("data", (chunk: Buffer) => { bytes += chunk.length; });
        try {
            await pipeline(body, createGzip({ level: 6 }), createWriteStream(tmp));
            await rename(tmp, file);
        } catch (e) {
            await rm(tmp, { force: true });
            throw e;
        }
        return { status: 200, lastModified, bytes };
    }
}

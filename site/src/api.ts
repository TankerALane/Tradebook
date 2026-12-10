// The price server (server/api). Every call gives up after 3 seconds; the caller then shows
// "Live prices are offline right now" and the rest of the page keeps working.

import type { History, Range } from "./history.ts";

export const TIMEOUT_MS = 3000;

export function apiBase(): string {
    // <meta name="tb-api" content="http://localhost:8080"> points a local build at a local server.
    const meta = document.querySelector<HTMLMetaElement>('meta[name="tb-api"]');
    return (meta?.content || "https://api.tradebook.cc").replace(/\/$/, "");
}

export interface Price {
    house: string;
    min: number;
    market: number;
    quantity: number;
    auctions: number;
    updated_at: number | null;
    seen_at: number | null;
    cut: number;
    net_min: number;
    net_market: number;
}

export async function getJson<T>(path: string, timeoutMs = TIMEOUT_MS): Promise<T> {
    const ctl = new AbortController();
    const timer = setTimeout(() => ctl.abort(), timeoutMs);
    try {
        const r = await fetch(apiBase() + path, { signal: ctl.signal, credentials: "omit" });
        if (!r.ok) throw new Error(`HTTP ${r.status}`);
        return (await r.json()) as T;
    } finally {
        clearTimeout(timer);
    }
}

export function itemPrices(item: number, houses: string[]): Promise<{ item: number; prices: Price[] }> {
    return getJson(`/v1/items/${item}/prices?houses=${houses.map(encodeURIComponent).join(",")}`);
}

// One request per item, house and range for the whole page (the item chart and the craft chart
// share them); a failed request is forgotten so the next try asks again.
const histories = new Map<string, Promise<History>>();

export function itemHistory(item: number, house: string, range: Range): Promise<History> {
    const key = `${item}|${house}|${range}`;
    let p = histories.get(key);
    if (!p) {
        p = getJson<History>(`/v1/items/${item}/history?house=${encodeURIComponent(house)}&range=${range}`);
        p.catch(() => histories.delete(key));
        histories.set(key, p);
    }
    return p;
}

// The price server (server/api). Every call gives up after 3 seconds; the caller then shows
// "Live prices are offline right now" (or that the history didn't load) and the rest of the page keeps working.

import type { History, Range } from "./history.ts";
import { houseKey, type House, type Region } from "./houses.ts";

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

// One item at every house of a region.
export function itemPrices(item: number, region: Region): Promise<{ item: number; prices: Price[] }> {
    return getJson(`/v1/items/${item}/prices?region=${region}`);
}

// Several items at one house: item id -> price.
export function housePrices(h: House, items: readonly number[]): Promise<Record<string, Price>> {
    return getJson<{ prices: Record<string, Price> }>(`/v1/prices/bulk?region=${h.region}&house=${houseKey(h)}&items=${items.join(",")}`).then((r) => r.prices);
}

export interface BrowseItem {
    id: number;
    market: number;
    min: number;
    quantity: number;
    change: number | null; // market price now / 24 hours ago - 1
}

export interface BrowseReply {
    updated_at: number | null;
    total: number;
    items: BrowseItem[];
}

export type BrowseSort = "market" | "min" | "quantity" | "change";

// A page of what one house has listed now, sorted by the server.
export function browse(h: House, o: { sort?: BrowseSort; dir?: "asc" | "desc"; page?: number; per?: number; items?: readonly number[] }): Promise<BrowseReply> {
    const q = new URLSearchParams({ region: h.region, house: houseKey(h), sort: o.sort ?? "quantity", dir: o.dir ?? "desc", page: String(o.page ?? 1) });
    if (o.per) q.set("per", String(o.per));
    return getJson(`/v1/browse?${q}${o.items ? `&items=${o.items.join(",")}` : ""}`, 8000);
}

const listedIds = new Map<House, Promise<number[]>>();

export function listedItems(h: House): Promise<number[]> {
    let p = listedIds.get(h);
    if (!p) {
        p = getJson<{ items: number[] }>(`/v1/browse/items?region=${h.region}&house=${houseKey(h)}`, 8000).then((r) => r.items);
        p.catch(() => listedIds.delete(h));
        listedIds.set(h, p);
    }
    return p;
}

// One request per item, house and range for the whole page (the item chart and the craft chart
// share them); a failed request is forgotten so the next try asks again.
const histories = new Map<string, Promise<History>>();

export function itemHistory(item: number, house: House, range: Range): Promise<History> {
    const key = `${item}|${house.id}|${range}`;
    let p = histories.get(key);
    if (!p) {
        p = getJson<History>(`/v1/items/${item}/history?region=${house.region}&house=${houseKey(house)}&range=${range}`);
        p.catch(() => histories.delete(key));
        histories.set(key, p);
    }
    return p;
}

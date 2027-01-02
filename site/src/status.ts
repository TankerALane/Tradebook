// The one label every priced page carries: "US · Normal · Updated 12 min ago". The times are the
// houses' own snapshot times from the price server (/v1/houses), and a region without prices says so:
// another region's prices never stand in for it.

import { getJson } from "./api.ts";
import { agoText, OLD_AFTER_S } from "./age.ts";
import { houseKey, marketName, regionName, type House, type Market, type Region } from "./houses.ts";

export interface Status {
    updated: Record<string, number | null>; // house key -> when Blizzard last updated it
    since: number | null; // the region's first prices
}

interface HousesReply {
    regions?: { region: string; enabled: boolean; since: number | null }[]; // absent before the server had regions
    houses: { house: string; updated_at: number | null }[];
}

const asked = new Map<Region, Promise<Status>>();

export function regionStatus(region: Region): Promise<Status> {
    let p = asked.get(region);
    if (!p) {
        p = getJson<HousesReply>(`/v1/houses?region=${region}`).then((r) => {
            // A server from before the regions answers with its US houses, whatever was asked.
            const houses = r.regions || region === "us" ? r.houses : [];
            return {
                updated: Object.fromEntries(houses.map((h) => [h.house, h.updated_at])),
                since: r.regions?.find((x) => x.region === region)?.since ?? null,
            };
        });
        p.catch(() => asked.delete(region));
        asked.set(region, p);
    }
    return p;
}

// PURE. The oldest snapshot among the houses shown, or null when none has prices yet.
export function updatedAt(st: Status, shown: readonly House[]): number | null {
    const times = shown.map((h) => st.updated[houseKey(h)]).filter((t): t is number => !!t);
    return times.length ? Math.min(...times) : null;
}

export function noPricesText(region: Region): string {
    return `No ${regionName(region)} prices yet`;
}

export const MARKET_PRICE_TEXT = "Market price: the average of the cheapest 15% listed.";
export const OFFLINE_TEXT = "Live prices are offline right now.";

// PURE. st: undefined while loading, null when the server didn't answer.
export function labelHtml(m: Market, shown: readonly House[], st: Status | null | undefined, now: number): string {
    const name = `<span class="mk-name">${marketName(m)}</span>`;
    if (st === undefined) return name;
    if (st === null) return `${name} · prices offline`;
    const t = updatedAt(st, shown);
    if (t === null) return `${name} · ${noPricesText(m.region)}`;
    const age = now - t;
    return age > OLD_AFTER_S ? `${name} · <span class="is-old">Old prices: updated ${agoText(age)}</span>` : `${name} · Updated ${agoText(age)}`;
}

export const SHORT_HISTORY_S = 7 * 86400;

// PURE. Said beside charts and typical prices while a region has under 7 days of history.
export function shortHistory(m: Market, st: Status | null | undefined, now: number): string | null {
    if (!st?.since || now - st.since >= SHORT_HISTORY_S) return null;
    const days = Math.floor((now - st.since) / 86400);
    return `${regionName(m.region)} prices go back ${days < 1 ? "less than a day" : days === 1 ? "only 1 day" : `only ${days} days`} so far.`;
}

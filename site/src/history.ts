// Price history from the server, lined up for the chart. The server writes a row only when a
// house's price or quantity changes (and a row with nulls when an item stops being listed), so an
// hourly range is a step line: each value holds until the next row. The "all" range is daily
// averages (one point per day). Both are carried on to "now" with the current price.

export type Range = "24h" | "7d" | "30d" | "90d" | "all";
export const RANGES: readonly Range[] = ["24h", "7d", "30d", "90d", "all"];

export interface History {
    resolution: "hourly" | "daily";
    from?: number;
    t: number[];
    min: (number | null)[];
    market: (number | null)[];
    qty: number[];
}

export interface Now {
    min: number;
    market: number;
    quantity: number;
}

// Blizzard refreshes the auction data about hourly, and the houses' copies come seconds apart:
// times this close are one update (the finest detail the chart and table show).
export const SAME_UPDATE_S = 10 * 60;

export interface Merged {
    t: number[];
    market: (number | null)[][]; // one array per house, same length as t
    min: (number | null)[][];
    qty: (number | null)[][];
}

function valueAt(h: History, i: number, field: "market" | "min"): number | null {
    const v = h[field][i];
    return v === null || v === undefined || v <= 0 ? null : v;
}

// PURE. Line several houses up on one time axis. end = now (seconds); current = each house's
// current price (undefined when the server has none) or null when it isn't listed now.
export function merge(list: readonly History[], current: readonly (Now | null | undefined)[], end: number): Merged {
    const daily = list.some((h) => h.resolution === "daily");
    const times = new Set<number>();
    for (const h of list) for (const t of h.t) times.add(t);
    if (times.size === 0 && current.every((c) => !c)) return { t: [], market: list.map(() => []), min: list.map(() => []), qty: list.map(() => []) };
    times.add(end);
    // One point per update: each cluster of close times becomes its latest time.
    const t: number[] = [];
    let start = -Infinity;
    for (const x of [...times].sort((a, b) => a - b)) {
        if (t.length && x - start < SAME_UPDATE_S) t[t.length - 1] = x;
        else {
            t.push(x);
            start = x;
        }
    }
    const out: Merged = { t, market: [], min: [], qty: [] };
    list.forEach((h, k) => {
        const market: (number | null)[] = [], min: (number | null)[] = [], qty: (number | null)[] = [];
        let j = -1; // last row at or before the time
        for (const x of t) {
            if (daily) {
                const i = h.t.indexOf(x);
                market.push(i >= 0 ? valueAt(h, i, "market") : null);
                min.push(i >= 0 ? valueAt(h, i, "min") : null);
                qty.push(i >= 0 ? h.qty[i] : null);
            } else {
                while (j + 1 < h.t.length && h.t[j + 1] <= x) j++;
                market.push(j >= 0 ? valueAt(h, j, "market") : null);
                min.push(j >= 0 ? valueAt(h, j, "min") : null);
                qty.push(j >= 0 ? h.qty[j] : null);
            }
        }
        // The last point is "now": the current price wins (newer than the last history row).
        const c = current[k];
        const last = t.length - 1;
        if (c !== undefined) {
            market[last] = c && c.quantity > 0 ? c.market : null;
            min[last] = c && c.quantity > 0 ? c.min : null;
            qty[last] = c ? c.quantity : 0;
        }
        out.market.push(market);
        out.min.push(min);
        out.qty.push(qty);
    });
    return out;
}

// PURE. Which points the table view lists, newest first (indexes into t): changes within
// SAME_UPDATE_S of each other merged (the later one wins), or the last of each day when there are
// still many. The last point ("now") is always kept.
export function rowIndex(t: readonly number[], maxRows = 60): number[] {
    const keep: number[] = [];
    t.forEach((x, i) => {
        const prev = keep[keep.length - 1];
        if (prev !== undefined && x - t[prev] < SAME_UPDATE_S && i !== t.length - 1) keep[keep.length - 1] = i;
        else keep.push(i);
    });
    if (keep.length <= maxRows) return keep.reverse();
    const byDay = new Map<number, number>();
    for (const i of keep) byDay.set(Math.floor(t[i] / 86400), i);
    return [...byDay.values()].reverse();
}

// PURE. Rows for the price table view (see rowIndex).
export function tableRows(m: Merged, maxRows = 60): { t: number; market: (number | null)[]; qty: (number | null)[] }[] {
    return rowIndex(m.t, maxRows).map((i) => ({ t: m.t[i], market: m.market.map((s) => s[i]), qty: m.qty.map((s) => s[i]) }));
}

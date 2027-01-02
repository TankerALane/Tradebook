// PURE. What was probably posted, sold, cancelled or expired between two dumps of one house.
// Blizzard never reports sales; this compares listings by id. The rules (docs/PLAN.md):
//
//   posted     an id that wasn't in the last dump (and isn't a relist)
//   sold       the same id with fewer units; or a listing that vanished before it could have run out:
//                trade goods: none of the listings still up was cheaper
//                gear: always
//              Marked doubtful (it may have been cancelled): gear that was undercut or far above the
//              market price, whose prices aren't used; and anything undercut by a listing put up since.
//   cancelled  trade goods that vanished early while a cheaper one stayed up
//   relisted   a listing that vanished early after being undercut, when the same item and quantity
//              went up that hour at the same price or less: the new one isn't counted as posted
//   unclear    vanished when it could have run out (most expired, some sold), or a trade good
//              listed at wildTimes the market price that vanished early
//
// "Still up" means in both dumps. A cheaper listing put up since may have come after the sale, or be the
// reason the seller cancelled; nothing tells which, so that's a sale with doubt.
// Relists are only looked for among undercut listings: for the cheapest ones, a match is no more
// likely than against the new listings of some other hour (measured 2027-01-02), so it's chance.
// "Could have run out": Blizzard's time left at the last dump against the real time between the dumps, or
// a known length (2, 8 or 24 h) against the time it was first seen. So a 2-hour listing that's gone
// within the hour was sold or cancelled, though its time left was under 2 hours all along.
//
// Blind spots: items posted and sold between two dumps are never seen; some cancelled gear looks sold;
// auctions won by a bid look expired.

import type { Summary } from "@tradebook/shared";
import { LEFT_MIN_S, LENGTH_S, type Listing, type Snapshot } from "./listings.js";

export interface SalesOptions {
    fairPercent: number;
    wildTimes: number;
}

export const MAX_GAP_S = 3 * 3600; // dumps further apart aren't compared
export const MAX_VANISHED = 0.5; // more than this share gone at once: maintenance or a broken dump
export const MASS_MIN = 50; // (not judged on fewer listings than this)
export const CLOCK_S = 300; // dumps come a few seconds early or late
// Ids count up across the whole region. A "new" one this far below the highest id of the last dump is an
// old listing that came back (seen after maintenance, 2026-12-29), not a new one.
export const ID_SLACK = 5000;

export interface Tally {
    posted: number;
    postedFair: number;
    relisted: number;
    sold: number;
    soldDoubt: number;
    cancelled: number;
    unclear: number;
    fairSold: number;
    fairDoubt: number;
    fairUnclear: number;
    sales: number;
    prices: Map<number, number>; // unit price -> units (not for undercut or wildly priced gear)
}

export interface Comparison {
    ok: boolean;
    reason?: "first" | "gap" | "mass";
    gap: number; // seconds
    items: Map<number, Tally>;
    state: Snapshot; // to compare the next dump with
}

type Markets = ReadonlyMap<number, Pick<Summary, "market">>;

// Could it have run out by `now`? p as it was in the dump `gap` seconds earlier.
export function couldExpire(p: Listing, gap: number, now: number): boolean {
    if (LEFT_MIN_S[p.left] + (p.left >= 2 ? CLOCK_S : 0) >= gap) return false;
    return !(p.start > 0 && p.after > 0 && p.after + LENGTH_S[p.start] + CLOCK_S >= now);
}

function matchKey(l: Listing): string {
    return `${l.item}|${l.variant}|${l.qty}`;
}

// prevMarkets / markets: each item's market price in the older and the newer dump.
export function compare(prev: Snapshot | undefined, next: Listing[], at: number, prevMarkets: Markets, markets: Markets,
    opts: SalesOptions): Comparison {
    const items = new Map<number, Tally>();
    const state: Snapshot = { at, listings: next };
    if (!prev) return { ok: false, reason: "first", gap: 0, items, state };
    const gap = at - prev.at;
    const old = new Map(prev.listings.map((l) => [l.id, l]));
    let maxId = 0;
    for (const l of prev.listings) if (l.id > maxId) maxId = l.id;
    let stayed = 0;
    for (const l of next) if (old.has(l.id)) stayed++;
    if (gap <= MAX_GAP_S && old.size >= MASS_MIN && (old.size - stayed) / old.size > MAX_VANISHED) {
        // Keep comparing with the last good dump: if this one was broken, the next one fits again.
        return { ok: false, reason: "mass", gap, items, state: prev };
    }
    const comparable = gap <= MAX_GAP_S;

    const tally = (item: number): Tally => {
        let t = items.get(item);
        if (!t) {
            t = { posted: 0, postedFair: 0, relisted: 0, sold: 0, soldDoubt: 0, cancelled: 0, unclear: 0, fairSold: 0,
                fairDoubt: 0, fairUnclear: 0, sales: 0, prices: new Map() };
            items.set(item, t);
        }
        return t;
    };
    const sale = (p: Listing, units: number, doubt: boolean, priced: boolean): void => {
        const t = tally(p.item);
        t.sold += units;
        if (p.fair === 1) t.fairSold += units;
        if (doubt) {
            t.soldDoubt += units;
            if (p.fair === 1) t.fairDoubt += units;
        }
        if (priced) {
            t.sales++;
            t.prices.set(p.unit, (t.prices.get(p.unit) ?? 0) + units);
        }
    };

    // Carry what's known of each listing over, and sort out the new ones.
    const cheapest = new Map<string, number>(); // item|variant -> lowest price among those still up
    const fresh = new Map<string, Listing[]>();
    const posted: Listing[] = [];
    const cheapestNew = new Map<string, number>(); // the same among the new ones
    for (const l of next) {
        const p = old.get(l.id);
        if (p) {
            l.after = p.after;
            l.start = p.start;
            l.fair = p.fair;
            const k = `${l.item}|${l.variant}`;
            const c = cheapest.get(k);
            if (c === undefined || l.unit < c) cheapest.set(k, l.unit);
            if (comparable && l.qty < p.qty) sale(p, p.qty - l.qty, false, true);
        } else if (comparable && l.id > maxId - ID_SLACK) {
            l.after = prev.at;
            l.start = l.left;
            const m = markets.get(l.item)?.market;
            l.fair = m !== undefined && l.unit <= m * (1 + opts.fairPercent / 100) ? 1 : 0;
            posted.push(l);
            const v = `${l.item}|${l.variant}`;
            const c = cheapestNew.get(v);
            if (c === undefined || l.unit < c) cheapestNew.set(v, l.unit);
            const k = matchKey(l);
            const list = fresh.get(k);
            if (list) list.push(l);
            else fresh.set(k, [l]);
        }
    }
    if (!comparable) return { ok: false, reason: "gap", gap, items, state };

    const here = new Set(next.map((l) => l.id));
    const relists = new Set<number>();
    for (const p of prev.listings) {
        if (here.has(p.id)) continue;
        if (couldExpire(p, gap, at)) {
            const t = tally(p.item);
            t.unclear += p.qty;
            if (p.fair === 1) t.fairUnclear += p.qty;
            continue;
        }
        const low = cheapest.get(`${p.item}|${p.variant}`);
        const undercut = low !== undefined && low < p.unit;
        if (undercut) {
            const again = fresh.get(matchKey(p))?.find((l) => l.unit <= p.unit && !relists.has(l.id));
            if (again) {
                relists.add(again.id);
                tally(p.item).relisted += p.qty;
                continue;
            }
            if (p.tradeGood) {
                tally(p.item).cancelled += p.qty;
                continue;
            }
        }
        const m = prevMarkets.get(p.item)?.market;
        const wild = m !== undefined && p.unit > m * opts.wildTimes;
        if (wild && p.tradeGood) {
            const t = tally(p.item);
            t.unclear += p.qty;
            if (p.fair === 1) t.fairUnclear += p.qty;
        } else {
            const since = cheapestNew.get(`${p.item}|${p.variant}`);
            sale(p, p.qty, undercut || wild || (since !== undefined && since < p.unit), !undercut && !wild);
        }
    }
    for (const l of posted) {
        if (relists.has(l.id)) continue;
        const t = tally(l.item);
        t.posted += l.qty;
        if (l.fair === 1) t.postedFair += l.qty;
    }
    return { ok: true, gap, items, state };
}

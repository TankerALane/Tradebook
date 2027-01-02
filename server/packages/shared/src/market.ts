// Price math shared by the fetcher and the API. Integer copper everywhere.
//
// A house's dump lists auctions; per item and update we keep:
//   min      lowest unit price (buyout)
//   market   weighted average unit price of the cheapest MARKET_PERCENT % of the quantity listed
//   quantity total listed
//   auctions number of listings
// Item auctions in Forever's dumps all have quantity 1 (stackable goods are commodities with a
// unit_price; checked against an in-game scan 2026-12-09), so a listing's unit price is its
// buyout divided by its quantity either way.

export const MARKET_PERCENT = 15; // whole percent: the share is worked out in integers (no rounding surprises)

export interface Listing {
    unit: number; // copper per unit
    qty: number;
}

// All units listed at one price.
export type Step = Listing;

export interface Summary {
    min: number;
    market: number;
    quantity: number;
    auctions: number;
}

// The cheapest MARKET_PERCENT % of the units (at least one unit), averaged by quantity. The last
// listing taken may count only in part. Rounded half up to whole copper. null when nothing is listed.
export function summarize(listings: readonly Listing[]): Summary | null {
    let quantity = 0;
    const ok: Listing[] = [];
    for (const l of listings) {
        if (l.qty > 0 && l.unit > 0) {
            ok.push(l);
            quantity += l.qty;
        }
    }
    if (ok.length === 0) return null;
    ok.sort((a, b) => a.unit - b.unit);
    const take = Math.max(1, Math.floor((quantity * MARKET_PERCENT + 99) / 100));
    let left = take;
    let sum = 0;
    for (const l of ok) {
        const n = Math.min(left, l.qty);
        sum += n * l.unit;
        left -= n;
        if (left === 0) break;
    }
    return { min: ok[0].unit, market: Math.floor(sum / take + 0.5), quantity, auctions: ok.length };
}

// What a seller gets for `count` units at `unit` copper each after the house's cut (rounded half
// up). The addon does the same (Core/Prices.lua Prices.Profit); test/net_vectors.json is checked by
// both test suites.
export function sellerNet(unit: number, count: number, cut: number): number {
    return Math.floor(unit * count * (1 - cut) + 0.5);
}

// Collects listings per item while a dump streams by.
export class ItemListings {
    private readonly items = new Map<number, Listing[]>();

    add(itemId: number, unit: number, qty: number): void {
        let list = this.items.get(itemId);
        if (!list) {
            list = [];
            this.items.set(itemId, list);
        }
        list.push({ unit, qty });
    }

    get size(): number {
        return this.items.size;
    }

    // Units listed at each price, cheapest first.
    steps(): Map<number, Step[]> {
        const out = new Map<number, Step[]>();
        for (const [id, list] of this.items) {
            const at = new Map<number, number>();
            for (const l of list) if (l.qty > 0 && l.unit > 0) at.set(l.unit, (at.get(l.unit) ?? 0) + l.qty);
            if (at.size) out.set(id, [...at].map(([unit, qty]) => ({ unit, qty })).sort((a, b) => a.unit - b.unit));
        }
        return out;
    }

    summaries(): Map<number, Summary> {
        const out = new Map<number, Summary>();
        for (const [id, list] of this.items) {
            const s = summarize(list);
            if (s) out.set(id, s);
        }
        return out;
    }
}

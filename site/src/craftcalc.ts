// The craft calculator's sums (PURE, no page code): what a craft costs and makes at one house,
// now or at each point in its history. Same rules as the addon (Core/Prices.lua Prices.Cheapest,
// CraftCost, Profit).

import { sellerNet } from "../../server/packages/shared/src/market.ts";
import type { Price } from "./api.ts";
import type { Merged } from "./history.ts";

export interface Reagent {
    id: number;
    qty: number;
    name: string;
    q: number; // quality
    href: string;
    icon?: string;
    vendor?: number; // copper each, when a vendor sells it for gold (may have a fraction: sold in stacks)
    vendorStack?: [number, number]; // [how many one purchase gives, its price], when a vendor sells it in stacks
}

export interface CalcData {
    made?: number; // item made (none for enchants)
    madeName?: string;
    vendorSell?: number; // what a vendor pays for one made item (copper); none when unknown
    count?: [number, number]; // how many one craft makes (min, max)
    reagents: Reagent[];
}

export interface Column {
    cost: number[]; // per reagent: qty × unit (0 when unknown)
    source: ("vendor" | "auction" | null)[];
    total: number;
    unpriced: number;
    sells: number | null; // made items × market
    keep: number | null; // after the cut
    profit: number | null; // auction
    vendor: number | null; // made items × what a vendor pays (no cut)
    vendorProfit: number | null;
}

// PURE. The cheaper way to buy one (vendor wins a tie), like Prices.Cheapest.
export function cheapest(vendor: number | undefined, auction: number | undefined): [number, "vendor" | "auction"] | null {
    if (vendor && (!auction || vendor <= auction)) return [vendor, "vendor"];
    if (auction) return [auction, "auction"];
    return null;
}

type Priced = Pick<Price, "market" | "quantity">;

// PURE. One house's column. prices: item id -> that house's current price.
export function column(d: CalcData, prices: Record<string, Priced | undefined>, cut: number): Column {
    const out: Column = { cost: [], source: [], total: 0, unpriced: 0, sells: null, keep: null, profit: null, vendor: null, vendorProfit: null };
    for (const r of d.reagents) {
        const p = prices[String(r.id)];
        const c = cheapest(r.vendor, p && p.quantity > 0 ? p.market : undefined);
        if (c) {
            const cost = Math.floor(c[0] * r.qty + 0.5);
            out.cost.push(cost);
            out.source.push(c[1]);
            out.total += cost;
        } else {
            out.cost.push(0);
            out.source.push(null);
            out.unpriced++;
        }
    }
    const made = d.made !== undefined ? prices[String(d.made)] : undefined;
    const n = d.count ? (d.count[0] + d.count[1]) / 2 : 1;
    if (d.vendorSell && d.count) {
        out.vendor = Math.floor(d.vendorSell * n + 0.5);
        out.vendorProfit = out.vendor - out.total;
    }
    if (made && made.quantity > 0 && d.count) {
        out.sells = Math.floor(made.market * n + 0.5);
        out.keep = sellerNet(made.market, n, cut);
        out.profit = out.keep - out.total;
    }
    return out;
}

// Every item the calculator prices: the reagents, then the made item.
export function calcItems(d: CalcData): number[] {
    return [...new Set([...d.reagents.map((r) => r.id), ...(d.made ? [d.made] : [])])];
}

export interface CraftSeries {
    t: number[];
    cost: (number | null)[][]; // per house; null where a reagent had no price
    keep: (number | null)[][]; // what the made items fetch after the cut; null when none listed
}

// PURE. Cost to make and the auction price after the cut, over time. m = merge() of every item's history for every
// house: house 0's items in items order, then house 1's, and so on. cuts: each house's cut.
export function craftSeries(d: CalcData, items: readonly number[], cuts: readonly number[], m: Merged): CraftSeries {
    const out: CraftSeries = { t: m.t, cost: [], keep: [] };
    cuts.forEach((cut, k) => {
        const cost: (number | null)[] = [], keep: (number | null)[] = [];
        m.t.forEach((_t, i) => {
            const prices: Record<string, Priced> = {};
            items.forEach((id, j) => {
                const s = k * items.length + j;
                const mk = m.market[s][i];
                if (mk !== null) prices[String(id)] = { market: mk, quantity: m.qty[s][i] || 1 };
            });
            const c = column(d, prices, cut);
            cost.push(c.unpriced ? null : c.total);
            keep.push(c.keep);
        });
        out.cost.push(cost);
        out.keep.push(keep);
    });
    return out;
}

// Comparing houses: the Blackwater notes and the cheapest/dearest marks in the houses table.
// Buyers compare raw prices; sellers compare what they keep after each house's cut (Blackwater
// 15%, faction houses 5%), so Blackwater is only called better for selling when it still wins
// after its bigger cut (the brief's seller-fee rule; the addon does the same).

import type { Price } from "./api.ts";

// Listed right now (a row can stay with quantity 0 after it sells out, keeping its last price).
export function listed(p: Price | undefined): p is Price {
    return !!p && p.quantity > 0 && p.market > 0;
}

export interface BlackwaterNotes {
    buy?: number; // Blackwater is this % cheaper to buy
    sell?: number; // selling at Blackwater pays this % more, after the cuts
}

// PURE. mine = the visitor's faction house, bw = Blackwater of the same ruleset.
export function blackwaterNotes(mine: Price | undefined, bw: Price | undefined): BlackwaterNotes {
    const out: BlackwaterNotes = {};
    if (!listed(mine) || !listed(bw)) return out;
    const buy = Math.floor(((mine.market - bw.market) / mine.market) * 100);
    if (buy >= 1) out.buy = buy;
    if (mine.net_market > 0) {
        const sell = Math.floor(((bw.net_market - mine.net_market) / mine.net_market) * 100);
        if (sell >= 1) out.sell = sell;
    }
    return out;
}

// PURE. The house keys with the lowest and highest market price among those listed (none when
// fewer than two are listed or all cost the same).
export function extremes(prices: readonly Price[]): { cheapest: string[]; dearest: string[] } {
    const ok = prices.filter(listed);
    if (ok.length < 2) return { cheapest: [], dearest: [] };
    const lo = Math.min(...ok.map((p) => p.market));
    const hi = Math.max(...ok.map((p) => p.market));
    if (lo === hi) return { cheapest: [], dearest: [] };
    return {
        cheapest: ok.filter((p) => p.market === lo).map((p) => p.house),
        dearest: ok.filter((p) => p.market === hi).map((p) => p.house),
    };
}

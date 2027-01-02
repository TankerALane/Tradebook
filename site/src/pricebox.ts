// The price box on item pages: <section class="price-box" data-item="2589">, written by
// scripts/build_site.py. Without JavaScript it keeps its "needs JavaScript" line.

import { itemPrices, type Price } from "./api.ts";
import { createChart, type PriceChart } from "./chart.ts";
import { blackwaterNotes, extremes } from "./compare.ts";
import {
    MARKET_EVENT, STORE_SHOWN, compareHouse, currentChoice, houseButtons, houseKey, save, toggled,
    type Choice, type House, type Region,
} from "./houses.ts";
import { esc, infoHtml, siteRoot } from "./html.ts";
import { moneyHtml, moneyText } from "./money.ts";
import { labelHtml, MARKET_PRICE_TEXT, noPricesText, OFFLINE_TEXT, regionStatus, shortHistory, updatedAt, type Status } from "./status.ts";

// One card: house name (+ tags), the market price, then the lowest price and the amount listed.
function cardHtml(h: House, p: Price | undefined, mine: boolean, marks: { cheapest: string[]; dearest: string[] }): string {
    const key = houseKey(h);
    const tags: string[] = [];
    if (mine) tags.push('<span class="tag">Your house</span>');
    if (marks.cheapest.includes(key)) tags.push('<span class="tag good">Cheapest</span>');
    else if (marks.dearest.includes(key)) tags.push('<span class="tag">Most expensive</span>');
    let lines: string;
    if (p && p.quantity > 0 && p.market > 0) {
        lines = `<div class="pb-market" aria-label="Market price ${moneyText(p.market)}">${moneyHtml(p.market)}</div>`
            + `<div class="pb-line">Lowest ${moneyHtml(p.min)}</div><div class="pb-line">${p.quantity.toLocaleString("en-US")} listed</div>`;
    } else {
        lines = `<div class="pb-market pb-none">None listed</div>`
            + `<div class="pb-line">${p && p.market > 0 ? `Last price ${moneyHtml(p.market)}` : ""}</div>`;
    }
    return `<div class="pb-card ${h.faction.toLowerCase()}"><div class="pb-house">${esc(h.faction)} ${tags.join(" ")}</div>${lines}</div>`;
}

// PURE. The box's body for the prices the server returned.
export function bodyHtml(choice: Choice, prices: readonly Price[], root = "/"): string {
    const by = new Map(prices.map((p) => [p.house, p]));
    const marks = extremes(choice.shown.map((h) => by.get(houseKey(h))).filter((p): p is Price => !!p));
    const out: string[] = [];
    out.push(`<div class="pb-grid">${choice.shown.map((h) => cardHtml(h, by.get(houseKey(h)), h === choice.mine, marks)).join("")}</div>`);
    const base = compareHouse(choice);
    if (base) {
        const bw = choice.houses.find((h) => h.faction === "Blackwater");
        const n = blackwaterNotes(by.get(houseKey(base)), bw && by.get(houseKey(bw)));
        const notes: string[] = [];
        if (n.buy) notes.push(`Blackwater is ${n.buy}% cheaper to buy than ${esc(base.faction)}.`);
        if (n.sell) notes.push(`Selling at Blackwater pays ${n.sell}% more than ${esc(base.faction)}, even after its 15% cut.`);
        if (notes.length) out.push(`<p class="note">${notes.join(" ")} <a href="${root}blackwater/">Where it is</a></p>`);
    }
    return out.join("");
}

export function initPriceBox(box: HTMLElement): void {
    const item = Number(box.dataset.item);
    if (!Number.isInteger(item) || item <= 0) return;
    const controls = box.querySelector<HTMLElement>(".pb-controls");
    const body = box.querySelector<HTMLElement>(".pb-body");
    const label = box.querySelector<HTMLElement>(".market-label");
    const title = box.querySelector<HTMLElement>("h2");
    if (!controls || !body || !label) return;
    title?.insertAdjacentHTML("afterend", infoHtml("How the market price is worked out", MARKET_PRICE_TEXT));
    let choice = currentChoice();
    // Each region's answer: prices, null when the server didn't answer, none while it's asked.
    const got = new Map<Region, { prices: Price[]; st: Status } | null>();
    let chart: PriceChart | null = null;
    let chartBox: HTMLElement | null = null;

    function draw(): void {
        const region = choice.market.region;
        const now = Date.now() / 1000;
        controls!.innerHTML = houseButtons(choice.houses, (h) => choice.shown.includes(h));
        const r = got.get(region);
        label!.innerHTML = labelHtml(choice.market, choice.shown, r === undefined ? undefined : r && r.st, now);
        if (r === undefined) body!.innerHTML = '<p class="muted">Loading prices…</p>';
        else if (r === null) body!.innerHTML = `<p class="muted">${OFFLINE_TEXT}</p>`;
        else if (updatedAt(r.st, choice.houses) === null) body!.innerHTML = `<p class="muted">${noPricesText(region)}.</p>`;
        else {
            body!.innerHTML = bodyHtml(choice, r.prices, siteRoot());
            if (!chart) {
                chartBox = document.createElement("div");
                box.append(chartBox);
                chart = createChart(chartBox, item);
            }
            chartBox!.hidden = false;
            chart.update(choice.shown, r.prices, shortHistory(choice.market, r.st, now));
            return;
        }
        if (chartBox) chartBox.hidden = true;
    }

    function ask(): void {
        const region = choice.market.region;
        if (!got.has(region)) {
            Promise.all([itemPrices(item, region), regionStatus(region)]).then(([p, st]) => {
                got.set(region, { prices: p.prices, st });
                if (choice.market.region === region) draw();
            }, () => {
                got.set(region, null);
                if (choice.market.region === region) draw();
                got.delete(region); // the next pick asks again
            });
        }
        draw();
    }

    controls.addEventListener("click", (e) => {
        const key = (e.target as Element).closest<HTMLElement>("button[data-house]")?.dataset.house;
        const h = choice.houses.find((x) => houseKey(x) === key);
        if (!h) return;
        save(STORE_SHOWN, toggled(choice.shown, h));
        choice = currentChoice();
        draw();
        controls.querySelector<HTMLButtonElement>(`button[data-house="${key}"]`)?.focus();
    });
    document.addEventListener(MARKET_EVENT, () => {
        choice = currentChoice();
        ask();
    });
    ask();
}

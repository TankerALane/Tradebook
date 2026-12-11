// Craft cost calculator on recipe pages: <section class="craft-calc" data-calc='{...}'>, written by
// scripts/build_site.py. One column per house shown (the same Show toggles as item pages): each
// reagent at the cheaper of its vendor price and the house's market price, the total, what the
// made items sell for, what you keep after the house's cut, and the profit. The sums are in
// craftcalc.ts; below it, the cost and profit over time (craftchart.ts) and the made item's price
// history (chart.ts).

import { getJson, type Price } from "./api.ts";
import { createChart, type PriceChart } from "./chart.ts";
import { calcItems, column, type CalcData, type Column } from "./craftcalc.ts";
import { createCraftChart, type CraftChart } from "./craftchart.ts";
import { CUT, PLAY_EVENT, SITE_HOUSES, STORE_SHOWN, currentChoice, houseKey, save, toggled, type House } from "./houses.ts";
import { moneyHtml, moneyText } from "./money.ts";
import { UNCONFIRMED } from "./pricebox.ts";

function esc(s: string): string {
    return s.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
}

function signed(c: number): string {
    return c < 0 ? `<span class="cc-loss">−${moneyHtml(-c)}</span>` : `<span class="cc-gain">+${moneyHtml(c)}</span>`;
}

export function initCraft(box: HTMLElement): void {
    let d: CalcData;
    try {
        d = JSON.parse(box.dataset.calc ?? "");
    } catch {
        return;
    }
    const controls = box.querySelector<HTMLElement>(".cc-controls");
    const body = box.querySelector<HTMLElement>(".cc-body");
    if (!controls || !body || !d.reagents?.length) return;
    let choice = currentChoice();
    const items = calcItems(d);
    const ids = items.join(",");
    const overTime: CraftChart = createCraftChart(box, d, items);
    let madeChart: PriceChart | null = null;
    const got = new Map<string, Record<string, Price>>();
    let offline = false;

    function fetchHouse(h: House): void {
        const key = houseKey(h);
        if (got.has(key)) return;
        got.set(key, {});
        getJson<{ prices: Record<string, Price> }>(`/v1/prices/bulk?house=${key}&items=${ids}`).then((r) => {
            got.set(key, r.prices);
            loaded.add(key);
            draw();
        }, () => {
            got.delete(key);
            offline = true;
            draw();
        });
    }
    const loaded = new Set<string>();

    function draw(): void {
        controls!.innerHTML = `<span class="pb-show" id="cc-show-label">Show</span><div class="pb-toggles" role="group" aria-labelledby="cc-show-label">`
            + choice.houses.map((h) => `<button type="button" class="pb-toggle ${h.faction.toLowerCase()}" data-house="${houseKey(h)}"`
                + ` aria-pressed="${choice.shown.includes(h)}">${esc(h.faction)}</button>`).join("") + "</div>";
        controls!.querySelectorAll<HTMLButtonElement>("button[data-house]").forEach((b) => b.addEventListener("click", () => {
            const h = SITE_HOUSES.find((x) => houseKey(x) === b.dataset.house);
            if (!h) return;
            save(STORE_SHOWN, toggled(choice.shown, h));
            choice = currentChoice();
            draw();
            controls!.querySelector<HTMLButtonElement>(`button[data-house="${b.dataset.house}"]`)?.focus();
        }));
        choice.shown.forEach(fetchHouse);
        if (offline && !choice.shown.some((h) => loaded.has(houseKey(h)))) {
            body!.innerHTML = '<p class="pb-offline">Live prices are offline right now.</p>';
            return;
        }
        const houses = choice.shown;
        const cols = houses.map((h) => loaded.has(houseKey(h)) ? column(d, got.get(houseKey(h)) ?? {}, CUT[h.faction]) : null);
        const cell = (k: number, f: (c: Column) => string) => `<td>${cols[k] ? f(cols[k]!)
            : `<span class="muted">${offline ? "offline" : "…"}</span>`}</td>`;
        const head = `<tr><th scope="col">Reagent</th>${houses.map((h) =>
            `<th scope="col"><span class="pc-swatch" style="background:var(--${h.faction.toLowerCase()})"></span>${esc(h.faction)}${h === choice.mine ? " <span class=\"muted\">(yours)</span>" : ""}${h.confirmed ? "" : ` <span class="muted" title="${UNCONFIRMED}">(not confirmed)</span>`}</th>`).join("")}</tr>`;
        const rows = d.reagents.map((r, i) => `<tr><th scope="row">${r.icon ? `<img class="icon i18" src="${esc(r.icon)}" width="18" height="18" alt="" loading="lazy">` : ""}`
            + `<a class="q${r.q}" href="${esc(r.href)}">${esc(r.name)}</a> <span class="muted">× ${r.qty}</span>`
            + (r.vendorStack ? `<div class="cc-stack muted">Vendors sell ${r.vendorStack[0]} for ${moneyText(r.vendorStack[1])}</div>` : "")
            + "</th>"
            + houses.map((_h, k) => cell(k, (c) => c.source[i] === null ? '<span class="muted">no price</span>'
                : `${moneyHtml(c.cost[i])}${c.source[i] === "vendor" ? ' <span class="cc-tag">vendor</span>' : ""}`)).join("") + "</tr>").join("");
        const total = `<tr class="cc-sum"><th scope="row">Total cost</th>${houses.map((_h, k) => cell(k, (c) =>
            `${c.unpriced ? '<span class="muted">at least</span> ' : ""}${moneyHtml(c.total)}`)).join("")}</tr>`;
        let sell = "";
        if (d.made && d.count) {
            const n = d.count[0] === d.count[1] ? `${d.count[0]}` : `${d.count[0]}–${d.count[1]}, about ${(d.count[0] + d.count[1]) / 2}`;
            sell = `<tr><th scope="row">Auctions for <span class="muted">(${n} made)</span></th>${houses.map((_h, k) => cell(k, (c) =>
                    c.sells === null ? '<span class="muted">none listed</span>' : moneyHtml(c.sells))).join("")}</tr>`
                + `<tr><th scope="row">You keep <span class="muted">(after the cut)</span></th>${houses.map((h, k) => cell(k, (c) =>
                    c.keep === null ? "" : `${moneyHtml(c.keep)} <span class="muted">−${Math.round(CUT[h.faction] * 100)}%</span>`)).join("")}</tr>`
                + `<tr class="cc-sum"><th scope="row">Auction profit</th>${houses.map((_h, k) => cell(k, (c) =>
                    c.profit === null ? '<span class="muted">–</span>' : `${c.unpriced ? '<span class="muted">at most</span> ' : ""}${signed(c.profit)}`)).join("")}</tr>`
                + (d.vendorSell
                    ? `<tr class="cc-vend"><th scope="row">Vendors for <span class="muted">(${n} made)</span></th>${houses.map((_h, k) => cell(k, (c) =>
                        c.vendor === null ? "" : moneyHtml(c.vendor))).join("")}</tr>`
                        + `<tr class="cc-sum"><th scope="row">Vendor profit</th>${houses.map((_h, k) => cell(k, (c) =>
                        c.vendorProfit === null ? '<span class="muted">–</span>' : `${c.unpriced ? '<span class="muted">at most</span> ' : ""}${signed(c.vendorProfit)}`)).join("")}</tr>`
                    : `<tr class="cc-vend"><th scope="row">Vendors for</th>${houses.map(() => '<td><span class="muted">no vendor price</span></td>').join("")}</tr>`);
        }
        // The charts once every house shown has its current prices (or the server didn't answer).
        if (houses.every((h) => loaded.has(houseKey(h)))) {
            overTime.update(houses, new Map(houses.map((h) => [houseKey(h), got.get(houseKey(h)) ?? {}])));
            if (d.made) {
                madeChart = madeChart ?? createChart(box, d.made, `Price history: ${d.madeName ?? "the item made"}`);
                madeChart.update(houses, houses.map((h) => {
                    const p = got.get(houseKey(h))?.[String(d.made)];
                    return p ? { ...p, house: houseKey(h) } : { house: houseKey(h), min: 0, market: 0, quantity: 0 } as Price;
                }));
            }
        }
        body!.innerHTML = `<div class="pc-table-wrap cc-wrap"><table class="pc-tbl cc-tbl"><thead>${head}</thead><tbody>${rows}${total}${sell}</tbody></table></div>`
            + `<p class="pb-help">Auction prices are market prices (the average of the cheapest 15% listed); a reagent a vendor sells`
            + ` for less uses the vendor's price (per item, for items vendors sell in stacks). The cut: 5% at Alliance and Horde, 15% at Blackwater.`
            + `${d.made ? " Vendors for: what a vendor pays for it, from the game's data (no cut)." : ""}</p>`;
    }

    body.innerHTML = '<p class="muted">Loading live prices…</p>';
    document.addEventListener(PLAY_EVENT, () => {
        choice = currentChoice();
        draw();
    });
    draw();
}

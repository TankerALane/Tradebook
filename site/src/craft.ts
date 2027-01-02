// Craft cost calculator on recipe pages: <section class="craft-calc" data-calc='{...}'>, written by
// scripts/build_site.py. First the result per house (cost, what you keep, profit), then the sums: each
// reagent at the cheaper of its vendor price and the house's market price, the total, what the made
// items sell for, what you keep after the house's cut. The sums are in craftcalc.ts; below it, the
// cost and profit over time (craftchart.ts) and the made item's price history (chart.ts).

import { housePrices, type Price } from "./api.ts";
import { createChart, type PriceChart } from "./chart.ts";
import { calcItems, column, type CalcData, type Column } from "./craftcalc.ts";
import { createCraftChart, type CraftChart } from "./craftchart.ts";
import { CUT, MARKET_EVENT, STORE_SHOWN, currentChoice, houseButtons, houseKey, save, toggled, type House, type Region } from "./houses.ts";
import { esc, infoHtml } from "./html.ts";
import { moneyHtml, moneyText } from "./money.ts";
import { labelHtml, MARKET_PRICE_TEXT, noPricesText, OFFLINE_TEXT, regionStatus, shortHistory, updatedAt, type Status } from "./status.ts";

function signed(c: number): string {
    return c < 0 ? `<span class="cc-loss">−${moneyHtml(-c)}</span>` : `<span class="cc-gain">+${moneyHtml(c)}</span>`;
}

const CALC_TEXT = `${MARKET_PRICE_TEXT} A reagent a vendor sells for less uses the vendor's price. `
    + "The cut is 5% at Alliance and Horde, 15% at Blackwater. A vendor takes no cut.";

export function initCraft(box: HTMLElement): void {
    let d: CalcData;
    try {
        d = JSON.parse(box.dataset.calc ?? "");
    } catch {
        return;
    }
    const controls = box.querySelector<HTMLElement>(".cc-controls");
    const body = box.querySelector<HTMLElement>(".cc-body");
    const label = box.querySelector<HTMLElement>(".market-label");
    if (!controls || !body || !label || !d.reagents?.length) return;
    box.querySelector("h2")?.insertAdjacentHTML("afterend", infoHtml("How cost and profit are worked out", CALC_TEXT));
    let choice = currentChoice();
    const items = calcItems(d);
    const charts = document.createElement("div");
    box.append(charts);
    const overTime: CraftChart = createCraftChart(charts, d, items);
    let madeChart: PriceChart | null = null;
    const got = new Map<House, Record<string, Price> | null>(); // null: the server didn't answer
    const asked = new Set<House>();
    const status = new Map<Region, Status | null>();

    function ask(): void {
        const region = choice.market.region;
        if (!status.has(region)) {
            regionStatus(region).then((st) => status.set(region, st), () => status.set(region, null)).then(draw);
        }
        for (const h of choice.shown) {
            if (asked.has(h)) continue;
            asked.add(h);
            housePrices(h, items).then((p) => got.set(h, p), () => {
                got.set(h, null);
                asked.delete(h);
            }).then(draw);
        }
        draw();
    }

    function draw(): void {
        const region = choice.market.region, houses = choice.shown, st = status.get(region), now = Date.now() / 1000;
        controls!.innerHTML = houseButtons(choice.houses, (h) => houses.includes(h));
        label!.innerHTML = labelHtml(choice.market, houses, st, now);
        charts.hidden = true;
        if (houses.every((h) => got.get(h) === null)) {
            body!.innerHTML = `<p class="muted">${OFFLINE_TEXT}</p>`;
            return;
        }
        if (st && updatedAt(st, choice.houses) === null) {
            body!.innerHTML = `<p class="muted">${noPricesText(region)}.</p>`;
            return;
        }
        if (st === undefined || houses.every((h) => !got.has(h))) {
            body!.innerHTML = '<p class="muted">Loading prices…</p>';
            return;
        }
        const cols = houses.map((h) => {
            const p = got.get(h);
            return p ? column(d, p, CUT[h.faction]) : null;
        });
        const waiting = (h: House) => `<span class="muted">${got.get(h) === null ? "offline" : "…"}</span>`;
        const n = d.count ? (d.count[0] === d.count[1] ? `${d.count[0]}` : `about ${(d.count[0] + d.count[1]) / 2}`) : "";
        const most = (c: Column, v: number | null, none: string) =>
            v === null ? `<span class="muted">${none}</span>` : `${c.unpriced ? '<span class="muted">at most</span> ' : ""}${signed(v)}`;
        const costHtml = (c: Column) => `${c.unpriced ? '<span class="muted">at least</span> ' : ""}${moneyHtml(c.total)}`;

        // The result, one card per house.
        const cards = houses.map((h, k) => {
            const c = cols[k];
            const line = (name: string, v: string) => `<div class="cc-line"><dt>${name}</dt><dd>${v}</dd></div>`;
            return `<div class="pb-card ${h.faction.toLowerCase()}"><div class="pb-house">${h.faction}${h === choice.mine ? ' <span class="tag">Your house</span>' : ""}</div>`
                + (c ? `<dl class="cc-sum-list">${line("Cost", costHtml(c))}${d.made ? line("Auction profit", most(c, c.profit, "none listed"))
                    + (d.vendorSell ? line("Vendor profit", most(c, c.vendorProfit, "–")) : "") : ""}</dl>` : `<p>${waiting(h)}</p>`) + "</div>";
        }).join("");

        // The sums behind it.
        const cell = (k: number, f: (c: Column) => string) => `<td class="num">${cols[k] ? f(cols[k]!) : waiting(houses[k])}</td>`;
        const row = (cls: string, name: string, f: (c: Column, h: House) => string) =>
            `<tr${cls ? ` class="${cls}"` : ""}><th scope="row">${name}</th>${houses.map((h, k) => cell(k, (c) => f(c, h))).join("")}</tr>`;
        const head = `<tr><th scope="col">Reagent</th>${houses.map((h) =>
            `<th scope="col" class="num"><span class="pc-swatch" style="background:var(--${h.faction.toLowerCase()})"></span>${h.faction}</th>`).join("")}</tr>`;
        const rows = d.reagents.map((r, i) => row("", `${r.icon ? `<img class="icon" src="${esc(r.icon)}" width="18" height="18" alt="" loading="lazy"> ` : ""}`
            + `<a class="q${r.q}" href="${esc(r.href)}">${esc(r.name)}</a> <span class="muted">× ${r.qty}</span>`
            + (r.vendorStack ? `<div class="muted">Vendors sell ${r.vendorStack[0]} for ${moneyText(r.vendorStack[1])}</div>` : ""),
        (c) => c.source[i] === null ? '<span class="muted">no price</span>'
            : `${moneyHtml(c.cost[i])}${c.source[i] === "vendor" ? ' <span class="tag">vendor</span>' : ""}`)).join("")
            + row("cc-sum", "Total cost", costHtml);
        const sell = d.made && d.count
            ? row("", `Sells for <span class="muted">(${n} made)</span>`, (c) => c.sells === null ? '<span class="muted">none listed</span>' : moneyHtml(c.sells))
                + row("", "You keep after the cut", (c, h) => c.keep === null ? "–" : `${moneyHtml(c.keep)} <span class="muted">−${Math.round(CUT[h.faction] * 100)}%</span>`)
                + row("cc-sum", "Auction profit", (c) => most(c, c.profit, "–"))
                + (d.vendorSell ? row("", `Vendor pays <span class="muted">(${n} made)</span>`, (c) => c.vendor === null ? "–" : moneyHtml(c.vendor))
                    + row("cc-sum", "Vendor profit", (c) => most(c, c.vendorProfit, "–")) : "")
            : "";
        body!.innerHTML = `<div class="pb-grid">${cards}</div>`
            + `<div class="scroll-x"><table class="plain cc-tbl"><thead>${head}</thead><tbody>${rows}${sell}</tbody></table></div>`;

        // The charts once every house shown has its prices.
        if (!houses.every((h) => got.get(h))) return;
        charts.hidden = false;
        const note = shortHistory(choice.market, st, now);
        overTime.update(houses, new Map(houses.map((h) => [houseKey(h), got.get(h)!])), note);
        if (d.made) {
            madeChart = madeChart ?? createChart(charts, d.made, `Price history: ${d.madeName ?? "the item made"}`);
            madeChart.update(houses, houses.map((h) => {
                const p = got.get(h)![String(d.made)];
                return p ? { ...p, house: houseKey(h) } : { house: houseKey(h), min: 0, market: 0, quantity: 0 } as Price;
            }), note);
        }
    }

    controls.addEventListener("click", (e) => {
        const key = (e.target as Element).closest<HTMLElement>("button[data-house]")?.dataset.house;
        const h = choice.houses.find((x) => houseKey(x) === key);
        if (!h) return;
        save(STORE_SHOWN, toggled(choice.shown, h));
        choice = currentChoice();
        ask();
        controls.querySelector<HTMLButtonElement>(`button[data-house="${key}"]`)?.focus();
    });
    document.addEventListener(MARKET_EVENT, () => {
        choice = currentChoice();
        ask();
    });
    ask();
}

// "Cost to make and auction price after the cut, over time" under the craft calculator (recipe pages). Per
// house shown: a solid line for what the made items fetch after the cut and a dashed line for the
// cost of the reagents (each at the cheaper of vendor and auction, like the calculator), in the
// house's colour. The gap between them is the profit; hover or the table shows it.

import uPlot from "uplot";
import { itemHistory, type Price } from "./api.ts";
import { esc, axes, fitWidth, HOUSE_COLORS, moneyY, placeTip, rangeButtons, rangeFrom, savedRange, startNote, when, xScale } from "./chart.ts";
import { craftSeries, type CalcData, type CraftSeries } from "./craftcalc.ts";
import { merge, rowIndex, type Now, type Range } from "./history.ts";
import { CUT, houseKey, type House } from "./houses.ts";
import { axisMoney, moneyHtml, moneyText } from "./money.ts";

export interface CraftChart {
    // current: each house's current prices (item id -> price), from the calculator.
    update(houses: readonly House[], current: ReadonlyMap<string, Record<string, Price>>): void;
}

function signed(c: number): string {
    return c < 0 ? `<span class="cc-loss">−${moneyHtml(-c)}</span>` : `<span class="cc-gain">+${moneyHtml(c)}</span>`;
}

export function createCraftChart(box: HTMLElement, d: CalcData, items: readonly number[]): CraftChart {
    const sells = d.made !== undefined;
    // What a vendor pays for the items one craft makes (it never changes).
    const vendor = d.vendorSell && d.count ? Math.floor(d.vendorSell * (d.count[0] + d.count[1]) / 2 + 0.5) : null;
    const root = document.createElement("div");
    root.className = "pc";
    root.innerHTML = `<div class="pc-top"><h3 class="pc-title">${sells ? "Cost to make and auction price after the cut, over time" : "Cost to make, over time"}</h3>`
        + `<div class="pc-ranges" role="group" aria-label="Time range"></div></div>`
        + `<div class="pc-legend"></div><div class="pc-plot"></div>`
        + `<div class="pc-tip" hidden></div><p class="pc-msg" hidden></p>`
        + `<details class="pc-table"><summary>Show as a table</summary><div class="pc-table-body"></div></details>`;
    box.appendChild(root);
    const $ = <T extends HTMLElement>(sel: string) => root.querySelector<T>(sel)!;
    const plotEl = $(".pc-plot"), tip = $(".pc-tip"), msg = $(".pc-msg"), legend = $(".pc-legend");
    let range: Range = savedRange();
    let houses: House[] = [];
    let current: ReadonlyMap<string, Record<string, Price>> = new Map();
    let plot: uPlot | null = null;
    let drawn: CraftSeries | null = null;
    let ask = 0;

    function load_(): void {
        const mine = ++ask;
        const hs = houses.slice();
        msg.hidden = false;
        msg.textContent = "Loading price history…";
        const asks = hs.flatMap((h) => items.map((id) => itemHistory(id, houseKey(h), range)));
        Promise.all(asks).then((list) => {
            if (mine !== ask) return;
            const now = Math.floor(Date.now() / 1000);
            const cur = hs.flatMap((h) => items.map((id): Now | null => {
                const p = current.get(houseKey(h))?.[String(id)];
                return p && p.quantity > 0 ? { min: p.min, market: p.market, quantity: p.quantity } : null;
            }));
            const series = craftSeries(d, items, hs.map((h) => CUT[h.faction]), merge(list, cur, now));
            draw(series, rangeFrom(range, now, list.map((h) => h.from)), now);
        }, () => {
            if (mine !== ask) return;
            clear();
            msg.hidden = false;
            msg.textContent = "Live prices are offline right now.";
        });
    }

    function clear(): void {
        plot?.destroy();
        plot = null;
        drawn = null;
        tip.hidden = true;
        $(".pc-table-body").innerHTML = "";
    }

    function draw(c: CraftSeries, from: number | null, now: number): void {
        clear();
        const has = (i: number) => c.cost.some((s) => s[i] !== null) || c.keep.some((s) => s[i] !== null);
        if (!c.t.some((_t, i) => has(i))) {
            msg.hidden = false;
            msg.textContent = range === "all" ? "No daily history for these items yet." : "No prices in this time range.";
            legend.innerHTML = "";
            return;
        }
        drawn = c;
        const daily = range === "all";
        const notes = [startNote(c.t, has, from)];
        if (c.cost.some((s) => s.some((v, i) => v === null && has(i)))) notes.push("The cost line has gaps where a reagent had no price.");
        msg.hidden = !notes.some(Boolean);
        msg.textContent = notes.filter(Boolean).join(" ");
        legend.innerHTML = (houses.length > 1 ? houses.map((h) =>
            `<span class="pc-key"><span class="pc-swatch" style="background:${HOUSE_COLORS[h.faction]}"></span>${esc(h.faction)}</span>`).join("") : "")
            + (sells ? '<span class="pc-key"><span class="pc-swatch pc-solid"></span>auction, after the cut</span>'
                + '<span class="pc-key"><span class="pc-dash"></span>cost to make</span>' : "");
        const step = daily ? undefined : uPlot.paths.stepped!({ align: 1 });
        const series: uPlot.Series[] = [{}];
        const data: (number | null)[][] = [c.t];
        houses.forEach((h, k) => {
            const color = HOUSE_COLORS[h.faction];
            if (sells) {
                series.push({ label: `${h.faction} auction after the cut`, stroke: color, width: 2, paths: step, points: { show: daily, size: 5 } });
                data.push(c.keep[k]);
            }
            series.push({ label: `${h.faction} cost`, stroke: color, width: 1.5, dash: sells ? [5, 4] : undefined, paths: step,
                points: { show: daily, size: 5 } });
            data.push(c.cost[k]);
        });
        plot = new uPlot({
            width: Math.max(260, plotEl.clientWidth || root.clientWidth), height: 220, padding: [10, 22, 0, 0],
            legend: { show: false }, series,
            cursor: { points: { size: 8 }, drag: { x: false, y: false } },
            scales: { x: xScale(from, now), y: moneyY },
            axes: axes(axisMoney, true),
            hooks: { setCursor: [(u) => showTip(u)] },
        }, data as uPlot.AlignedData, plotEl);
        tableView(c, daily);
    }

    function tipText(cost: number | null, keep: number | null): string {
        const parts: string[] = [];
        if (sells) parts.push(keep === null ? '<span class="muted">none listed</span>' : `<span class="muted">auction</span> ${moneyHtml(keep)}`);
        parts.push(cost === null ? '<span class="muted">cost unknown</span>' : `<span class="muted">cost</span> ${moneyHtml(cost)}`);
        if (sells && cost !== null && keep !== null) parts.push(`<span class="muted">profit</span> ${signed(keep - cost)}`);
        if (vendor !== null && cost !== null) parts.push(`<span class="muted">vendor profit</span> ${signed(vendor - cost)}`);
        return parts.join(" · ");
    }

    function showTip(u: uPlot): void {
        const i = u.cursor.idx;
        if (i === null || i === undefined || !drawn || u.cursor.left === undefined || u.cursor.left < 0) {
            tip.hidden = true;
            return;
        }
        const c = drawn;
        const daily = range === "all";
        const isNow = i === c.t.length - 1;
        const rows = houses.map((h, k) => `<div class="pc-tip-row"><span class="pc-swatch" style="background:${HOUSE_COLORS[h.faction]}"></span>`
            + `<span class="pc-tip-house">${esc(h.faction)}</span> ${tipText(c.cost[k][i], c.keep[k][i])}</div>`).join("");
        tip.innerHTML = `<div class="pc-tip-when">${isNow ? "Now" : esc(when(c.t[i], daily))}${daily && !isNow ? " (day average)" : ""}</div>${rows}`;
        tip.hidden = false;
        placeTip(tip, root, u);
    }

    // One group of columns per house: auction after the cut, cost, auction profit, vendor profit (just the cost for enchants).
    function tableView(c: CraftSeries, daily: boolean): void {
        const idx = rowIndex(c.t);
        const perDay = daily || idx.length < c.t.length / 2;
        const last = c.t.length - 1;
        const subs = sells ? ["Auction", "Cost", "Auction profit", ...(vendor !== null ? ["Vendor profit"] : [])] : ["Cost to make"];
        const none = (t: string) => `<span class="muted">${t}</span>`;
        const head = `<tr><th scope="col" rowspan="2">${perDay ? "Day" : "Time"}</th>${houses.map((h) =>
            `<th scope="colgroup" colspan="${subs.length}" class="cct-house"><span class="pc-swatch" style="background:${HOUSE_COLORS[h.faction]}"></span>${esc(h.faction)}</th>`).join("")}</tr>`
            + `<tr class="cct-sub">${houses.map(() => subs.map((t, j) => `<th scope="col"${j === 0 ? ' class="cct-first"' : ""}>${t}</th>`).join("")).join("")}</tr>`;
        const body = idx.map((i) => `<tr><th scope="row">${i === last ? "Now" : esc(when(c.t[i], daily))}</th>`
            + houses.map((_h, k) => {
                const cost = c.cost[k][i], keep = c.keep[k][i];
                const costTd = cost === null ? none("no price") : moneyHtml(cost);
                if (!sells) return `<td class="cct-first">${costTd}</td>`;
                return `<td class="cct-first">${keep === null ? none("none listed") : moneyHtml(keep)}</td><td>${costTd}</td>`
                    + `<td>${cost !== null && keep !== null ? signed(keep - cost) : none("–")}</td>`
                    + (vendor !== null ? `<td>${cost !== null ? signed(vendor - cost) : none("–")}</td>` : "");
            }).join("") + "</tr>").join("");
        const tb = $(".pc-table-body");
        tb.innerHTML = `<p class="pc-table-note">${sells ? `Auction = the auction price after the cut. Cost = the cost to make. Auction profit = auction less cost${vendor !== null ? `; vendor profit = what a vendor pays (${moneyText(vendor)}) less cost` : ""}` : "The cost to make"}`
            + `. ${daily ? "One row per day" : "A row for each change"}, newest first.</p>`
            + `<div class="pc-table-wrap"><table class="pc-tbl cct"><thead>${head}</thead><tbody>${body}</tbody></table></div>`;
        stickSub();
    }

    // The second header row sticks just under the first.
    function stickSub(): void {
        const first = root.querySelector<HTMLElement>(".cct thead tr");
        const h = first?.offsetHeight ?? 0;
        if (h) root.querySelectorAll<HTMLElement>(".cct-sub th").forEach((th) => { th.style.top = `${h}px`; });
    }
    $(".pc-table").addEventListener("toggle", stickSub);

    fitWidth(root, plotEl, () => (plot ? [plot] : []));
    root.addEventListener("mouseleave", () => { tip.hidden = true; });
    rangeButtons($(".pc-ranges"), range, (r) => { range = r; load_(); });

    return {
        update(hs, cur) {
            const same = hs.length === houses.length && hs.every((h, i) => h === houses[i]);
            current = cur;
            if (same && drawn) return;
            houses = hs.slice();
            load_();
        },
    };
}

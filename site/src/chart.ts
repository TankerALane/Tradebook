// Price history chart under the price box (uPlot). One line per house shown in the box (market
// price, step line), an optional lowest-price line (dashed, same colour), and a small "Listed"
// chart below on its own axis (never a second axis on the price chart). Hover or tap shows the
// exact values; a table view lists them too. Colours: HOUSE_COLORS (checked for colour-blind
// readers against the panel, docs/PLAN.md).

import uPlot from "uplot";
import "uplot/dist/uPlot.min.css";
import { itemHistory, type Price } from "./api.ts";
import { merge, tableRows, RANGES, type Merged, type Range } from "./history.ts";
import { esc } from "./html.ts";
import { houseKey, load, save, type House } from "./houses.ts";
import { axisMoney, moneyHtml } from "./money.ts";

export const HOUSE_COLORS: Record<string, string> = { Alliance: "#4a9eff", Horde: "#ff5a4a", Blackwater: "#00a888" };
const AXIS = "#9FB3C4";
const GRID = "rgba(159, 179, 196, 0.12)";
const STORE_RANGE = "tradebook.range";
const STORE_MIN = "tradebook.showLowest";
const RANGE_DAYS: Record<Range, number | null> = { "24h": 1, "7d": 7, "30d": 30, "90d": 90, all: null };
// Time labels no finer than an hour (Blizzard's refresh), then wider steps as the range grows.
const TIME_INCRS = [3600, 2 * 3600, 3 * 3600, 6 * 3600, 12 * 3600, 86400, 2 * 86400, 7 * 86400, 14 * 86400, 30 * 86400, 91 * 86400, 182 * 86400, 365 * 86400];
const RANGE_TEXT: Record<Range, string> = { "24h": "24 h", "7d": "7 days", "30d": "30 days", "90d": "90 days", all: "All" };

export function when(t: number, daily: boolean): string {
    const d = new Date(t * 1000);
    return daily ? d.toLocaleDateString(undefined, { month: "short", day: "numeric", year: "numeric" })
        : d.toLocaleString(undefined, { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" });
}

// ---- Shared by the item chart and the craft chart (craftchart.ts) ----

export function savedRange(): Range {
    const r = load(STORE_RANGE) ?? "";
    return (RANGES as string[]).includes(r) ? r as Range : "7d";
}

// The range buttons; pick() is called with the new range (already saved for the next page).
export function rangeButtons(el: HTMLElement, current: Range, pick: (r: Range) => void): void {
    el.innerHTML = RANGES.map((r) => `<button type="button" class="pc-range" data-range="${r}" aria-pressed="${r === current}">${RANGE_TEXT[r]}</button>`).join("");
    el.querySelectorAll<HTMLButtonElement>("button").forEach((b) => b.addEventListener("click", () => {
        const r = b.dataset.range as Range;
        save(STORE_RANGE, r);
        rangeButtons(el, r, pick);
        el.querySelector<HTMLButtonElement>(`[data-range="${r}"]`)?.focus();
        pick(r);
    }));
}

// Where the x axis starts: the range picked (or the first day for "all"), even before history.
export function rangeFrom(range: Range, now: number, froms: readonly (number | undefined)[]): number | null {
    const days = RANGE_DAYS[range];
    return days === null ? null : Math.min(now - days * 86400, ...froms.map((f) => f ?? Infinity));
}

// "History starts …" when the first value comes well after the start of the range.
export function startNote(t: readonly number[], has: (i: number) => boolean, from: number | null): string | null {
    const first = t.findIndex((_t, i) => has(i));
    return from !== null && first >= 0 && t[first] - from > 2 * 3600 ? `History starts ${when(t[first], false)}.` : null;
}

export function xScale(from: number | null, now: number): uPlot.Scale {
    return { time: true, range: (_u, lo, hi) => [from ?? lo, Math.max(hi, now)] };
}

export function axes(yFmt: (v: number) => string, times: boolean): uPlot.Axis[] {
    return [
        { stroke: AXIS, grid: { stroke: GRID, width: 1 }, ticks: { show: false }, show: times, incrs: TIME_INCRS, space: 60 },
        { stroke: AXIS, grid: { stroke: GRID, width: 1 }, ticks: { show: false }, size: 64, values: (_u, vals) => vals.map(yFmt) },
    ];
}

export const moneyY: uPlot.Scale = { range: (_u, lo, hi) => [Math.max(0, lo - (hi - lo) * 0.1), hi + (hi - lo) * 0.1 + 1] };

// Puts the tooltip next to the cursor, inside root.
export function placeTip(tip: HTMLElement, root: HTMLElement, u: uPlot): void {
    const over = u.over.getBoundingClientRect(), host = root.getBoundingClientRect();
    const x = over.left - host.left + (u.cursor.left ?? 0);
    const y = over.top - host.top + (u.cursor.top ?? 0);
    const w = tip.offsetWidth;
    tip.style.left = `${Math.min(Math.max(0, x + 14 + w > host.width ? x - w - 14 : x + 14), Math.max(0, host.width - w))}px`;
    tip.style.top = `${Math.max(0, y - tip.offsetHeight - 10)}px`;
}

// Keeps the charts as wide as their box.
export function fitWidth(root: HTMLElement, plotEl: HTMLElement, plots: () => uPlot[]): void {
    let timer = 0;
    new ResizeObserver(() => {
        window.clearTimeout(timer);
        timer = window.setTimeout(() => {
            const w = Math.max(260, plotEl.clientWidth || root.clientWidth);
            plots().forEach((p) => p.setSize({ width: w, height: p.height }));
        }, 100);
    }).observe(root);
}

export interface PriceChart {
    // note: said beside the chart (a region with little history so far).
    update(houses: readonly House[], prices: readonly Price[] | null, note?: string | null): void;
}

export function createChart(box: HTMLElement, item: number, title = "Price history"): PriceChart {
    const root = document.createElement("div");
    root.className = "pc";
    root.innerHTML = `<div class="pc-top"><h3 class="pc-title">${esc(title)}</h3>`
        + `<div class="pc-ranges" role="group" aria-label="Time range"></div>`
        + `<label class="pc-check"><input type="checkbox" data-pc-min> Lowest price</label></div>`
        + `<p class="pc-short" hidden></p><div class="pc-legend"></div><div class="pc-plot"></div><div class="pc-qty-label">Listed</div><div class="pc-qty"></div>`
        + `<div class="pc-tip" hidden></div><p class="pc-msg" hidden></p>`
        + `<details class="pc-table"><summary>Show as a table</summary><div class="pc-table-body"></div></details>`;
    box.appendChild(root);
    const $ = <T extends HTMLElement>(sel: string) => root.querySelector<T>(sel)!;
    const plotEl = $(".pc-plot"), qtyEl = $(".pc-qty"), tip = $(".pc-tip"), msg = $(".pc-msg"), legend = $(".pc-legend");
    let range = savedRange();
    let showMin = load(STORE_MIN) === "1";
    let houses: House[] = [];
    let current: readonly Price[] | null = null;
    let plots: uPlot[] = [];
    let drawn: Merged | null = null;
    let span: [number | null, number] = [null, 0];
    let ask = 0;
    let daily = false; // the server answers long ranges with one value per day

    const minBox = $<HTMLInputElement>("[data-pc-min]");
    minBox.checked = showMin;
    minBox.addEventListener("change", () => {
        showMin = minBox.checked;
        save(STORE_MIN, showMin ? "1" : null);
        if (drawn) draw(drawn, span[0], span[1]);
    });

    function load_(): void {
        const mine = ++ask;
        const hs = houses.slice();
        msg.hidden = false;
        msg.textContent = "Loading price history…";
        Promise.all(hs.map((h) => itemHistory(item, h, range))).then((list) => {
            if (mine !== ask) return;
            const now = Math.floor(Date.now() / 1000);
            const cur = hs.map((h) => {
                if (!current) return undefined;
                const p = current.find((x) => x.house === houseKey(h));
                return p ? { min: p.min, market: p.market, quantity: p.quantity } : null;
            });
            daily = list.some((h) => h.resolution === "daily");
            draw(merge(list, cur, now), rangeFrom(range, now, list.map((h) => h.from)), now);
        }, () => {
            if (mine !== ask) return;
            clear();
            msg.hidden = false;
            msg.textContent = "Price history didn't load. Try again in a minute.";
        });
    }

    function clear(): void {
        plots.forEach((p) => p.destroy());
        plots = [];
        drawn = null;
        tip.hidden = true;
        $(".pc-table-body").innerHTML = "";
    }

    function draw(m: Merged, from: number | null, now: number): void {
        clear();
        drawn = m;
        span = [from, now];
        const anyPrice = m.market.some((s) => s.some((v) => v !== null));
        if (!anyPrice) {
            msg.hidden = false;
            msg.textContent = range === "all" ? "No daily history for this item yet." : "No prices in this time range.";
            legend.innerHTML = "";
            return;
        }
        // The whole range picked, even where there's no history yet (said under the chart).
        const note = startNote(m.t, (i) => m.market.some((s) => s[i] !== null), from);
        msg.hidden = !note;
        msg.textContent = note ?? "";
        legend.innerHTML = houses.length > 1 ? houses.map((h) =>
            `<span class="pc-key"><span class="pc-swatch" style="background:${HOUSE_COLORS[h.faction]}"></span>${esc(h.faction)}</span>`).join("")
            + (showMin ? '<span class="pc-key"><span class="pc-dash"></span>lowest</span>' : "") : "";
        const width = Math.max(260, plotEl.clientWidth || root.clientWidth);
        const step = daily ? undefined : uPlot.paths.stepped!({ align: 1 });
        const priceSeries: uPlot.Series[] = [{}];
        const data: (number | null)[][] = [m.t];
        houses.forEach((h, k) => {
            const color = HOUSE_COLORS[h.faction];
            priceSeries.push({ label: `${h.faction} market`, stroke: color, width: 2, paths: step, points: { show: daily, size: 5 }, spanGaps: false });
            data.push(m.market[k]);
            if (showMin) {
                priceSeries.push({ label: `${h.faction} lowest`, stroke: color, width: 1.5, dash: [5, 4], paths: step, points: { show: false } });
                data.push(m.min[k]);
            }
        });
        const sync = uPlot.sync(`pc-${item}`);
        const cursor: uPlot.Cursor = { sync: { key: sync.key }, points: { size: 8 }, drag: { x: false, y: false } };
        // Time labels once, under the Listed chart; both charts share the x scale and cursor.
        const price = new uPlot({
            width, height: 200, padding: [10, 22, 0, 0], legend: { show: false }, cursor, series: priceSeries,
            scales: { x: xScale(from, now), y: moneyY },
            axes: axes(axisMoney, false),
            hooks: { setCursor: [(u) => showTip(u)] },
        }, data as uPlot.AlignedData, plotEl);
        const qtySeries: uPlot.Series[] = [{}];
        const qdata: (number | null)[][] = [m.t];
        houses.forEach((h, k) => {
            const color = HOUSE_COLORS[h.faction];
            qtySeries.push({ label: `${h.faction} listed`, stroke: color, width: 1.5, fill: houses.length === 1 ? color + "33" : undefined,
                paths: step, points: { show: false } });
            qdata.push(m.qty[k]);
        });
        const qty = new uPlot({
            width, height: 130, padding: [6, 22, 0, 0], legend: { show: false }, cursor, series: qtySeries,
            scales: { x: xScale(from, now), y: { range: (_u, _lo, hi) => [0, Math.max(1, hi * 1.1)] } },
            axes: axes((v) => (v >= 1000 ? `${Math.round(v / 100) / 10}k` : String(Math.round(v))), true),
            hooks: { setCursor: [(u) => showTip(u)] },
        }, qdata as uPlot.AlignedData, qtyEl);
        plots = [price, qty];
        tableView(m);
    }

    // null price + no quantity = before the first record ("–"); quantity 0 = not on sale then.
    function noPrice(q: number | null | undefined): string {
        return q === null || q === undefined ? '<span class="muted" title="No history yet">–</span>' : '<span class="muted">none listed</span>';
    }

    function showTip(u: uPlot): void {
        const i = u.cursor.idx;
        if (i === null || i === undefined || !drawn || u.cursor.left === undefined || u.cursor.left < 0) {
            tip.hidden = true;
            return;
        }
        const m = drawn;
        const isNow = i === m.t.length - 1;
        const rows = houses.map((h, k) => {
            const mk = m.market[k][i], mn = m.min[k][i], q = m.qty[k][i];
            const val = mk === null ? noPrice(q)
                : `${moneyHtml(mk)}${showMin && mn !== null ? ` <span class="muted">lowest</span> ${moneyHtml(mn)}` : ""}`;
            return `<div class="pc-tip-row"><span class="pc-swatch" style="background:${HOUSE_COLORS[h.faction]}"></span>`
                + `<span class="pc-tip-house">${esc(h.faction)}</span> ${val}${q ? ` <span class="muted">· ${q.toLocaleString("en-US")} listed</span>` : ""}</div>`;
        }).join("");
        tip.innerHTML = `<div class="pc-tip-when">${isNow ? "Now" : esc(when(m.t[i], daily))}${daily && !isNow ? " (day average)" : ""}</div>${rows}`;
        tip.hidden = false;
        placeTip(tip, root, u);
    }

    function tableView(m: Merged): void {
        const rows = tableRows(m);
        const perDay = daily || rows.length < m.t.length / 2;
        const head = `<tr><th scope="col">${perDay ? "Day" : "Time"}</th>${houses.map((h) =>
            `<th scope="col"><span class="pc-swatch" style="background:${HOUSE_COLORS[h.faction]}"></span>${esc(h.faction)}</th>`).join("")}</tr>`;
        const last = m.t[m.t.length - 1];
        const body = rows.map((r) => `<tr><th scope="row">${r.t === last ? "Now" : esc(when(r.t, daily))}</th>`
            + houses.map((_h, k) => {
                const mk = r.market[k];
                if (mk === null) return `<td>${noPrice(r.qty[k])}</td>`;
                return `<td><span class="pc-price">${moneyHtml(mk)}</span><span class="pc-q">${(r.qty[k] ?? 0).toLocaleString("en-US")} listed</span></td>`;
            }).join("") + "</tr>").join("");
        $(".pc-table-body").innerHTML = `<div class="pc-table-wrap"><table class="pc-tbl"><thead>${head}</thead><tbody>${body}</tbody></table></div>`;
    }

    fitWidth(root, plotEl, () => plots);
    root.addEventListener("mouseleave", () => { tip.hidden = true; });
    rangeButtons($(".pc-ranges"), range, (r) => { range = r; load_(); });

    return {
        update(hs, prices, note) {
            const short = $(".pc-short");
            short.textContent = note ?? "";
            short.hidden = !note;
            const same = hs.length === houses.length && hs.every((h, i) => h === houses[i]);
            current = prices;
            if (same && drawn) return;
            houses = hs.slice();
            load_();
        },
    };
}


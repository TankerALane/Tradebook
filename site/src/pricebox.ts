// The price box on item pages: <section class="price-box" data-item="2589">, written by
// scripts/build_site.py. Without JavaScript it keeps its "needs JavaScript" line.

import { itemPrices, type Price } from "./api.ts";
import { createChart, type PriceChart } from "./chart.ts";
import { agoText, OLD_AFTER_S } from "./age.ts";
import { blackwaterNotes, extremes } from "./compare.ts";
import {
    PLAY_EVENT, SITE_HOUSES, STORE_SHOWN, compareHouse, currentChoice, houseKey, save, toggled,
    type Choice, type House,
} from "./houses.ts";
import { moneyHtml, moneyText } from "./money.ts";

export const OFFLINE_TEXT = "Live prices are offline right now.";
// A house shown by its set's pattern, not yet matched by a scan in game (docs/research/ah_ingame.md).
export const UNCONFIRMED = "Matched to this play type by pattern, not yet checked in game";

function esc(s: string): string {
    return s.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
}

function ageHtml(p: Price): string {
    const t = p.seen_at ?? p.updated_at;
    if (!t) return "&nbsp;";
    const age = Date.now() / 1000 - t;
    return `<span class="${age > OLD_AFTER_S ? "pb-old" : ""}">updated ${agoText(age)}</span>`;
}

// One card: house name (+ tags), then always the same three lines so cards line up.
function cardHtml(h: House, p: Price | undefined, mine: boolean, marks: { cheapest: string[]; dearest: string[] }): string {
    const key = houseKey(h);
    const tags: string[] = [];
    if (mine) tags.push('<span class="pb-tag mine">Your house</span>');
    if (marks.cheapest.includes(key)) tags.push('<span class="pb-tag cheapest">Cheapest</span>');
    else if (marks.dearest.includes(key)) tags.push('<span class="pb-tag">Most expensive</span>');
    if (!h.confirmed) tags.push(`<span class="pb-tag" title="${UNCONFIRMED}">Not confirmed</span>`);
    const name = h.faction;
    // Tags get their own line on every card (empty or not) so the values line up across cards.
    const head = `<div class="pb-house">${esc(name)}</div><div class="pb-tags">${tags.join("") || "&nbsp;"}</div>`;
    let lines: string;
    if (p && p.quantity > 0 && p.market > 0) {
        lines = `<div class="pb-market" aria-label="Market price ${moneyText(p.market)}">${moneyHtml(p.market)}</div>`
            + `<div class="pb-line">lowest ${moneyHtml(p.min)} · ${p.quantity.toLocaleString("en-US")} listed</div>`
            + `<div class="pb-line">${ageHtml(p)}</div>`;
    } else if (p && p.market > 0) {
        lines = `<div class="pb-market pb-none">None listed</div>`
            + `<div class="pb-line">last price ${moneyHtml(p.market)}</div><div class="pb-line">${ageHtml(p)}</div>`;
    } else {
        lines = `<div class="pb-market pb-none">None listed</div><div class="pb-line">&nbsp;</div><div class="pb-line">&nbsp;</div>`;
    }
    return `<div class="pb-card ${h.faction.toLowerCase()}${mine ? " is-mine" : ""}">${head}${lines}</div>`;
}

// PURE apart from the clock. The box's body for the prices the server returned.
export function bodyHtml(choice: Choice, prices: readonly Price[]): string {
    const by = new Map(prices.map((p) => [p.house, p]));
    const marks = extremes(choice.shown.map((h) => by.get(houseKey(h))).filter((p): p is Price => !!p));
    const out: string[] = [];
    if (!choice.saved && !choice.mine) out.push('<p class="pb-pick">Choose which houses to show above; Tradebook remembers it.</p>');
    out.push(`<div class="pb-grid">${choice.shown.map((h) => cardHtml(h, by.get(houseKey(h)), h === choice.mine, marks)).join("")}</div>`);
    out.push('<p class="pb-help">Market price: the average of the cheapest 15% listed.</p>');
    const base = compareHouse(choice);
    if (base) {
        const bw = SITE_HOUSES.find((h) => h.ruleset === base.ruleset && h.faction === "Blackwater");
        const n = blackwaterNotes(by.get(houseKey(base)), bw && by.get(houseKey(bw)));
        const notes: string[] = [];
        if (n.buy) notes.push(`Blackwater is ${n.buy}% cheaper to buy than ${esc(base.faction)}.`);
        if (n.sell) notes.push(`Selling at Blackwater pays ${n.sell}% more than ${esc(base.faction)}, even after its 15% cut.`);
        if (notes.length) out.push(`<p class="pb-note">${notes.join(" ")} <a href="/blackwater/">Where it is</a></p>`);
    }
    return out.join("");
}

function controlsHtml(choice: Choice): string {
    const buttons = choice.houses.map((h) => {
        const on = choice.shown.includes(h);
        return `<button type="button" class="pb-toggle ${h.faction.toLowerCase()}" data-house="${houseKey(h)}"`
            + ` aria-pressed="${on}">${esc(h.faction)}</button>`;
    }).join("");
    return `<span class="pb-show" id="pb-show-label">Show</span><div class="pb-toggles" role="group" aria-labelledby="pb-show-label">${buttons}</div>`;
}

export function initPriceBox(box: HTMLElement): void {
    const item = Number(box.dataset.item);
    if (!Number.isInteger(item) || item <= 0) return;
    const controls = box.querySelector<HTMLElement>(".pb-controls");
    const body = box.querySelector<HTMLElement>(".pb-body");
    if (!controls || !body) return;
    let choice = currentChoice();
    let prices: Price[] | null = null;
    let offline = false;
    let chart: PriceChart | null = null;

    function draw(): void {
        controls!.innerHTML = controlsHtml(choice);
        if (prices) body!.innerHTML = bodyHtml(choice, prices);
        else if (offline) body!.innerHTML = `<p class="pb-offline">${OFFLINE_TEXT}</p>`;
        if (prices) {
            chart = chart ?? createChart(box, item);
            chart.update(choice.shown, prices);
        }
        controls!.querySelectorAll<HTMLButtonElement>("button[data-house]").forEach((b) => {
            b.addEventListener("click", () => {
                const h = SITE_HOUSES.find((x) => houseKey(x) === b.dataset.house);
                if (!h) return;
                save(STORE_SHOWN, toggled(choice.shown, h));
                choice = currentChoice();
                draw();
                controls!.querySelector<HTMLButtonElement>(`button[data-house="${b.dataset.house}"]`)?.focus();
            });
        });
    }

    document.addEventListener(PLAY_EVENT, () => {
        choice = currentChoice();
        draw();
    });

    body.innerHTML = '<p class="muted">Loading live prices…</p>';
    draw();
    itemPrices(item, SITE_HOUSES.map(houseKey)).then((r) => {
        prices = r.prices;
        draw();
    }, () => {
        offline = true;
        draw();
    });
}

// The Auction House page (<div class="browse">): everything one house has listed, 50 to a page. The
// server sorts and pages the prices (/v1/browse); names, and so the name search, the item types and
// sorting by name, come from the site's search index. The address keeps the search, type, sort and
// page. Also the home page's short lists (<section class="live" data-live="...">).

import { browse, housePrices, listedItems, type BrowseItem, type BrowseSort } from "./api.ts";
import { withBuild } from "./build.ts";
import { MARKET_EVENT, currentChoice, houseKey, houseButtons, load, save, type Choice, type House } from "./houses.ts";
import { esc, iconHtml, infoHtml, siteRoot } from "./html.ts";
import { moneyHtml } from "./money.ts";
import { findHits, loadIndex, type Entry } from "./search.ts";
import { labelHtml, MARKET_PRICE_TEXT, noPricesText, OFFLINE_TEXT, regionStatus, shortHistory, updatedAt, type Status } from "./status.ts";
import { addPager, countText, PAGE_SIZE, sortHeaders, tableHtml, rowHtml, type Col, type Sort } from "./table.ts";

const STORE_LIST_HOUSE = "tradebook.listHouse"; // the faction whose house the lists show
const MAX_IDS = 1000; // what /v1/browse takes

// PURE. The one house a list shows: the linked one, else the saved faction's, else the first shown.
export function listHouse(choice: Choice, saved: string | null): House {
    return choice.mine ?? choice.houses.find((h) => h.faction === saved) ?? choice.shown[0] ?? choice.houses[0];
}

// PURE. "+12%", "−3.5%", "0%": the sign says the direction, colour only repeats it.
export function changeText(change: number | null): string {
    if (change === null) return "–";
    const p = Math.abs(change) * 100;
    if (p < 0.05) return "0%";
    if (change > 9.99) return "over +999%";
    return `${change > 0 ? "+" : "−"}${p >= 10 ? Math.round(p) : Math.round(p * 10) / 10}%`;
}

function changeHtml(change: number | null): string {
    const t = changeText(change);
    return change === null ? '<span class="muted" title="No price 24 hours ago">–</span>'
        : `<span class="${t === "0%" ? "muted" : change > 0 ? "up" : "down"}">${t}</span>`;
}

type Named = { name: string; quality: number; icon?: string };

function nameCell(id: number, n: Named | undefined): string {
    if (!n) return `<a href="${siteRoot()}item/${id}/">Item ${id}</a>`;
    return `${iconHtml(n.icon, n.quality)}<a class="q${n.quality}" href="${siteRoot()}item/${id}/">${esc(n.name)}</a>`;
}

const CHANGE_TEXT = "The market price now against 24 hours ago.";

function columns(): Col[] {
    return [
        { label: "Item", sort: "text", cls: "c-name" },
        { label: "Market price", sort: "num", cls: "num c-key", info: infoHtml("How the market price is worked out", MARKET_PRICE_TEXT) },
        { label: "Lowest", sort: "num", cls: "num c-off" },
        { label: "Listed", sort: "num", cls: "num c-sub" },
        { label: "24 h change", sort: "num", cls: "num c-key2", info: infoHtml("What the change is", CHANGE_TEXT) },
    ];
}
const COLS: Col[] = columns().map((c) => ({ ...c, info: undefined }));
const SORT_KEYS: (BrowseSort | "name")[] = ["name", "market", "min", "quantity", "change"];
const TYPE_FLAG: Record<string, number> = { reagents: 1, crafted: 2, recipes: 4 };

function cells(r: BrowseItem, n: Named | undefined): string[] {
    return [nameCell(r.id, n), moneyHtml(r.market), moneyHtml(r.min), r.quantity.toLocaleString("en-US"), changeHtml(r.change)];
}

export function initBrowse(box: HTMLElement): void {
    const tools = box.querySelector<HTMLElement>(".tb-tools")!;
    const input = tools.querySelector<HTMLInputElement>('input[type="search"]')!;
    const type = tools.querySelector<HTMLSelectElement>("select")!;
    const houses = tools.querySelector<HTMLElement>(".browse-houses")!;
    const count = tools.querySelector<HTMLElement>(".tb-count")!;
    const out = box.querySelector<HTMLElement>(".browse-out")!;
    const label = box.querySelector<HTMLElement>(".market-label")!;
    const msg = box.querySelector<HTMLElement>(".browse-msg")!;

    const q = new URLSearchParams(window.location.search);
    input.value = q.get("q") ?? "";
    type.value = q.get("show") ?? "";
    if (type.selectedIndex < 0) type.value = "";
    const key = SORT_KEYS.indexOf((q.get("sort") ?? "quantity") as BrowseSort);
    const col = key < 0 ? 3 : key;
    let sort: Sort = { col, dir: q.get("dir") === "asc" ? 1 : q.get("dir") === "desc" ? -1 : col === 0 ? 1 : -1 };
    let page = Math.max(1, Math.floor(Number(q.get("page"))) || 1);
    let choice = currentChoice();
    let house = listHouse(choice, load(STORE_LIST_HOUSE));
    let names: Map<number, Entry> | null = null;
    let ask = 0;

    out.innerHTML = tableHtml("browse-table", columns(), [], "Items listed at the auction house");
    const table = out.querySelector<HTMLTableElement>("table")!;
    const body = table.tBodies[0];
    sortHeaders(table, tools, sort, (s) => { sort = s; page = 1; void run(); });
    const pager = addPager(table, (p) => { page = p; void run(); });

    function remember(): void {
        const url = new URL(window.location.href);
        const set = (k: string, v: string, def: string) => (v === def ? url.searchParams.delete(k) : url.searchParams.set(k, v));
        set("q", input.value.trim(), "");
        set("show", type.value, "");
        set("sort", SORT_KEYS[sort.col], "quantity");
        set("dir", sort.dir === 1 ? "asc" : "desc", sort.col === 0 ? "asc" : "desc");
        set("page", String(page), "1");
        window.history.replaceState(window.history.state, "", url);
    }

    const named = (id: number): Named | undefined => {
        const e = names?.get(id);
        return e && { name: e[2], quality: e[4], icon: e[5] };
    };

    async function fetchPage(h: House): Promise<{ total: number; items: BrowseItem[]; cut: boolean }> {
        const text = input.value.trim(), flag = TYPE_FLAG[type.value] ?? 0;
        const index = (await loadIndex()).filter((e) => e[0] === "i");
        names = names ?? new Map(index.map((e) => [e[1], e]));
        const narrowed = text || flag;
        const pool = flag ? index.filter((e) => ((e[6] ?? 0) & flag) !== 0) : index;
        // Names only here: "crafted" in the search box shouldn't match an item's details.
        const match = text ? findHits(pool.map((e) => [e[0], e[1], e[2], "", e[4], e[5]] as Entry), text) : pool;
        const dir = sort.dir === 1 ? "asc" : "desc";
        const by = SORT_KEYS[sort.col];
        if (by !== "name") {
            if (!narrowed) return { ...(await browse(h, { sort: by, dir, page })), cut: false };
            const listed = new Set(await listedItems(h));
            const ids = match.map((e) => e[1]).filter((id) => listed.has(id));
            if (!ids.length) return { total: 0, items: [], cut: false };
            return { ...(await browse(h, { sort: by, dir, page, items: ids.slice(0, MAX_IDS) })), cut: ids.length > MAX_IDS };
        }
        const listed = new Set(await listedItems(h));
        const sorted = match.filter((e) => listed.has(e[1])).sort((a, b) => a[2].localeCompare(b[2]) * sort.dir);
        const ids = sorted.slice((page - 1) * PAGE_SIZE, page * PAGE_SIZE).map((e) => e[1]);
        if (!ids.length) return { total: sorted.length, items: [], cut: false };
        const by_ = new Map((await browse(h, { items: ids })).items.map((i) => [i.id, i]));
        return { total: sorted.length, items: ids.map((id) => by_.get(id)).filter((i): i is BrowseItem => !!i), cut: false };
    }

    async function run(): Promise<void> {
        const mine = ++ask;
        const h = house;
        remember();
        houses.innerHTML = houseButtons(choice.houses, (x) => x === h, "Auction house");
        out.classList.add("loading");
        let st: Status | null = null;
        let r: { total: number; items: BrowseItem[]; cut: boolean } | null = null;
        try {
            st = await regionStatus(h.region);
            if (updatedAt(st, [h]) !== null) r = await fetchPage(h);
        } catch {
            if (mine === ask) {
                label.innerHTML = labelHtml(choice.market, [h], null, 0);
                say(OFFLINE_TEXT);
            }
            return;
        }
        if (mine !== ask) return;
        const now = Date.now() / 1000;
        label.innerHTML = labelHtml(choice.market, [h], st, now);
        if (!r) {
            say(`${noPricesText(h.region)}.`);
            return;
        }
        const pages = Math.ceil(r.total / PAGE_SIZE);
        if (page > 1 && !r.items.length) { // an old address past the end
            page = 1;
            void run();
            return;
        }
        out.classList.remove("loading");
        out.hidden = r.total === 0;
        body.innerHTML = r.items.map((i) => rowHtml(COLS, cells(i, named(i.id)))).join("");
        count.textContent = r.cut ? `First ${MAX_IDS.toLocaleString("en-US")} matches; type more to narrow it` : countText(page, PAGE_SIZE, r.total, "item");
        msg.textContent = shortHistory(choice.market, st, now) ?? "";
        msg.hidden = !msg.textContent;
        pager(page, pages);
    }

    function say(text: string): void {
        out.hidden = true;
        out.classList.remove("loading");
        count.textContent = "";
        msg.textContent = text;
        msg.hidden = false;
        pager(1, 1);
    }

    let typing = 0;
    input.addEventListener("input", () => {
        window.clearTimeout(typing);
        typing = window.setTimeout(() => { page = 1; void run(); }, 200);
    });
    type.addEventListener("change", () => { page = 1; void run(); });
    houses.addEventListener("click", (e) => {
        const k = (e.target as Element).closest<HTMLElement>("button[data-house]")?.dataset.house;
        const h = choice.houses.find((x) => houseKey(x) === k);
        if (!h || h === house) return;
        house = h;
        save(STORE_LIST_HOUSE, h.faction);
        page = 1;
        void run();
        houses.querySelector<HTMLButtonElement>(`button[data-house="${k}"]`)?.focus();
    });
    document.addEventListener(MARKET_EVENT, () => {
        choice = currentChoice();
        house = listHouse(choice, load(STORE_LIST_HOUSE));
        page = 1;
        void run();
    });
    void run();
}

// ---- Home page lists ----

// Names for a few ids without the whole index: data/items/<id mod 50>.json, written by the build.
const shards = new Map<number, Promise<Record<string, [string, number, string?]>>>();
function itemName(id: number): Promise<Named | undefined> {
    const k = id % 50;
    let p = shards.get(k);
    if (!p) {
        p = fetch(withBuild(`${siteRoot()}data/items/${k}.json`)).then((r) => r.json()).catch(() => {
            shards.delete(k); // asked again next time
            return {};
        });
        shards.set(k, p);
    }
    return p.then((x) => x[id] && { name: x[id][0], quality: x[id][1], icon: x[id][2] });
}

const LIVE_ROWS = 6;
const LIVE_COLS: Col[] = [COLS[0], { ...COLS[1] }, { ...COLS[3], cls: "num c-key2" }];

export function initLive(box: HTMLElement): void {
    const label = box.querySelector<HTMLElement>(".market-label")!;
    const houses = box.querySelector<HTMLElement>(".browse-houses")!;
    const lists = [...box.querySelectorAll<HTMLElement>("[data-live]")];
    let choice = currentChoice();
    let house = listHouse(choice, load(STORE_LIST_HOUSE));
    let ask = 0;

    async function rows(el: HTMLElement, h: House): Promise<{ id: number; market: number; quantity: number }[]> {
        const ids = (el.dataset.items ?? "").split(",").filter(Boolean).map(Number);
        if (!ids.length) return (await browse(h, { per: LIVE_ROWS })).items;
        const got = await housePrices(h, ids);
        return ids.flatMap((id) => (got[id] && got[id].quantity > 0 ? [{ id, market: got[id].market, quantity: got[id].quantity }] : [])).slice(0, LIVE_ROWS);
    }

    async function run(): Promise<void> {
        const mine = ++ask, h = house;
        houses.innerHTML = houseButtons(choice.houses, (x) => x === h, "Auction house");
        const st = await regionStatus(h.region).catch(() => null);
        if (mine !== ask) return;
        label.innerHTML = labelHtml(choice.market, [h], st, Date.now() / 1000);
        const empty = st === null ? OFFLINE_TEXT : updatedAt(st, [h]) === null ? `${noPricesText(h.region)}.` : null;
        await Promise.all(lists.map(async (el) => {
            const out = el.querySelector<HTMLElement>(".live-out")!;
            let html = `<p class="muted">${empty}</p>`;
            if (!empty) {
                try {
                    const list = await rows(el, h);
                    const names = await Promise.all(list.map((r) => itemName(r.id)));
                    html = list.length ? tableHtml(`live-${el.dataset.live}`, LIVE_COLS, list.map((r, i) => [nameCell(r.id, names[i]), moneyHtml(r.market),
                        r.quantity.toLocaleString("en-US")]), el.querySelector("h2")?.textContent ?? "") : '<p class="muted">Nothing listed right now.</p>';
                } catch {
                    html = `<p class="muted">${OFFLINE_TEXT}</p>`;
                }
            }
            if (mine === ask) out.innerHTML = html;
        }));
    }

    houses.addEventListener("click", (e) => {
        const k = (e.target as Element).closest<HTMLElement>("button[data-house]")?.dataset.house;
        const h = choice.houses.find((x) => houseKey(x) === k);
        if (!h || h === house) return;
        house = h;
        save(STORE_LIST_HOUSE, h.faction);
        void run();
        houses.querySelector<HTMLButtonElement>(`button[data-house="${k}"]`)?.focus();
    });
    document.addEventListener(MARKET_EVENT, () => {
        choice = currentChoice();
        house = listHouse(choice, load(STORE_LIST_HOUSE));
        void run();
    });
    void run();
}

// The shared table: <table class="tbl" id="..."> written by scripts/build_site.py (or by the page
// scripts through tableHtml). This adds sorting (click a header; a "Sort" list on phones), a name
// filter and filter groups, the count of results, and pages. Without JavaScript every row shows.
//
//   <div class="tb-tools" data-table="id">  input[type=search], [data-group] buttons or selects, .tb-count
//   <tr data-search="words" data-kinds="alliance p171">   what the filters look at
//   <td data-v="1200">   the value to sort by, when it isn't the text

import { load, save } from "./houses.ts";

export const PAGE_SIZE = 50;

export type Cell = string | number;

// PURE. Compares two sort values; missing ones (empty or NaN) always go last.
export function compareCells(a: Cell, b: Cell, dir: 1 | -1): number {
    const none = (x: Cell) => x === "" || (typeof x === "number" && Number.isNaN(x));
    if (none(a) || none(b)) return Number(none(a)) - Number(none(b));
    if (typeof a === "number" && typeof b === "number") return (a - b) * dir;
    return String(a).localeCompare(String(b), undefined, { numeric: true, sensitivity: "base" }) * dir;
}

// PURE. Every word typed is somewhere in the text, and each group has one of its picked kinds (or none picked).
export function rowMatches(text: string, kinds: readonly string[], words: readonly string[], groups: readonly (readonly string[])[]): boolean {
    return words.every((w) => text.includes(w)) && groups.every((g) => g.length === 0 || g.some((k) => kinds.includes(k)));
}

export function wordsOf(text: string): string[] {
    return text.toLowerCase().split(/\s+/).filter(Boolean);
}

// PURE. "51–100 of 988 vendors", "1 vendor", "No vendors found".
export function countText(page: number, size: number, total: number, unit: string): string {
    const n = total.toLocaleString("en-US");
    if (total === 0) return `No ${unit}s found`;
    if (total <= size) return `${n} ${unit}${total === 1 ? "" : "s"}`;
    return `${((page - 1) * size + 1).toLocaleString("en-US")}–${Math.min(page * size, total).toLocaleString("en-US")} of ${n} ${unit}s`;
}

export function pagerHtml(page: number, pages: number): string {
    if (pages <= 1) return "";
    return `<button type="button" class="btn" data-page="${page - 1}"${page <= 1 ? " disabled" : ""}>Previous</button>`
        + `<span class="pager-at">Page ${page} of ${pages}</span>`
        + `<button type="button" class="btn" data-page="${page + 1}"${page >= pages ? " disabled" : ""}>Next</button>`;
}

// Adds a pager under a table; go() gets the page asked for, and the table's top is brought into view.
export function addPager(table: HTMLElement, go: (page: number) => void): (page: number, pages: number) => void {
    const el = document.createElement("nav");
    el.className = "pager";
    el.setAttribute("aria-label", "Pages");
    table.after(el);
    el.addEventListener("click", (e) => {
        const b = (e.target as Element).closest<HTMLButtonElement>("button[data-page]");
        if (!b || b.disabled) return;
        const next = b.textContent === "Next";
        go(Number(b.dataset.page));
        const at = (document.querySelector(`.tb-tools[data-table="${table.id}"]`) ?? table);
        if (at.getBoundingClientRect().top < 0) at.scrollIntoView();
        const btns = el.querySelectorAll<HTMLButtonElement>("button");
        const want = btns[next ? 1 : 0];
        (want && !want.disabled ? want : [...btns].find((x) => !x.disabled))?.focus({ preventScroll: true });
    });
    return (page, pages) => {
        el.innerHTML = pagerHtml(page, pages);
        el.hidden = pages <= 1;
    };
}

export interface Sort {
    col: number;
    dir: 1 | -1;
}

// Turns th[data-sort] into sort buttons and fills the phone "Sort" list. Numbers sort high to low first.
export function sortHeaders(table: HTMLTableElement, tools: HTMLElement | null, now: Sort | null, pick: (s: Sort) => void): (s: Sort) => void {
    const ths = [...table.tHead!.rows[table.tHead!.rows.length - 1].cells];
    const first = (i: number): 1 | -1 => (ths[i].dataset.sort === "num" ? -1 : 1);
    let cur = now;
    const select = document.createElement("select");
    ths.forEach((th, i) => {
        if (!th.dataset.sort) return;
        const label = (th.querySelector(".th-t") ?? th).textContent!.trim();
        const b = document.createElement("button");
        b.type = "button";
        b.className = "th-b";
        b.textContent = label;
        const old = th.querySelector(".th-t");
        if (old) old.replaceWith(b);
        else th.replaceChildren(b);
        b.addEventListener("click", () => set({ col: i, dir: cur?.col === i ? (-cur.dir as 1 | -1) : first(i) }, true));
        for (const dir of [first(i), -first(i) as 1 | -1]) {
            const words = th.dataset.sort === "num" ? (dir === -1 ? "high to low" : "low to high") : (dir === 1 ? "A to Z" : "Z to A");
            select.add(new Option(`${label}: ${words}`, `${i}|${dir}`));
        }
    });
    if (tools && select.options.length) {
        const wrap = document.createElement("label");
        wrap.className = "phone-sort";
        wrap.append("Sort ", select);
        tools.append(wrap);
        select.addEventListener("change", () => {
            const [col, dir] = select.value.split("|").map(Number);
            set({ col, dir: dir as 1 | -1 }, true);
        });
    }
    function show(s: Sort | null): void {
        cur = s;
        ths.forEach((th, i) => {
            if (!th.dataset.sort) return;
            if (s && s.col === i) th.setAttribute("aria-sort", s.dir === 1 ? "ascending" : "descending");
            else th.removeAttribute("aria-sort");
        });
        if (s) select.value = `${s.col}|${s.dir}`;
        else select.selectedIndex = -1;
    }
    function set(s: Sort, tell: boolean): void {
        show(s);
        if (tell) pick(s);
    }
    show(now);
    phoneInfo(table, ths);
    return (s) => set(s, false);
}

// Phones have no header row, so its info buttons move to a line above the rows (and back).
function phoneInfo(table: HTMLElement, ths: readonly HTMLElement[]): void {
    const parts = ths.flatMap((th) => {
        const b = th.querySelector<HTMLElement>(".info"), note = th.querySelector<HTMLElement>(".info-pop");
        if (!b || !note) return [];
        const span = document.createElement("span");
        span.className = "tb-info";
        span.append((th.querySelector(".th-b") ?? th).textContent!.trim().replace(/i$/, (x) => (th.querySelector(".th-b") ? x : "")));
        return [{ th, b, note, span }];
    });
    if (!parts.length) return;
    const line = document.createElement("div");
    line.className = "tb-tools";
    line.append(...parts.map((p) => p.span));
    const phone = window.matchMedia("(max-width: 639px)");
    const put = () => {
        for (const p of parts) (phone.matches ? p.span : p.th).append(p.b, p.note);
        if (phone.matches) table.before(line);
        else line.remove();
    };
    phone.addEventListener("change", put);
    put();
}

// The picked kinds of each filter group: buttons (aria-pressed, any mix) or a select (one or all).
function groupsOf(tools: HTMLElement): { kinds: () => string[]; el: HTMLElement }[] {
    return [...tools.querySelectorAll<HTMLElement>("[data-group]")].map((el) => ({
        el,
        kinds: () => el instanceof HTMLSelectElement ? (el.value ? [el.value] : [])
            : [...el.querySelectorAll<HTMLButtonElement>('button[aria-pressed="true"]')].map((b) => b.dataset.kind!),
    }));
}

// On phones the rows are laid out as blocks, which drops the table's meaning for screen readers: say it again.
function keepRoles(table: HTMLTableElement): void {
    table.setAttribute("role", "table");
    table.querySelectorAll("thead,tbody").forEach((x) => x.setAttribute("role", "rowgroup"));
    table.querySelectorAll("tr").forEach((x) => x.setAttribute("role", "row"));
    table.querySelectorAll("td").forEach((x) => x.setAttribute("role", "cell"));
    table.querySelectorAll("th").forEach((x) => x.setAttribute("role", x.closest("thead") ? "columnheader" : "rowheader"));
}

export function initTable(table: HTMLTableElement): void {
    const body = table.tBodies[0];
    if (!body || !table.tHead) return;
    const tools = document.querySelector<HTMLElement>(`.tb-tools[data-table="${table.id}"]`);
    const size = Number(table.dataset.page) || Infinity;
    const unit = table.dataset.unit ?? "row";
    const all = [...body.rows].map((tr) => ({
        tr,
        text: tr.dataset.search ?? (tr.textContent ?? "").toLowerCase(),
        kinds: (tr.dataset.kinds ?? "").split(" "),
    }));
    if (all.length === 1 && all[0].tr.cells.length === 1) return; // "nothing here" row
    const count = tools?.querySelector<HTMLElement>(".tb-count");
    const input = tools?.querySelector<HTMLInputElement>('input[type="search"]');
    const groups = tools ? groupsOf(tools) : [];
    const ths = [...table.tHead.rows[0].cells];
    let list = all.slice();
    let left = list;
    let page = 1;

    groups.forEach(({ el }) => {
        const key = el.dataset.remember ? `tradebook.${el.dataset.remember}` : null;
        if (el instanceof HTMLSelectElement) {
            const want = window.location.hash.slice(1);
            if (want && [...el.options].some((o) => o.value === want)) el.value = want;
            el.addEventListener("change", apply);
            return;
        }
        const buttons = [...el.querySelectorAll<HTMLButtonElement>("button[data-kind]")];
        const was = key ? (load(key) ?? "").split(" ") : [];
        buttons.forEach((b) => {
            if (was.includes(b.dataset.kind!)) b.setAttribute("aria-pressed", "true");
            b.addEventListener("click", () => {
                b.setAttribute("aria-pressed", String(b.getAttribute("aria-pressed") !== "true"));
                if (key) save(key, buttons.filter((x) => x.getAttribute("aria-pressed") === "true").map((x) => x.dataset.kind).join(" "));
                apply();
            });
        });
    });

    const pager = Number.isFinite(size) && all.length > size ? addPager(table, (p) => { page = p; draw(); }) : null;

    function apply(): void {
        const words = wordsOf(input?.value ?? "");
        const picked = groups.map((g) => g.kinds());
        left = list.filter((r) => rowMatches(r.text, r.kinds, words, picked));
        page = 1;
        draw();
    }

    function draw(): void {
        const from = Number.isFinite(size) ? (page - 1) * size : 0;
        body.replaceChildren(...left.slice(from, from + size).map((r) => r.tr));
        if (count) count.textContent = countText(page, size, left.length, unit);
        pager?.(page, Math.ceil(left.length / size));
    }

    function sortBy(s: Sort): void {
        const num = ths[s.col].dataset.sort === "num";
        const value = (tr: HTMLTableRowElement): Cell => {
            const td = tr.cells[s.col];
            const v = td.dataset.v ?? td.textContent!.trim();
            return num ? (v === "" ? NaN : Number(v.replace(/,/g, ""))) : v;
        };
        const keyed = list.map((r) => [value(r.tr), r] as const);
        keyed.sort((a, b) => compareCells(a[0], b[0], s.dir));
        list = keyed.map((k) => k[1]);
        apply();
    }

    const at = ths.findIndex((th) => th.hasAttribute("aria-sort"));
    sortHeaders(table, tools ?? null, at < 0 ? null : { col: at, dir: ths[at].getAttribute("aria-sort") === "descending" ? -1 : 1 }, sortBy);
    input?.addEventListener("input", apply);
    window.addEventListener("hashchange", () => {
        const want = window.location.hash.slice(1);
        groups.forEach(({ el }) => {
            if (want && el instanceof HTMLSelectElement && [...el.options].some((o) => o.value === want)) { el.value = want; apply(); }
        });
    });
    keepRoles(table);
    table.classList.add("ready");
    apply();
}

// A table built by a page script (the auction house list and the home page lists).
export interface Col {
    label: string;
    sort?: "text" | "num";
    cls: string; // c-name, c-key, c-sub, c-key2, c-off (phones), num
    info?: string; // HTML after the label
}

export function tableHtml(id: string, cols: readonly Col[], rows: readonly (readonly string[])[], caption: string): string {
    return `<table class="tbl ready" id="${id}"><caption class="visually-hidden">${caption}</caption><thead><tr>${cols.map((c) =>
        `<th scope="col" class="${c.cls}"${c.sort ? ` data-sort="${c.sort}"` : ""}><span class="th-t">${c.label}</span>${c.info ?? ""}</th>`).join("")}</tr></thead>`
        + `<tbody>${rows.map((r) => rowHtml(cols, r)).join("")}</tbody></table>`;
}

export function rowHtml(cols: readonly Col[], cells: readonly string[]): string {
    return `<tr>${cells.map((c, i) => `<td class="${cols[i].cls}" data-l="${cols[i].label}">${c}</td>`).join("")}</tr>`;
}

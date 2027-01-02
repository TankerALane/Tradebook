// Search over the site's own index (data/search-index.js, window.TB_INDEX). The index is big, so it
// loads once a search box is used. Every typed word must appear in the name or detail; names
// starting with the first word come first. The header's box (and the home page's) lists the first
// results as you type; on the search page the header's box fills the page's list.

import { withBuild } from "./build.ts";
import { esc, iconHtml, siteRoot } from "./html.ts";
import { tableHtml, wordsOf, type Col } from "./table.ts";

// kind (i, v, t, r), id, name, detail, quality, icon, what an item is (1 reagent, 2 crafted, 4 teaches a recipe)
export type Entry = [kind: string, id: number, name: string, detail: string, quality: number, icon?: string, flags?: number];

declare global {
    interface Window {
        TB_INDEX?: Entry[];
    }
}

let loading: Promise<Entry[]> | null = null;

export function loadIndex(): Promise<Entry[]> {
    loading = loading ?? new Promise((resolve, reject) => {
        const s = document.createElement("script");
        s.src = withBuild(`${siteRoot()}data/search-index.js`);
        s.onload = () => resolve(window.TB_INDEX ?? []);
        s.onerror = () => {
            loading = null;
            reject(new Error("search index"));
        };
        document.head.append(s);
    });
    return loading;
}

// PURE.
export function findHits(index: readonly Entry[], text: string): Entry[] {
    const words = wordsOf(text);
    if (!words.length) return [];
    const hits: [number, Entry][] = [];
    for (const r of index) {
        const name = r[2].toLowerCase();
        const hay = `${name} ${r[3].toLowerCase()}`;
        if (words.every((w) => hay.includes(w))) hits.push([name.startsWith(words[0]) ? 0 : 1, r]);
    }
    hits.sort((a, b) => a[0] - b[0]);
    return hits.map((h) => h[1]);
}

const KINDS: Record<string, [string, string]> = { i: ["item/", "Item"], v: ["vendor/", "Vendor"], t: ["trainer/", "Trainer"], r: ["recipe/", "Recipe"] };

export function entryHref(r: Entry): string {
    return `${siteRoot()}${KINDS[r[0]][0]}${r[1]}/`;
}

function nameClass(r: Entry): string {
    return r[0] === "i" || r[0] === "r" ? `q${r[4]}` : "";
}

const SHOW = 8;

function initBox(form: HTMLFormElement): void {
    const input = form.querySelector<HTMLInputElement>("input")!;
    const hits = form.querySelector<HTMLElement>(".hits")!;

    function close(): void {
        hits.hidden = true;
    }

    function show(): void {
        const text = input.value.trim();
        if (!text) {
            close();
            return;
        }
        const index = window.TB_INDEX;
        hits.hidden = false;
        if (!index) {
            hits.innerHTML = '<li class="hit-note">Loading…</li>';
            loadIndex().then(() => { if (!hits.hidden) show(); }, () => { hits.innerHTML = '<li class="hit-note">Search didn\'t load. Try again.</li>'; });
            return;
        }
        const found = findHits(index, text);
        hits.innerHTML = found.length ? found.slice(0, SHOW).map((r) =>
            `<li><a href="${entryHref(r)}">${iconHtml(r[5], r[4])}<span class="${nameClass(r)}">${esc(r[2])}</span>`
            + `<span class="hit-kind">${esc(r[3] || KINDS[r[0]][1])}</span></a></li>`).join("")
            + (found.length > SHOW ? `<li><a class="hit-all" href="${siteRoot()}search/?q=${encodeURIComponent(text)}">All ${found.length.toLocaleString("en-US")} results</a></li>` : "")
            : `<li class="hit-note">Nothing found for “${esc(text)}”.</li>`;
    }

    input.addEventListener("focus", () => {
        void loadIndex().catch(() => undefined);
        show();
    });
    input.addEventListener("input", show);
    form.addEventListener("keydown", (e) => {
        const links = [...hits.querySelectorAll<HTMLElement>("a")];
        const i = links.indexOf(document.activeElement as HTMLElement);
        if (e.key === "ArrowDown" && links.length && !hits.hidden) {
            e.preventDefault();
            links[Math.min(i + 1, links.length - 1)].focus();
        } else if (e.key === "ArrowUp" && i >= 0) {
            e.preventDefault();
            (i === 0 ? input : links[i - 1]).focus();
        } else if (e.key === "Escape" && !hits.hidden) {
            e.stopPropagation();
            input.focus();
            close();
        }
    });
    form.addEventListener("focusout", (e) => {
        if (e.relatedTarget && !form.contains(e.relatedTarget as Node)) close();
    });
    document.addEventListener("click", (e) => {
        if (!form.contains(e.target as Node)) close();
    });
}

const LIMIT = 100;
const COLS: Col[] = [{ label: "Name", cls: "c-name" }, { label: "Type", cls: "c-key" }, { label: "Details", cls: "c-sub" }];

function initPage(page: HTMLElement, form: HTMLFormElement): void {
    const input = form.querySelector<HTMLInputElement>("input")!;
    const out = page.querySelector<HTMLElement>(".search-out")!;
    const count = page.querySelector<HTMLElement>(".tb-count")!;

    async function run(): Promise<void> {
        const text = input.value.trim();
        const url = new URL(window.location.href);
        if (text) url.searchParams.set("q", text);
        else url.searchParams.delete("q");
        window.history.replaceState(window.history.state, "", url);
        if (!text) {
            out.innerHTML = "";
            count.textContent = "Type a name in the search box above.";
            return;
        }
        let index: Entry[];
        try {
            index = await loadIndex();
        } catch {
            count.textContent = "Search didn't load. Try again in a minute.";
            return;
        }
        if (input.value.trim() !== text) return;
        const found = findHits(index, text);
        count.textContent = found.length === 0 ? `Nothing found for “${text}”.`
            : `${found.length.toLocaleString("en-US")} result${found.length === 1 ? "" : "s"}${found.length > LIMIT ? `, first ${LIMIT} shown` : ""}`;
        out.innerHTML = found.length ? tableHtml("results", COLS, found.slice(0, LIMIT).map((r) => [
            `${iconHtml(r[5], r[4])}<a class="${nameClass(r)}" href="${entryHref(r)}">${esc(r[2])}</a>`, KINDS[r[0]][1], esc(r[3])]), "Search results") : "";
    }

    const q = new URLSearchParams(window.location.search).get("q");
    if (q) input.value = q;
    input.addEventListener("input", () => void run());
    form.addEventListener("submit", (e) => {
        e.preventDefault();
        void run();
    });
    void run();
    if (window.matchMedia("(min-width: 1024px)").matches) input.focus();
}

export function initSearch(): void {
    const page = document.querySelector<HTMLElement>(".search-page");
    document.querySelectorAll<HTMLFormElement>("form.search").forEach((form) => {
        if (page && form.closest("header")) initPage(page, form);
        else initBox(form);
    });
}

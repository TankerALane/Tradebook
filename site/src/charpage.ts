// /character/: look up a WoW Forever character's professions (functions/api/character.ts), with
// its known recipes linked to recipe pages and the ones not learned yet (data/recipes.json,
// written by scripts/build_site.py). The address keeps the name (?n=name-surname) so it can be
// shared.

import { characterSlug, matchRecipes, type CharInfo, type Profession, type RecipeRow } from "./character.ts";
import { withBuild } from "./build.ts";

const KIND_TEXT: Record<string, string> = { auto: "Known at start", trainer: "Trainer", vendor: "Vendor", drop: "Drop", quest: "Quest" };
const LOOKUP_TIMEOUT_MS = 10000;

function esc(s: string): string {
    return s.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
}

function day(t: number): string {
    return new Date(t * 1000).toLocaleDateString(undefined, { month: "short", day: "numeric", year: "numeric" });
}

async function getJson<T>(url: string): Promise<{ status: number; body: T | null }> {
    const ctl = new AbortController();
    const timer = setTimeout(() => ctl.abort(), LOOKUP_TIMEOUT_MS);
    try {
        const r = await fetch(url, { signal: ctl.signal });
        let body: T | null = null;
        try {
            body = await r.json() as T;
        } catch {
            body = null;
        }
        return { status: r.status, body };
    } finally {
        clearTimeout(timer);
    }
}

let recipes: Promise<Record<string, RecipeRow[]>> | null = null;
function recipeList(root: string): Promise<Record<string, RecipeRow[]>> {
    recipes = recipes ?? fetch(withBuild(`${root}data/recipes.json`)).then((r) => (r.ok ? r.json() : {}), () => ({}));
    return recipes;
}

function recipeLink(root: string, r: RecipeRow): string {
    return `<a class="q${r[4]}" href="${root}recipe/${r[0]}/">${esc(r[1])}</a>`;
}

function professionCard(root: string, p: Profession, rows: RecipeRow[] | undefined): string {
    const pct = p.max ? Math.min(100, Math.round((p.skill / p.max) * 100)) : 0;
    let lists = "";
    if (rows && rows.length) {
        const m = matchRecipes(rows, p.known);
        const now = m.missing.filter((r) => r[2] && r[2] <= p.skill);
        lists = (m.known.length ? `<details class="ch-missing"><summary>Known recipes <span class="muted">(${m.known.length})</span></summary>`
                + `<ul class="ch-known">${m.known.map((r) => `<li>${recipeLink(root, r)}</li>`).join("")}</ul></details>`
                : '<p class="muted">No recipes known yet.</p>')
            + (m.missing.length ? `<details class="ch-missing"><summary>Not learned yet <span class="muted">(${m.missing.length}`
                + `${now.length ? `, ${now.length} at their skill already` : ""})</span></summary>`
                + `<div class="pc-table-wrap"><table class="pc-tbl ch-tbl"><thead><tr><th scope="col">Recipe</th><th scope="col">Skill</th>`
                + `<th scope="col">How to learn it</th></tr></thead><tbody>`
                + m.missing.map((r) => `<tr${r[2] && r[2] <= p.skill ? ' class="ch-now"' : ""}><td>${recipeLink(root, r)}</td>`
                    + `<td>${r[2] || '<span class="muted">?</span>'}</td>`
                    + `<td>${r[3] ? r[3].split(" ").map((k) => KIND_TEXT[k] ?? k).join(", ") : '<span class="muted">unknown</span>'}</td></tr>`).join("")
                + `</tbody></table></div><p class="pb-help">Highlighted: their skill is already high enough. Some may be for the`
                + ` other faction only. Open a recipe for where to learn it.</p></details>` : "");
    }
    return `<section class="card ch-prof"><div class="ch-prof-head"><h2 class="serif">${esc(p.name)}</h2>`
        + `<span class="ch-skill">${p.skill} / ${p.max}</span></div>`
        + `<div class="ch-bar" role="img" aria-label="Skill ${p.skill} of ${p.max}"><span style="width:${pct}%"></span></div>${lists}</section>`;
}

export function initCharacter(box: HTMLElement): void {
    const form = box.querySelector<HTMLFormElement>("form");
    const input = box.querySelector<HTMLInputElement>("input[name=n]");
    const out = box.querySelector<HTMLElement>(".ch-out");
    if (!form || !input || !out) return;
    const root = box.dataset.root ?? "/";
    let ask = 0;

    async function look(raw: string): Promise<void> {
        const slug = characterSlug(raw);
        if (!slug) {
            out!.innerHTML = '<p class="pb-offline">Type the name and the surname, like <em>Name Surname</em>.</p>';
            return;
        }
        const mine = ++ask;
        const url = new URL(window.location.href);
        url.searchParams.set("n", slug);
        history.replaceState(null, "", url.toString());
        out!.innerHTML = '<p class="muted">Looking up…</p>';
        let res: { status: number; body: CharInfo | null };
        try {
            [res] = await Promise.all([getJson<CharInfo>(`/api/character?n=${encodeURIComponent(slug)}`), recipeList(root)]);
        } catch {
            res = { status: 0, body: null };
        }
        if (mine !== ask) return;
        if (res.status === 404) {
            out!.innerHTML = `<p class="pb-offline">No character called <strong>${esc(raw.trim())}</strong>. Check the name and surname;`
                + " a new character shows up after it has logged out once.</p>";
            return;
        }
        const c = res.body;
        if (res.status !== 200 || !c || !c.name) {
            out!.innerHTML = '<p class="pb-offline">The character lookup is offline right now. Try again in a few minutes.</p>';
            return;
        }
        const list = await recipeList(root);
        const facts = [`Level ${c.level}`, `${esc(c.race)} ${esc(c.cls)}`, esc(c.faction), c.ruleset ? `${esc(c.ruleset)} ruleset` : ""]
            .filter(Boolean).join(" · ");
        const profs = c.professions.slice().sort((a, b) => Number(b.primary) - Number(a.primary) || a.name.localeCompare(b.name));
        out!.innerHTML = `<section class="card ch-head"><h2 class="serif">${esc(c.name)} ${esc(c.surname)}</h2>`
            + `<p>${facts}${c.guild ? ` · &lt;${esc(c.guild)}&gt;` : ""}</p>`
            + `<p class="muted small">From Blizzard's public profile${c.lastLogin ? `, as of their last logout (${day(c.lastLogin)})` : ""}.</p></section>`
            + (profs.length ? `<div class="ch-grid">${profs.map((p) => professionCard(root, p, list[String(p.id)])).join("")}</div>`
                : '<p class="muted">No professions yet.</p>');
    }

    form.addEventListener("submit", (e) => {
        e.preventDefault();
        void look(input.value);
    });
    const n = new URLSearchParams(window.location.search).get("n");
    if (n) {
        input.value = n.split("-").map((w) => w.charAt(0).toUpperCase() + w.slice(1)).join(" ");
        void look(n);
    }
}

// tradebook.cc/map/: the vendors, trainers and auctioneers Tradebook players recorded, on the zone and
// continent maps. Built on its own (static/map.js, with Leaflet) so other pages stay light. Data from
// scripts/build_site.py map_page: data/map/maps.json, data/map/npcs/<uiMapID>.json, data/map/names.json.
// The background is Blizzard's map art when it's switched on and loads (MAP_ART); otherwise a plain grid.
//
// Address: ?zone=<uiMapID>&npc=<npcID>&item=<itemID>&recipe=<recipeID> (each optional).

import * as L from "leaflet";
import "leaflet/dist/leaflet.css";
import { withBuild } from "./build.ts";
import {
    type Filter, type Hit, type MapData, type Names, type Pin, ROLE_TEXT,
    bestMap, keeps, place, search, wayText, zonesOn,
} from "./mapcalc.ts";

const W = 1002;
const H = 668;
const STORE_ZONE = "tb-map-zone";
const ROLE_LETTER: Record<Pin["r"], string> = { v: "V", t: "T", a: "A", b: "B" };
const SIDE_TEXT: Record<string, string> = { a: "Alliance", h: "Horde", n: "Both factions" };

function esc(s: string): string {
    return s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);
}

function ll(x: number, y: number): L.LatLngTuple {
    return [-y * H, x * W];
}

async function getJson<T>(url: string): Promise<T> {
    const res = await fetch(withBuild(url));
    if (!res.ok) throw new Error(`${url}: ${res.status}`);
    return res.json() as Promise<T>;
}

function init(box: HTMLElement): void {
    const root = box.dataset.root ?? "/";
    const canvas = box.querySelector<HTMLElement>(".tm-canvas")!;
    const card = box.querySelector<HTMLElement>(".tm-card")!;
    const zoneSel = box.querySelector<HTMLSelectElement>(".tm-zone")!;
    const searchBox = box.querySelector<HTMLInputElement>(".tm-search")!;
    const profSel = box.querySelector<HTMLSelectElement>(".tm-prof")!;
    const sideSel = box.querySelector<HTMLSelectElement>(".tm-side")!;
    const countEl = box.querySelector<HTMLElement>(".tm-count")!;
    const roleBoxes = Array.from(box.querySelectorAll<HTMLInputElement>("input[data-role]"));

    const results = document.createElement("ul");
    results.className = "tm-results";
    results.hidden = true;
    searchBox.insertAdjacentElement("afterend", results);
    const chip = document.createElement("p");
    chip.className = "tm-chip";
    chip.hidden = true;
    box.querySelector(".tm-filters")!.insertAdjacentElement("afterend", chip);

    const bounds = L.latLngBounds([[-H, 0], [0, W]]);
    const map = L.map(canvas, {
        crs: L.CRS.Simple, minZoom: -2, maxZoom: 3, zoomSnap: 0.25, zoomDelta: 0.5,
        attributionControl: false, maxBounds: bounds.pad(0.25), maxBoundsViscosity: 0.8,
    });
    const background = L.layerGroup().addTo(map);
    const zoneLayer = L.layerGroup().addTo(map);
    const pinLayer = L.layerGroup().addTo(map);

    let data: MapData | null = null;
    let names: Names | null = null;
    let namesLoading: Promise<Names> | null = null;
    const chunks = new Map<string, Promise<Pin[]>>();
    let shown = "1415";
    let selected: { pin: Pin; zone: string } | null = null;
    const filter: Filter = { roles: new Set(["v", "t", "a", "b"]), prof: 0, side: "", item: 0, recipe: 0 };
    let drawId = 0;

    const loadNames = (): Promise<Names> => {
        namesLoading ??= getJson<Names>(`${root}data/map/names.json`).then((n) => (names = n));
        return namesLoading;
    };
    const pinsOf = (zone: string): Promise<Pin[]> => {
        let p = chunks.get(zone);
        if (!p) {
            p = data!.maps[zone]?.count ? getJson<Pin[]>(`${root}data/map/npcs/${zone}.json`).catch(() => []) : Promise.resolve([]);
            chunks.set(zone, p);
        }
        return p;
    };
    const zoneName = (zone: string): string => data?.maps[zone]?.n ?? `Map ${zone}`;

    const saveUrl = (): void => {
        const q = new URLSearchParams();
        q.set("zone", shown);
        if (selected) q.set("npc", String(selected.pin.i));
        if (filter.item) q.set("item", String(filter.item));
        if (filter.recipe) q.set("recipe", String(filter.recipe));
        history.replaceState(null, "", `?${q}`);
        try { localStorage.setItem(STORE_ZONE, shown); } catch { /* private mode */ }
    };

    const grid = (): void => {
        background.clearLayers();
        L.rectangle(bounds, { color: "#1d3a54", weight: 1, fillColor: "#0b1928", fillOpacity: 1, interactive: false }).addTo(background);
        for (let i = 1; i < 10; i++) {
            L.polyline([ll(i / 10, 0), ll(i / 10, 1)], { color: "#1d3a54", weight: 1, interactive: false }).addTo(background);
            L.polyline([ll(0, i / 10), ll(1, i / 10)], { color: "#1d3a54", weight: 1, interactive: false }).addTo(background);
        }
        L.marker(ll(0.5, 0.06), {
            interactive: false,
            icon: L.divIcon({ className: "tm-gridname", html: esc(zoneName(shown)), iconSize: [300, 24], iconAnchor: [150, 12] }),
        }).addTo(background);
    };

    const drawBackground = (): void => {
        if (!data?.art) return grid();
        background.clearLayers();
        const img = L.imageOverlay(`${data.art}${shown}.webp`, bounds, { interactive: false, alt: `${zoneName(shown)} map` });
        img.once("error", grid);
        img.addTo(background);
    };

    const pinIcon = (pin: Pin, small: boolean, on: boolean): L.DivIcon => {
        const size = small ? 14 : 20;
        return L.divIcon({
            className: `tm-pin tm-${pin.r}${small ? " tm-small" : ""}${on ? " tm-on" : ""}`,
            html: small ? "" : ROLE_LETTER[pin.r],
            iconSize: [size, size],
        });
    };

    // The recipe filter's recipe item (vendors selling it show too), from names.json.
    const recipeItem = (): number => {
        if (!filter.recipe || !names) return 0;
        const hit = Object.keys(names.recipeItems).find((k) => names!.recipeItems[k] === filter.recipe);
        return hit ? Number(hit) : 0;
    };

    const drawPins = async (): Promise<void> => {
        const id = ++drawId;
        const zones = zonesOn(shown, data!.maps);
        const all = await Promise.all(zones.map((z) => pinsOf(z).then((pins) => [z, pins] as [string, Pin[]])));
        if (filter.recipe) await loadNames();
        if (id !== drawId) return;
        pinLayer.clearLayers();
        const small = data!.maps[shown].t === "continent";
        const ri = recipeItem();
        let n = 0;
        for (const [zone, pins] of all) {
            for (const pin of pins) {
                if (!keeps(pin, filter, ri)) continue;
                const pos = place(pin, zone, shown, data!.maps);
                if (!pos) continue;
                n++;
                const on = selected?.pin.i === pin.i;
                const marker = L.marker(ll(pos[0], pos[1]), {
                    icon: pinIcon(pin, small, on), title: `${pin.n} (${ROLE_TEXT[pin.r]})`, alt: pin.n,
                    riseOnHover: true, zIndexOffset: on ? 1000 : 0,
                });
                marker.on("click", () => select(pin, zone));
                marker.addTo(pinLayer);
            }
        }
        countEl.textContent = `${n.toLocaleString("en-US")} shown`;
    };

    const drawZones = (): void => {
        zoneLayer.clearLayers();
        if (data!.maps[shown].t !== "continent") return;
        for (const z of zonesOn(shown, data!.maps).filter((k) => k !== shown)) {
            const r = data!.maps[z].r!;
            const rect = L.rectangle([ll(r[0], r[3]), ll(r[2], r[1])], {
                className: "tm-zonerect", color: "#4CD3B6", weight: 1, opacity: 0, fillOpacity: 0,
            });
            rect.bindTooltip(esc(zoneName(z)), { sticky: true, direction: "top", className: "tm-tip" });
            rect.on("mouseover", () => rect.setStyle({ opacity: 0.7, fillOpacity: 0.06 }));
            rect.on("mouseout", () => rect.setStyle({ opacity: 0, fillOpacity: 0 }));
            rect.on("click", () => show(z));
            rect.addTo(zoneLayer);
        }
    };

    const show = (zone: string, keepCard = false): void => {
        if (!data!.maps[zone]) zone = "1415";
        shown = zone;
        zoneSel.value = zone;
        if (!keepCard) closeCard(false);
        drawBackground();
        drawZones();
        map.fitBounds(bounds, { animate: false });
        void drawPins();
        saveUrl();
    };

    const closeCard = (redraw = true): void => {
        selected = null;
        card.hidden = true;
        card.innerHTML = "";
        if (redraw) { void drawPins(); saveUrl(); }
    };

    const list = (ids: number[], label: (id: number) => string, href: (id: number) => string, mark: number): string => {
        const first = ids.slice(0, 12).sort((a, b) => (b === mark ? 1 : 0) - (a === mark ? 1 : 0));
        return `<ul class="tm-list">${first.map((id) =>
            `<li${id === mark ? ' class="tm-hit"' : ""}><a href="${href(id)}">${esc(label(id))}</a></li>`).join("")}</ul>`
            + (ids.length > 12 ? `<p class="muted small">and ${ids.length - 12} more</p>` : "");
    };

    const select = (pin: Pin, zone: string): void => {
        selected = { pin, zone };
        const way = wayText(pin, zoneName(zone));
        const page = pin.r === "v" ? `${root}vendor/${pin.i}/` : pin.r === "t" ? `${root}trainer/${pin.i}/`
            : pin.r === "b" ? `${root}blackwater/` : "";
        const side = pin.r === "b" ? SIDE_TEXT.n // Blackwater serves both factions
            : pin.f ? `${SIDE_TEXT[pin.f] ?? ""}${pin.lf ? "*" : ""}` : "Faction not recorded";
        const what = pin.r === "t" ? `${esc(data!.profs[String(pin.p)] ?? "Profession")} trainer` : ROLE_TEXT[pin.r];
        let body = "";
        if (pin.r === "v" && pin.it?.length) {
            body = `<h3>Sells ${pin.it.length} item${pin.it.length === 1 ? "" : "s"}</h3><div class="tm-what">…</div>`;
        } else if (pin.r === "t" && pin.rc?.length) {
            body = `<h3>Teaches ${pin.rc.length} recipe${pin.rc.length === 1 ? "" : "s"}</h3><div class="tm-what">…</div>`;
        }
        card.innerHTML = `<button type="button" class="tm-close" aria-label="Close">&times;</button>`
            + `<h2>${esc(pin.n)}</h2><p class="muted">${what} &middot; ${esc(side)}</p>`
            + `<p>${esc(zoneName(zone))} <span class="muted">${pin.x.toFixed(1)}, ${pin.y.toFixed(1)}</span></p>`
            + `<p class="tm-actions"><button type="button" class="copy tm-way" data-copy="${esc(way)}">Copy /way</button>`
            + (page ? ` <a class="button ghost" href="${page}">${pin.r === "b" ? "Blackwater page" : "NPC page"}</a>` : "") + "</p>"
            + body;
        card.hidden = false;
        card.querySelector(".tm-close")!.addEventListener("click", () => closeCard());
        const copy = card.querySelector<HTMLButtonElement>(".tm-way")!;
        copy.addEventListener("click", () => {
            void navigator.clipboard?.writeText(way).then(() => {
                copy.textContent = "Copied";
                setTimeout(() => (copy.textContent = "Copy /way"), 1500);
            });
        });
        const what2 = card.querySelector<HTMLElement>(".tm-what");
        if (what2) {
            void loadNames().then((nm) => {
                if (selected?.pin !== pin) return;
                what2.innerHTML = pin.r === "v"
                    ? list(pin.it!, (i) => nm.items[String(i)]?.[0] ?? `Item ${i}`, (i) => `${root}item/${i}/`,
                        filter.item || recipeItem())
                    : list(pin.rc!, (r) => nm.recipes[String(r)]?.[0] ?? `Recipe ${r}`, (r) => `${root}recipe/${r}/`, filter.recipe);
            });
        }
        void drawPins();
        saveUrl();
        if (data!.maps[shown].t === "zone") {
            const pos = place(pin, zone, shown, data!.maps);
            if (pos && !map.getBounds().contains(ll(pos[0], pos[1]))) map.panTo(ll(pos[0], pos[1]));
        }
    };

    const selectById = async (npc: number, zone: string): Promise<void> => {
        const pins = await pinsOf(zone);
        const pin = pins.find((p) => p.i === npc);
        if (pin) select(pin, zone);
    };

    const setChip = (): void => {
        const what = filter.item ? names?.items[String(filter.item)]?.[0] : filter.recipe ? names?.recipes[String(filter.recipe)]?.[0] : "";
        if (!what) {
            chip.hidden = true;
            return;
        }
        const n = filter.item ? names!.items[String(filter.item)][1] : names!.recipes[String(filter.recipe)][2];
        const zoneLinks = n.slice(0, 8).map((z) => `<button type="button" class="tm-zlink" data-zone="${z}">${esc(zoneName(String(z)))}</button>`).join(", ");
        chip.innerHTML = `${filter.item ? "Vendors selling" : "Where to learn"} <strong>${esc(what)}</strong>: `
            + `${n.length} zone${n.length === 1 ? "" : "s"} (${zoneLinks}${n.length > 8 ? ", …" : ""}). `
            + `<button type="button" class="tm-clear">Show everyone</button>`;
        chip.hidden = false;
        chip.querySelector(".tm-clear")!.addEventListener("click", () => {
            filter.item = 0;
            filter.recipe = 0;
            setChip();
            void drawPins();
            saveUrl();
        });
        chip.querySelectorAll<HTMLButtonElement>(".tm-zlink").forEach((b) => b.addEventListener("click", () => show(b.dataset.zone!)));
    };

    const pick = (hit: Hit): void => {
        results.hidden = true;
        searchBox.value = "";
        if (hit.kind === "npc") {
            filter.item = 0;
            filter.recipe = 0;
            setChip();
            const zone = String(hit.zones[0]);
            const target = bestMap([hit.zones[0]], data!.maps, shown);
            show(target, true);
            void selectById(hit.id, zone);
            return;
        }
        filter.item = hit.kind === "item" ? hit.id : 0;
        filter.recipe = hit.kind === "recipe" ? hit.id : 0;
        setChip();
        show(bestMap(hit.zones, data!.maps, shown));
    };

    let searchTimer = 0;
    searchBox.addEventListener("input", () => {
        clearTimeout(searchTimer);
        searchTimer = window.setTimeout(async () => {
            const nm = await loadNames();
            const hits = search(nm, searchBox.value);
            results.innerHTML = hits.map((h, k) => `<li><button type="button" data-k="${k}">`
                + `<span class="tm-hitkind">${h.kind === "npc" ? ROLE_TEXT[h.role!] : h.kind === "item" ? "Item" : "Recipe"}</span> `
                + `${esc(h.name)}${h.kind === "npc" ? ` <span class="muted">${esc(zoneName(String(h.zones[0])))}</span>` : ""}</button></li>`).join("")
                || (searchBox.value.trim().length >= 2 ? '<li class="muted">Nothing found on the map</li>' : "");
            results.hidden = !results.innerHTML;
            results.querySelectorAll<HTMLButtonElement>("button[data-k]").forEach((b) =>
                b.addEventListener("click", () => pick(hits[Number(b.dataset.k)])));
        }, 150);
    });
    searchBox.addEventListener("keydown", (e) => {
        if (e.key === "Enter") {
            e.preventDefault();
            results.querySelector<HTMLButtonElement>("button[data-k]")?.click();
        } else if (e.key === "Escape") {
            results.hidden = true;
        }
    });

    zoneSel.addEventListener("change", () => show(zoneSel.value));
    for (const b of roleBoxes) {
        b.addEventListener("change", () => {
            const r = b.dataset.role as Pin["r"];
            if (b.checked) filter.roles.add(r); else filter.roles.delete(r);
            void drawPins();
        });
    }
    profSel.addEventListener("change", () => { filter.prof = Number(profSel.value) || 0; void drawPins(); });
    sideSel.addEventListener("change", () => { filter.side = sideSel.value as Filter["side"]; void drawPins(); });
    document.addEventListener("keydown", (e) => { if (e.key === "Escape" && !card.hidden) closeCard(); });

    getJson<MapData>(`${root}data/map/maps.json`).then(async (d) => {
        data = d;
        const q = new URLSearchParams(location.search);
        filter.item = Number(q.get("item")) || 0;
        filter.recipe = Number(q.get("recipe")) || 0;
        if (filter.item || filter.recipe) await loadNames();
        let zone = q.get("zone") ?? "";
        const npc = Number(q.get("npc")) || 0;
        let npcZone = "";
        if (npc) {
            const nm = await loadNames();
            const hit = nm.npcs.find((r) => r[0] === npc);
            if (hit) {
                npcZone = String(hit[2]);
                if (!zone) zone = npcZone;
            }
        }
        if (!zone && (filter.item || filter.recipe)) {
            const zs = filter.item ? names!.items[String(filter.item)]?.[1] : names!.recipes[String(filter.recipe)]?.[2];
            zone = bestMap(zs ?? [], d.maps, "1415");
        }
        if (!zone) {
            try { zone = localStorage.getItem(STORE_ZONE) ?? ""; } catch { /* private mode */ }
        }
        setChip();
        show(zone || "1415", true);
        if (npc && npcZone) void selectById(npc, npcZone);
    }).catch(() => {
        canvas.innerHTML = '<p class="muted">The map data didn\'t load. Please try again later.</p>';
    });
}

function start(): void {
    document.querySelectorAll<HTMLElement>(".tb-map").forEach(init);
}

if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start);
else start();

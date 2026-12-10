// PURE parts of the map page (src/map.ts): data shapes, where a pin goes, which pins a filter keeps,
// the search, and the /way text. No Leaflet here, so Node tests can load it.

/** One map: name, "continent" or "zone"; zones on a continent have c (its id) and r, their
 * rectangle on it ([left, top, right, bottom], 0-1). count: NPCs with a position in it. */
export interface MapInfo {
    n: string;
    t: "continent" | "zone";
    c?: number;
    r?: [number, number, number, number];
    count?: number;
}

export interface MapData {
    art: string | null; // where the map art is (base URL), or null when it's switched off
    maps: Record<string, MapInfo>;
    profs: Record<string, string>; // skill line -> profession name
}

/** An NPC on a zone map: id, name, x / y (0-100), faction ("a", "h", "n" both, "" unknown; lf = likely
 * only), role (v vendor, t trainer, a auctioneer, b Blackwater auctioneer), items it sells, the
 * professions it sells recipes for (pr), a trainer's profession (p) and recipes it teaches (rc). */
export interface Pin {
    i: number;
    n: string;
    x: number;
    y: number;
    f: string;
    lf?: number;
    r: "v" | "t" | "a" | "b";
    it?: number[];
    pr?: number[];
    p?: number;
    rc?: number[];
}

export interface Names {
    items: Record<string, [string, number[]]>;
    recipes: Record<string, [string, number, number[]]>;
    recipeItems: Record<string, number>;
    npcs: [number, string, number, Pin["r"]][];
}

export const ROLE_TEXT: Record<Pin["r"], string> = {
    v: "Vendor", t: "Trainer", a: "Auctioneer", b: "Blackwater auctioneer",
};

/** Where a pin goes on the map shown (0-1), or null when it isn't on it. zone: the pin's own map. */
export function place(pin: Pin, zone: string, shown: string, maps: Record<string, MapInfo>): [number, number] | null {
    if (zone === shown) return [pin.x / 100, pin.y / 100];
    const z = maps[zone];
    if (!z || !z.r || String(z.c) !== shown) return null;
    const [l, t, r, b] = z.r;
    return [l + (pin.x / 100) * (r - l), t + (pin.y / 100) * (b - t)];
}

/** The maps whose pins show on a map: itself, and on a continent every zone on it too (a few NPCs,
 * in instances, were recorded on the continent itself). */
export function zonesOn(shown: string, maps: Record<string, MapInfo>): string[] {
    const m = maps[shown];
    if (!m) return [];
    if (m.t === "zone") return [shown];
    return [shown, ...Object.keys(maps).filter((k) => String(maps[k].c) === shown)];
}

export interface Filter {
    roles: Set<Pin["r"]>;
    prof: number; // 0 = any
    side: "" | "a" | "h"; // "" = both
    item: number; // 0 = none: only vendors selling it
    recipe: number; // 0 = none: only trainers teaching it and vendors selling its recipe item
}

/** Does a pin pass the filters? recipeItem: the recipe's item (vendors selling it count). */
export function keeps(pin: Pin, f: Filter, recipeItem = 0): boolean {
    if (!f.roles.has(pin.r)) return false;
    if (f.side && pin.f && pin.f !== "n" && pin.f !== f.side) return false;
    if (f.prof && (pin.r === "v" || pin.r === "t")) {
        const profs = pin.r === "t" ? [pin.p ?? 0] : pin.pr ?? [];
        if (!profs.includes(f.prof)) return false;
    }
    if (f.item && !(pin.it ?? []).includes(f.item)) return false;
    if (f.recipe) {
        const teaches = (pin.rc ?? []).includes(f.recipe);
        const sells = recipeItem > 0 && (pin.it ?? []).includes(recipeItem);
        if (!teaches && !sells) return false;
    }
    return true;
}

export interface Hit {
    kind: "npc" | "item" | "recipe";
    id: number;
    name: string;
    zones: number[]; // where it is (NPC: its zone)
    role?: Pin["r"];
}

/** Search results for a query (2+ letters): names that start with it first, then the rest; at most
 * `max` of each kind. */
export function search(names: Names, query: string, max = 6): Hit[] {
    const q = query.trim().toLowerCase();
    if (q.length < 2) return [];
    const rank = (name: string): number => {
        const n = name.toLowerCase();
        return n.startsWith(q) ? 0 : n.includes(" " + q) ? 1 : n.includes(q) ? 2 : -1;
    };
    const pick = <T>(rows: T[], name: (r: T) => string): T[] => rows
        .map((r) => [rank(name(r)), r] as [number, T])
        .filter(([k]) => k >= 0)
        .sort((a, b) => a[0] - b[0] || name(a[1]).localeCompare(name(b[1])))
        .slice(0, max)
        .map(([, r]) => r);
    const npcs = pick(names.npcs, (r) => r[1]).map((r): Hit => ({ kind: "npc", id: r[0], name: r[1], zones: [r[2]], role: r[3] }));
    const items = pick(Object.entries(names.items), (r) => r[1][0])
        .map(([id, r]): Hit => ({ kind: "item", id: Number(id), name: r[0], zones: r[1] }));
    const recipes = pick(Object.entries(names.recipes), (r) => r[1][0])
        .map(([id, r]): Hit => ({ kind: "recipe", id: Number(id), name: r[0], zones: r[2] }));
    return [...npcs, ...items, ...recipes];
}

/** The /way command for a pin (TomTom and similar addons), like the site's Copy /way buttons. */
export function wayText(pin: Pin, zoneName: string): string {
    return `/way ${zoneName} ${pin.x.toFixed(1)} ${pin.y.toFixed(1)} ${pin.n}`;
}

/** The best map to show hits in: the continent most of the zones are on, else the first zone. */
export function bestMap(zones: number[], maps: Record<string, MapInfo>, current: string): string {
    if (!zones.length) return current;
    const here = zonesOn(current, maps);
    if (zones.some((z) => here.includes(String(z)))) return current;
    if (zones.length === 1) return String(zones[0]);
    const per: Record<string, number> = {};
    for (const z of zones) {
        const c = maps[String(z)]?.c;
        const key = c ? String(c) : String(z);
        per[key] = (per[key] ?? 0) + 1;
    }
    return Object.entries(per).sort((a, b) => b[1] - a[1])[0][0];
}

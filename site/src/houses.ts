// Which auction houses the visitor looks at: a market (region + play type), picked in the header
// (picker.ts), and the factions shown in it.
//
// The market is remembered in this browser; with nothing saved it's US Normal. ?region=eu&type=normal
// in the address overrides it for that visit (this tab) without being saved. ?h=<house> (the addon's
// links) marks that house as theirs for that page: its play type is used and it is shown, first.
// Houses are turned on and off by faction (any mix, remembered; the same factions carry across
// markets). With nothing saved, Alliance and Horde show.

import { HOUSES, REGIONS, houseKey, isRegion, CUT, type Faction, type House, type Region } from "../../server/packages/shared/src/houses.ts";

export { CUT, REGIONS, houseKey, type Faction, type House, type Region };

export interface Market {
    region: Region;
    ruleset: string;
}

export const DEFAULT_MARKET: Market = { region: "us", ruleset: "normal" };

const RULESET_ORDER = ["normal", "pvp", "rp", "rppvp"];
const RULESET_NAMES: Record<string, string> = { normal: "Normal", pvp: "PvP", rp: "RP", rppvp: "RP-PvP" };

export const SITE_HOUSES: readonly House[] = HOUSES.filter((h) => h.confirmed);

// The play types a region has, in RULESET_ORDER (KR and TW: no RP or RP-PvP).
export function rulesetsOf(region: Region): string[] {
    return RULESET_ORDER.filter((r) => SITE_HOUSES.some((h) => h.region === region && h.ruleset === r));
}

export const STORE_SHOWN = "tradebook.houses";
export const STORE_PLAY = "tradebook.playtype";
export const STORE_REGION = "tradebook.region";
export const STORE_VISIT = "tradebook.visit"; // sessionStorage: the market a link asked for
export const MARKET_EVENT = "tradebook:market"; // on document, when the header picker changes

export function rulesetName(ruleset: string): string {
    return RULESET_NAMES[ruleset] ?? ruleset;
}

export function regionName(region: Region): string {
    return region.toUpperCase();
}

// "US · Normal"
export function marketName(m: Market): string {
    return `${regionName(m.region)} · ${rulesetName(m.ruleset)}`;
}

export function siteHouse(key: string | null | undefined, region: Region = "us"): House | undefined {
    if (!key) return undefined;
    return SITE_HOUSES.find((h) => h.region === region && houseKey(h) === key.toLowerCase());
}

// PURE. A market that exists: a play type the region doesn't have becomes Normal.
export function fitMarket(region: Region, ruleset: string): Market {
    return { region, ruleset: rulesetsOf(region).includes(ruleset) ? ruleset : "normal" };
}

export interface Saved {
    region?: string | null;
    play?: string | null;
    visit?: string | null; // "eu|normal"
}

// PURE. The market an address names with ?region= and/or ?type=, over the one in use; null: neither.
export function linkedMarket(search: string, base: Market): Market | null {
    const q = new URLSearchParams(search);
    const region = (q.get("region") ?? "").toLowerCase();
    const type = (q.get("type") ?? "").toLowerCase();
    if (!isRegion(region) && !RULESET_ORDER.includes(type)) return null;
    return fitMarket(isRegion(region) ? region : base.region, RULESET_ORDER.includes(type) ? type : base.ruleset);
}

// PURE. The market a page uses: the address, else this visit's link, else the saved one, else US
// Normal. ?h= then picks the play type for that page.
export function readMarket(search: string, saved: Saved = {}): Market {
    const own = fitMarket(isRegion(saved.region) ? saved.region : DEFAULT_MARKET.region, saved.play ?? DEFAULT_MARKET.ruleset);
    const [vr, vt] = (saved.visit ?? "").split("|");
    const visit = isRegion(vr) ? fitMarket(vr, vt ?? "") : own;
    const m = linkedMarket(search, visit) ?? visit;
    const mine = siteHouse(new URLSearchParams(search).get("h"), m.region);
    return mine ? { region: m.region, ruleset: mine.ruleset } : m;
}

export interface Choice {
    market: Market;
    houses: House[]; // the market's houses (the toggles)
    shown: House[]; // in SITE_HOUSES order, the visitor's own house first
    mine: House | undefined; // from ?h=
}

// PURE. search = location.search, shown = the stored list ("normal-alliance,normal-horde") or null.
export function readChoice(search: string, shownKeys: string | null, saved: Saved = {}): Choice {
    const market = readMarket(search, saved);
    const mine = siteHouse(new URLSearchParams(search).get("h"), market.region);
    const houses = SITE_HOUSES.filter((h) => h.region === market.region && h.ruleset === market.ruleset);
    const factions = new Set((shownKeys ?? "").split(",").map((k) => siteHouse(k)).filter((h): h is House => !!h).map((h) => h.faction));
    let shown = houses.filter((h) => factions.size ? factions.has(h.faction) : h.faction !== "Blackwater");
    if (mine) shown = [mine, ...shown.filter((h) => h !== mine)];
    return { market, houses, shown, mine };
}

// PURE. The stored list after turning one house on or off (at least one stays on).
export function toggled(shown: readonly House[], h: House): string {
    const on = shown.includes(h) ? shown.filter((x) => x !== h) : [...shown, h];
    const keep = on.length ? on : [h];
    return SITE_HOUSES.filter((x) => keep.includes(x)).map(houseKey).join(",");
}

// PURE. The faction house the Blackwater note compares against: the visitor's own, else the only
// faction house shown; none when that's unclear.
export function compareHouse(choice: Choice): House | undefined {
    if (choice.mine) return choice.mine.faction === "Blackwater" ? undefined : choice.mine;
    const faction = choice.shown.filter((h) => h.faction !== "Blackwater");
    return faction.length === 1 ? faction[0] : undefined;
}

export function load(key: string, session = false): string | null {
    try {
        return (session ? window.sessionStorage : window.localStorage).getItem(key);
    } catch {
        return null; // private window or storage off: nothing is remembered
    }
}

export function save(key: string, value: string | null, session = false): void {
    try {
        const store = session ? window.sessionStorage : window.localStorage;
        if (value === null) store.removeItem(key);
        else store.setItem(key, value);
    } catch {
        /* not kept */
    }
}

function saved(): Saved {
    return { region: load(STORE_REGION), play: load(STORE_PLAY), visit: load(STORE_VISIT, true) };
}

// Once per page: a link's ?region= / ?type= holds for the rest of the visit.
export function keepLinkedMarket(): void {
    const m = linkedMarket(window.location.search, readMarket("", saved()));
    if (m) save(STORE_VISIT, `${m.region}|${m.ruleset}`, true);
}

export function currentMarket(): Market {
    return readMarket(window.location.search, saved());
}

// The visitor's choice now (address, visit, stored market, stored houses).
export function currentChoice(): Choice {
    return readChoice(window.location.search, load(STORE_SHOWN), saved());
}

// The header picker: save the market, drop what the address asked for, tell the page.
export function setMarket(m: Market): void {
    save(STORE_REGION, m.region);
    save(STORE_PLAY, m.ruleset);
    save(STORE_VISIT, null, true);
    const url = new URL(window.location.href);
    for (const k of ["region", "type", "h"]) url.searchParams.delete(k);
    if (url.href !== window.location.href) window.history.replaceState(window.history.state, "", url.toString());
    document.dispatchEvent(new CustomEvent(MARKET_EVENT));
}

// One button per house of the market, for the "which houses" bars.
export function houseButtons(houses: readonly House[], on: (h: House) => boolean, label = "Auction houses"): string {
    return `<div class="seg" role="group" aria-label="${label}">${houses.map((h) =>
        `<button type="button" class="house ${h.faction.toLowerCase()}" data-house="${houseKey(h)}" aria-pressed="${on(h)}">${h.faction}</button>`).join("")}</div>`;
}

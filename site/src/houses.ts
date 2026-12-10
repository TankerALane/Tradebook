// Which auction houses the visitor looks at. Houses come from the price server's list; the site
// offers only confirmed ones (Normal for now: docs/PLAN.md).
//
// The visitor turns houses on and off (any mix, remembered in this browser). With nothing saved,
// Alliance and Horde show and the box asks them to pick. ?h=<house> in the address (the addon's
// links) marks that house as theirs for that page: it is shown, first, without being saved.

import { HOUSES, houseKey, CUT, type Faction, type House } from "../../server/packages/shared/src/houses.ts";

export { CUT, houseKey, type Faction, type House };

export const SITE_HOUSES: readonly House[] = HOUSES.filter((h) => h.region === "us" && h.confirmed);

export const STORE_SHOWN = "tradebook.houses";

const RULESET_NAMES: Record<string, string> = { normal: "Normal" };

export function rulesetName(ruleset: string): string {
    return RULESET_NAMES[ruleset] ?? ruleset;
}

export function houseName(h: House): string {
    return `${rulesetName(h.ruleset)} · ${h.faction}`;
}

export function siteHouse(key: string | null | undefined): House | undefined {
    if (!key) return undefined;
    return SITE_HOUSES.find((h) => houseKey(h) === key.toLowerCase());
}

export interface Choice {
    shown: House[]; // in SITE_HOUSES order, the visitor's own house first
    mine: House | undefined; // from ?h=
    saved: boolean; // false: nothing saved yet (the box asks them to pick)
}

// PURE. search = location.search, saved = the stored list ("normal-alliance,normal-horde") or null.
export function readChoice(search: string, saved: string | null): Choice {
    const mine = siteHouse(new URLSearchParams(search).get("h"));
    const keys = (saved ?? "").split(",").map(siteHouse).filter((h): h is House => !!h);
    const isSaved = saved !== null && keys.length > 0;
    let shown = isSaved ? SITE_HOUSES.filter((h) => keys.includes(h)) : SITE_HOUSES.filter((h) => h.faction !== "Blackwater");
    if (mine) shown = [mine, ...shown.filter((h) => h !== mine)];
    return { shown, mine, saved: isSaved };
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

export function load(key: string): string | null {
    try {
        return window.localStorage.getItem(key);
    } catch {
        return null; // private window or storage off: nothing is remembered
    }
}

export function save(key: string, value: string | null): void {
    try {
        if (value === null) window.localStorage.removeItem(key);
        else window.localStorage.setItem(key, value);
    } catch {
        /* not kept */
    }
}

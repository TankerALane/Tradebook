// Which auction houses the visitor looks at. Houses come from the price server's list; the site
// offers the play types (rulesets) with at least one house confirmed in game (docs/PLAN.md). A house
// in such a play type that isn't confirmed itself (PvP Horde) is shown with a "Not confirmed" tag.
//
// The visitor picks a play type in the header (playtype.ts; remembered in this browser) and turns
// houses on and off by faction (any mix, remembered; the same factions carry across play types). With
// nothing saved, Alliance and Horde show and the box asks them to pick. ?h=<house> in the address (the
// addon's links) marks that house as theirs for that page: its play type is used and it is shown,
// first, without either being saved.

import { HOUSES, houseKey, CUT, type Faction, type House } from "../../server/packages/shared/src/houses.ts";

export { CUT, houseKey, type Faction, type House };

const RULESET_ORDER = ["normal", "pvp", "rp", "rppvp"];
const RULESET_NAMES: Record<string, string> = { normal: "Normal", pvp: "PvP", rp: "RP", rppvp: "RP-PvP" };

const US = HOUSES.filter((h) => h.region === "us");
// Play types on the site, in RULESET_ORDER: those with a confirmed house.
export const SITE_RULESETS: readonly string[] = RULESET_ORDER.filter((r) => US.some((h) => h.ruleset === r && h.confirmed));
export const SITE_HOUSES: readonly House[] = US.filter((h) => SITE_RULESETS.includes(h.ruleset));

export const STORE_SHOWN = "tradebook.houses";
export const STORE_PLAY = "tradebook.playtype";
export const PLAY_EVENT = "tradebook:playtype"; // on document, when the header picker changes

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

// PURE. The play type a page uses: the linked house's, else the saved one, else the first.
export function playType(search: string, savedPlay: string | null): string {
    const mine = siteHouse(new URLSearchParams(search).get("h"));
    if (mine) return mine.ruleset;
    return savedPlay && SITE_RULESETS.includes(savedPlay) ? savedPlay : SITE_RULESETS[0];
}

export interface Choice {
    ruleset: string; // the play type shown
    houses: House[]; // that play type's houses (the toggles)
    shown: House[]; // in SITE_HOUSES order, the visitor's own house first
    mine: House | undefined; // from ?h=
    saved: boolean; // false: nothing saved yet (the box asks them to pick)
}

// PURE. search = location.search, saved = the stored list ("normal-alliance,normal-horde") or null,
// savedPlay = the stored play type or null.
export function readChoice(search: string, saved: string | null, savedPlay: string | null = null): Choice {
    const mine = siteHouse(new URLSearchParams(search).get("h"));
    const ruleset = playType(search, savedPlay);
    const houses = SITE_HOUSES.filter((h) => h.ruleset === ruleset);
    const factions = new Set((saved ?? "").split(",").map(siteHouse).filter((h): h is House => !!h).map((h) => h.faction));
    const isSaved = saved !== null && factions.size > 0;
    let shown = houses.filter((h) => isSaved ? factions.has(h.faction) : h.faction !== "Blackwater");
    if (mine) shown = [mine, ...shown.filter((h) => h !== mine)];
    return { ruleset, houses, shown, mine, saved: isSaved };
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

// The visitor's choice now (address, stored houses, stored play type).
export function currentChoice(): Choice {
    return readChoice(window.location.search, load(STORE_SHOWN), load(STORE_PLAY));
}

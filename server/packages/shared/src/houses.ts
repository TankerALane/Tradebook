// The auction houses Tradebook tracks. Blizzard's API doesn't say which ruleset a house belongs
// to (docs/research/blizzard_api.md): every ruleset's index lists the same 15 houses, in 5 sets of
// Alliance / Horde / Blackwater. Set b is Normal (all three confirmed in game 2026-12-07/08) and set a
// is PvP (Alliance and Blackwater confirmed 2026-12-11; Horde follows the set pattern, not scanned yet),
// set d is RP (all three confirmed 2026-12-11) and set e is RP-PvP (Alliance and Blackwater confirmed
// 2026-12-11; Horde by the pattern): docs/research/ah_ingame.md. Set c has had no auctions; it keeps a set name
// until confirmed (tools/probe-api/match-house.mjs).
// EU is added by config later (region "eu" with its own list).

export type Faction = "Alliance" | "Horde" | "Blackwater";

export interface House {
    id: number; // Blizzard's house id
    region: string;
    ruleset: string; // "normal", "pvp", "rp", "rppvp" (the addon's play types), or "set-c" while unknown
    faction: Faction;
    confirmed: boolean;
}

// Any ruleset id works in the URL (the dump is the same); 2 = Normal.
export const RULESET_URL_ID = 2;

export const CUT: Record<Faction, number> = { Alliance: 0.05, Horde: 0.05, Blackwater: 0.15 };

type Three<T> = [T, T, T];

// confirmed: one flag for all three, or one per house (Alliance, Horde, Blackwater).
function set(region: string, ruleset: string, confirmed: boolean | Three<boolean>, ids: Three<number>): House[] {
    const factions: Faction[] = ["Alliance", "Horde", "Blackwater"];
    return ids.map((id, i) => ({ id, region, ruleset, faction: factions[i],
        confirmed: typeof confirmed === "boolean" ? confirmed : confirmed[i] }));
}

export const HOUSES: readonly House[] = [
    ...set("us", "pvp", [true, false, true], [110, 113, 116]),
    ...set("us", "normal", true, [111, 114, 117]),
    ...set("us", "set-c", false, [112, 115, 118]), // empty so far (held back: Hardcore?)
    ...set("us", "rp", true, [119, 120, 121]),
    ...set("us", "rppvp", [true, false, true], [123, 124, 125]),
];

// The website's house key ("normal-horde"; the addon's ?h= links use the same).
export function houseKey(h: Pick<House, "ruleset" | "faction">): string {
    return `${h.ruleset}-${h.faction.toLowerCase()}`;
}

export function houseByKey(key: string, region = "us"): House | undefined {
    return HOUSES.find((h) => h.region === region && houseKey(h) === key);
}

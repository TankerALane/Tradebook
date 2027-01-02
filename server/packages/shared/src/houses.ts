// The auction houses Tradebook tracks, in every region. Blizzard's API names each house's faction but
// never says which ruleset (play type) it belongs to (docs/research/blizzard_api.md): every ruleset's
// index lists the same 15 houses, in 5 sets of Alliance / Horde / Blackwater, with the same ids in
// every region. What the map rests on:
//   US: Normal and RP fully matched in game; PvP and RP-PvP matched in game for Alliance and
//       Blackwater, their Horde houses (113, 124) by the API's name and the set (2027-01-02);
//   EU, KR, TW: the same ids. KR and TW have only the PvP and Normal rulesets, and only those two
//       sets have listings there, which fits.
// 112 / 115 / 118 are empty in every region (Hardcore, as reported) and left out.
//
// House ids repeat across regions, so a house has two numbers: blizzardId (in the API's URLs) and id,
// Tradebook's own, unique everywhere: blizzardId + 1000 * the region's place in REGIONS. US ids are
// unchanged, so the history from before the other regions still fits.

export type Faction = "Alliance" | "Horde" | "Blackwater";

export type Region = "us" | "eu" | "kr" | "tw";
export const REGIONS: readonly Region[] = ["us", "eu", "kr", "tw"]; // never reorder: house ids depend on it

export function isRegion(v: unknown): v is Region {
    return typeof v === "string" && (REGIONS as readonly string[]).includes(v);
}

export interface House {
    id: number; // Tradebook's house id, unique across regions
    blizzardId: number; // the id in Blizzard's API, the same in every region
    region: Region;
    ruleset: string; // "normal", "pvp", "rp", "rppvp" (the addon's play types)
    faction: Faction;
    confirmed: boolean;
}

// Any ruleset id works in the URL (the dump is the same); 2 = Normal.
export const RULESET_URL_ID = 2;

export const CUT: Record<Faction, number> = { Alliance: 0.05, Horde: 0.05, Blackwater: 0.15 };

type Three<T> = [T, T, T];

function set(region: Region, ruleset: string, ids: Three<number>): House[] {
    const factions: Faction[] = ["Alliance", "Horde", "Blackwater"];
    return ids.map((blizzardId, i) => ({ id: blizzardId + 1000 * REGIONS.indexOf(region), blizzardId, region, ruleset,
        faction: factions[i], confirmed: true }));
}

export const HOUSES: readonly House[] = REGIONS.flatMap((region) => [
    ...set(region, "pvp", [110, 113, 116]),
    ...set(region, "normal", [111, 114, 117]),
    ...(region === "us" || region === "eu" ? [
        ...set(region, "rp", [119, 120, 121]),
        ...set(region, "rppvp", [123, 124, 125]),
    ] : []),
]);

// The website's house key ("normal-horde"; the addon's ?h= links use the same).
export function houseKey(h: Pick<House, "ruleset" | "faction">): string {
    return `${h.ruleset}-${h.faction.toLowerCase()}`;
}

export function houseByKey(key: string, region: Region = "us"): House | undefined {
    return HOUSES.find((h) => h.region === region && houseKey(h) === key);
}

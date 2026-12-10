// Character lookup, the parts shared by the Pages Function (functions/api/character.ts) and the
// page (charpage.ts). PURE: no fetch, no DOM. Forever characters have a name and a surname and no
// realm; Blizzard's profile API takes them as "name-surname" in lower case.

export interface Known {
    id: number; // Blizzard API recipe id (not the spell id the recipe pages use)
    name: string;
}

export interface Profession {
    id: number; // skill line (171 Alchemy, 197 Tailoring, ...), the same ids the site uses
    name: string;
    primary: boolean;
    skill: number;
    max: number;
    known: Known[];
}

export interface CharInfo {
    name: string;
    surname: string;
    level: number;
    race: string;
    cls: string;
    faction: string; // "Alliance" | "Horde"
    ruleset: string | null; // "Normal", ...
    guild: string | null;
    lastLogin: number | null; // seconds
    professions: Profession[];
}

// PURE. "Aria Brightwind", "aria-brightwind" -> "aria-brightwind"; null when
// it isn't two names of letters (2 to 12 each, like the game allows).
export function characterSlug(input: string): string | null {
    const parts = input.trim().toLowerCase().split(/[\s-]+/).filter(Boolean);
    if (parts.length !== 2 || !parts.every((p) => /^\p{L}{2,12}$/u.test(p))) return null;
    return parts.join("-");
}

type Json = Record<string, unknown>;
const obj = (v: unknown): Json => (v && typeof v === "object" ? v as Json : {});
const str = (v: unknown): string => (typeof v === "string" ? v : "");
const num = (v: unknown): number => (typeof v === "number" && Number.isFinite(v) ? v : 0);
const nameOf = (v: unknown): string => str(obj(v).name);

// PURE. Only what the page shows, from Blizzard's profile and professions answers (professions
// null when Blizzard has none for the character).
export function shapeCharacter(profile: unknown, professions: unknown): CharInfo {
    const p = obj(profile);
    const out: CharInfo = {
        name: str(p.name), surname: str(p.surname), level: num(p.level), race: nameOf(p.race), cls: nameOf(p.character_class),
        faction: nameOf(p.faction), ruleset: nameOf(p.ruleset) || null, guild: nameOf(p.guild) || null,
        lastLogin: p.last_login_timestamp ? Math.floor(num(p.last_login_timestamp) / 1000) : null, professions: [],
    };
    const pr = obj(professions);
    for (const [group, primary] of [["primaries", true], ["secondaries", false]] as const) {
        const list = Array.isArray(pr[group]) ? pr[group] as unknown[] : [];
        for (const entry of list) {
            const e = obj(entry), prof = obj(e.profession);
            const tiers = Array.isArray(e.tiers) ? e.tiers.map(obj) : [];
            const known: Known[] = [];
            for (const t of tiers) {
                for (const k of Array.isArray(t.known_recipes) ? t.known_recipes : []) {
                    const kr = obj(k);
                    if (str(kr.name)) known.push({ id: num(kr.id), name: str(kr.name) });
                }
            }
            out.professions.push({
                id: num(prof.id), name: str(prof.name), primary,
                skill: Math.max(0, ...tiers.map((t) => num(t.skill_points))),
                max: Math.max(0, ...tiers.map((t) => num(t.max_skill_points))),
                known,
            });
        }
    }
    return out;
}

// One recipe of a profession as data/recipes.json lists it: [spell id, name, skill to learn (0 =
// unknown), how to learn it ("trainer vendor ..."), made item's quality].
export type RecipeRow = [number, string, number, string, number];

// PURE. Splits a profession's recipes into known and not yet, matching Blizzard's recipe names to
// the site's (the ids differ). Known names with no recipe page (abilities like "Disenchant") are
// left out.
export function matchRecipes(rows: readonly RecipeRow[], known: readonly Known[]): { known: RecipeRow[]; missing: RecipeRow[] } {
    const names = new Set(known.map((k) => k.name.toLowerCase()));
    const out = { known: [] as RecipeRow[], missing: [] as RecipeRow[] };
    for (const r of rows) (names.has(r[1].toLowerCase()) ? out.known : out.missing).push(r);
    return out;
}

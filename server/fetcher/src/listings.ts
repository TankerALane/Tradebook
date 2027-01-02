// Single listings between two dumps: what the sales estimates (sales.ts) need to remember about each,
// and the small file they're kept in ({rawDir}/{region}/{house}/state.bin.gz, replaced every update).
// Listings never go into the database; a listing is forgotten as soon as it has ended.
import { readFile, rename, writeFile } from "node:fs/promises";
import { promisify } from "node:util";
import { gunzip, gzip } from "node:zlib";

export interface Listing {
    id: number;
    item: number;
    variant: number; // gear with other bonuses or random stats counts as another item (0 for trade goods)
    unit: number; // copper per unit
    qty: number;
    left: number; // time left: index into LEFT_MIN_S
    tradeGood: boolean;
    after: number; // posted after this time (seconds): the dump before the first one that had it; 0 unknown
    start: number; // time left when first seen, which tells its length; -1 unknown
    fair: number; // fairly priced when posted: 1 yes, 0 no, -1 unknown (already up when following began)
}

export interface Snapshot {
    at: number; // seconds
    listings: Listing[];
}

// Blizzard's time_left, checked on a week of dumps (2027-01-02): SHORT < 30 min, MEDIUM 30 min - 2 h,
// LONG 2 - 12 h, VERY_LONG > 12 h.
export const LEFT: Record<string, number> = { SHORT: 0, MEDIUM: 1, LONG: 2, VERY_LONG: 3 };
export const LEFT_MIN_S: readonly number[] = [0, 1800, 2 * 3600, 12 * 3600]; // the least time each one means
// The length of a listing first seen with that much time left (2, 8 and 24 hours can be picked in game).
export const LENGTH_S: readonly number[] = [0, 2 * 3600, 8 * 3600, 24 * 3600];

// PURE. A number for a gear item's bonuses and modifiers (FNV-1a).
export function variantOf(bonus?: readonly number[], modifiers?: readonly { type: number; value: number }[]): number {
    if (!bonus?.length && !modifiers?.length) return 0;
    const text = `${[...(bonus ?? [])].sort((a, b) => a - b).join(",")}|${(modifiers ?? []).map((m) => `${m.type}:${m.value}`).sort().join(",")}`;
    let h = 0x811c9dc5;
    for (let i = 0; i < text.length; i++) h = Math.imul(h ^ text.charCodeAt(i), 0x01000193);
    return h | 0;
}

const MAGIC = 0x54425331; // "TBS1"
const ROW = 8 + 8 + 4 + 4 + 4 + 4 + 1 + 1 + 1 + 1;

// PURE. A snapshot as bytes, and back (undefined when it isn't one).
export function encode(s: Snapshot): Buffer {
    const b = Buffer.allocUnsafe(16 + s.listings.length * ROW);
    b.writeUInt32LE(MAGIC, 0);
    b.writeUInt32LE(s.listings.length, 4);
    b.writeDoubleLE(s.at, 8);
    let o = 16;
    for (const l of s.listings) {
        b.writeDoubleLE(l.id, o);
        b.writeDoubleLE(l.unit, o + 8);
        b.writeInt32LE(l.item, o + 16);
        b.writeInt32LE(l.variant, o + 20);
        b.writeInt32LE(l.qty, o + 24);
        b.writeUInt32LE(l.after, o + 28);
        b.writeInt8(l.left, o + 32);
        b.writeInt8(l.tradeGood ? 1 : 0, o + 33);
        b.writeInt8(l.start, o + 34);
        b.writeInt8(l.fair, o + 35);
        o += ROW;
    }
    return b;
}

export function decode(b: Buffer): Snapshot | undefined {
    if (b.length < 16 || b.readUInt32LE(0) !== MAGIC) return undefined;
    const n = b.readUInt32LE(4);
    if (b.length !== 16 + n * ROW) return undefined;
    const listings: Listing[] = [];
    for (let i = 0, o = 16; i < n; i++, o += ROW) {
        listings.push({ id: b.readDoubleLE(o), unit: b.readDoubleLE(o + 8), item: b.readInt32LE(o + 16),
            variant: b.readInt32LE(o + 20), qty: b.readInt32LE(o + 24), after: b.readUInt32LE(o + 28),
            left: b.readInt8(o + 32), tradeGood: b.readInt8(o + 33) === 1, start: b.readInt8(o + 34), fair: b.readInt8(o + 35) });
    }
    return { at: b.readDoubleLE(8), listings };
}

const pack = promisify(gzip), unpack = promisify(gunzip);

export async function saveState(file: string, s: Snapshot): Promise<void> {
    await writeFile(`${file}.part`, await pack(encode(s), { level: 1 }));
    await rename(`${file}.part`, file);
}

// The snapshot saved last, or undefined (none yet, or the file is damaged: following starts over).
export async function loadState(file: string): Promise<Snapshot | undefined> {
    try {
        return decode(await unpack(await readFile(file)));
    } catch {
        return undefined;
    }
}

// Raw dumps on disk ({rawDir}/{region}/{house}/{kind}-{time}.json.gz, kept RAW_DAYS days) and
// reading them back as a stream: memory stays low however big the dump is.
import { createReadStream } from "node:fs";
import { mkdir, readdir, rm } from "node:fs/promises";
import { join } from "node:path";
import { createGunzip } from "node:zlib";
import { pipeline } from "node:stream/promises";
import { Writable } from "node:stream";
import StreamJson from "stream-json";
import Pick from "stream-json/filters/Pick.js";
import StreamArray from "stream-json/streamers/StreamArray.js";
import { ItemListings } from "@tradebook/shared";
import { LEFT, variantOf, type Listing } from "./listings.js";

export type Kind = "items" | "commodities";

// PURE. "20261209T202312Z" for a time (sorts in time order).
export function stamp(d: Date): string {
    return d.toISOString().replace(/[-:]/g, "").replace(/\.\d+Z$/, "Z");
}

// PURE. The time back from a raw file's name, or undefined.
export function stampTime(name: string): Date | undefined {
    const m = name.match(/-(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z\.json\.gz$/);
    return m ? new Date(Date.UTC(+m[1], +m[2] - 1, +m[3], +m[4], +m[5], +m[6])) : undefined;
}

export function houseDir(rawDir: string, region: string, houseId: number): string {
    return join(rawDir, region, String(houseId));
}

export function rawName(kind: Kind, lastModified: Date): string {
    return `${kind}-${stamp(lastModified)}.json.gz`;
}

// The newest raw dump of a kind in a house's folder: { file, time }, or undefined.
export async function newestRaw(dir: string, kind: Kind): Promise<{ file: string; time: Date } | undefined> {
    let names: string[];
    try {
        names = await readdir(dir);
    } catch {
        return undefined;
    }
    const mine = names.filter((n) => n.startsWith(`${kind}-`) && stampTime(n) !== undefined).sort();
    const last = mine.at(-1);
    const time = last && stampTime(last);
    return last && time ? { file: join(dir, last), time } : undefined;
}

export async function ensureDir(dir: string): Promise<void> {
    await mkdir(dir, { recursive: true });
}

// PURE. Which raw files to delete: older than `days`, but never the newest of each kind (it's
// needed when only the other kind changes).
export function oldRaw(names: string[], now: Date, days: number): string[] {
    const cutoff = now.getTime() - days * 86_400_000;
    const newest = new Map<string, string>();
    for (const n of names.filter((x) => stampTime(x) !== undefined).sort()) newest.set(n.split("-")[0], n);
    const keep = new Set(newest.values());
    return names.filter((n) => {
        const t = stampTime(n);
        return t !== undefined && t.getTime() < cutoff && !keep.has(n);
    });
}

export async function pruneRaw(dir: string, now: Date, days: number): Promise<number> {
    let names: string[];
    try {
        names = await readdir(dir);
    } catch {
        return 0;
    }
    const old = oldRaw(names, now, days);
    for (const n of old) await rm(join(dir, n), { force: true });
    return old.length;
}

export interface Auction {
    id?: number;
    time_left?: string;
    item?: { id?: number; bonus_lists?: number[]; modifiers?: { type: number; value: number }[] };
    buyout?: number;
    unit_price?: number;
    quantity?: number;
}

// PURE. One auction into the listings: item auctions have a buyout for the whole listing (bid-only
// ones are left out), commodities a unit_price.
export function addAuction(into: ItemListings, a: Auction): void {
    const id = a.item?.id;
    const qty = a.quantity ?? 0;
    if (!Number.isInteger(id) || !(qty > 0)) return;
    const unit = a.unit_price ?? (a.buyout ? Math.floor(a.buyout / qty) : 0);
    if (unit > 0) into.add(id as number, unit, qty);
}

// PURE. One auction as a listing to follow (sales.ts); null for bid-only and odd ones.
export function toListing(a: Auction, tradeGood: boolean): Listing | null {
    const item = a.item?.id, qty = a.quantity ?? 0, left = LEFT[a.time_left ?? ""];
    if (!Number.isInteger(a.id) || !Number.isInteger(item) || !(qty > 0) || left === undefined) return null;
    const unit = a.unit_price ?? (a.buyout ? Math.floor(a.buyout / qty) : 0);
    if (!(unit > 0)) return null;
    return { id: a.id as number, item: item as number, variant: tradeGood ? 0 : variantOf(a.item?.bonus_lists, a.item?.modifiers),
        unit, qty, left, tradeGood, after: 0, start: -1, fair: -1 };
}

// Read a gzipped dump's "auctions" array into `into`, and every listing into `rows` when given.
// Returns how many auctions were read.
export async function readDump(file: string, into: ItemListings, rows?: Listing[], tradeGoods = false): Promise<number> {
    let n = 0;
    await pipeline(
        createReadStream(file),
        createGunzip(),
        StreamJson.parser(),
        Pick.pick({ filter: "auctions" }),
        StreamArray.streamArray(),
        new Writable({
            objectMode: true,
            write(chunk: { value: Auction }, _enc, done) {
                addAuction(into, chunk.value);
                const l = rows && toListing(chunk.value, tradeGoods);
                if (l) rows.push(l);
                n++;
                done();
            },
        }),
    );
    return n;
}

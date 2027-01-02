import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { toListing } from "./dump.js";
import { decode, encode, loadState, saveState, variantOf, type Listing, type Snapshot } from "./listings.js";
import { compare, couldExpire, type Tally } from "./sales.js";

const H = 3600;
const T0 = 1_798_848_000;
const OPTS = { fairPercent: 10, wildTimes: 3 };
const [SHORT, MEDIUM, LONG, VLONG] = [0, 1, 2, 3];

// A trade good listing that was already up when following began, unless told otherwise.
const tg = (id: number, unit: number, qty: number, more: Partial<Listing> = {}): Listing =>
    ({ id, item: 2589, variant: 0, unit, qty, left: LONG, tradeGood: true, after: 0, start: -1, fair: -1, ...more });
const gear = (id: number, unit: number, more: Partial<Listing> = {}): Listing => tg(id, unit, 1, { item: 7000, tradeGood: false, ...more });
const copy = (l: Listing[]): Listing[] => l.map((x) => ({ ...x }));
const market = (m: Record<number, number>) => new Map(Object.entries(m).map(([k, v]) => [Number(k), { market: v }]));

function run(before: Listing[], after: Listing[], opts: { gap?: number; was?: Record<number, number>; now?: Record<number, number> } = {}) {
    const was = opts.was ?? { 2589: 100, 7000: 100 };
    return compare({ at: T0, listings: copy(before) }, copy(after), T0 + (opts.gap ?? H), market(was), market(opts.now ?? was), OPTS);
}
const counts = (t: Tally | undefined) => {
    assert.ok(t);
    const { prices, ...rest } = t;
    return { ...Object.fromEntries(Object.entries(rest).filter(([, v]) => v !== 0)), prices: [...prices] };
};

test("posted: new ids, in units, fairly priced up to 10% above the market", () => {
    const r = run([tg(10, 100, 5)], [tg(10, 100, 5), tg(11, 110, 20), tg(12, 111, 3)]);
    assert.ok(r.ok);
    assert.deepEqual(counts(r.items.get(2589)), { posted: 23, postedFair: 20, prices: [] });
    const l = r.state.listings;
    assert.deepEqual([l[1].after, l[1].start, l[1].fair, l[2].fair, l[0].fair], [T0, LONG, 1, 0, -1]);
});

test("sold, partial: the same id with fewer units", () => {
    const r = run([tg(10, 100, 20, { fair: 1 })], [tg(10, 100, 5)]);
    assert.deepEqual(counts(r.items.get(2589)), { sold: 15, fairSold: 15, sales: 1, prices: [[100, 15]] });
});

test("trade goods that vanish early: the cheapest was sold, an undercut one cancelled", () => {
    const r = run([tg(10, 90, 20), tg(11, 100, 20), tg(12, 120, 7)], [tg(11, 100, 20)]);
    assert.deepEqual(counts(r.items.get(2589)), { sold: 20, sales: 1, cancelled: 7, prices: [[90, 20]] });
    const even = run([tg(10, 100, 20), tg(11, 100, 20)], [tg(11, 100, 20)]); // the same price counts as cheapest
    assert.equal(even.items.get(2589)?.sold, 20);
    const none = run([tg(10, 100, 20)], []); // the last one up
    assert.equal(none.items.get(2589)?.sold, 20);
});

test("a cheaper listing put up since: still a sale, with doubt, and its price counts", () => {
    const r = run([tg(10, 100, 20), tg(11, 105, 5)], [tg(11, 105, 5), tg(12, 80, 3)]);
    assert.deepEqual(counts(r.items.get(2589)), { sold: 20, soldDoubt: 20, sales: 1, posted: 3, postedFair: 3, prices: [[100, 20]] });
});

test("relisted: only after being undercut; the new one isn't posted", () => {
    const r = run([tg(10, 100, 20), tg(11, 90, 5)], [tg(11, 90, 5), tg(12, 89, 20)]);
    assert.deepEqual(counts(r.items.get(2589)), { relisted: 20, prices: [] });
    assert.equal(r.state.listings[1].fair, 1); // still followed
    // Dearer than before, or another quantity: no relist.
    const no = run([tg(10, 100, 20), tg(11, 90, 5)], [tg(11, 90, 5), tg(12, 101, 20), tg(13, 89, 19)]);
    assert.deepEqual(counts(no.items.get(2589)), { cancelled: 20, posted: 39, postedFair: 39, prices: [] });
    // One new listing explains one old one.
    const two = run([tg(9, 100, 20), tg(10, 100, 20), tg(11, 90, 5)], [tg(11, 90, 5), tg(12, 89, 20)]);
    assert.deepEqual(counts(two.items.get(2589)), { relisted: 20, cancelled: 20, prices: [] });
});

test("the cheapest one sold, though the same stack size went up for less", () => {
    const r = run([tg(10, 90, 20), tg(11, 100, 5)], [tg(11, 100, 5), tg(12, 85, 20)]);
    assert.deepEqual(counts(r.items.get(2589)), { sold: 20, soldDoubt: 20, sales: 1, posted: 20, postedFair: 20, prices: [[90, 20]] });
});

test("expired or unclear: under 2 hours left, never sold", () => {
    for (const left of [SHORT, MEDIUM]) {
        const r = run([tg(10, 90, 20, { left, fair: 1 })], []);
        assert.deepEqual(counts(r.items.get(2589)), { unclear: 20, fairUnclear: 20, prices: [] });
    }
});

test("a listing that vanished before its length was up can't have expired", () => {
    const at = T0 + H;
    const two = tg(10, 90, 20, { left: MEDIUM, start: MEDIUM });
    assert.equal(couldExpire({ ...two, after: T0 - H }, H, at), false); // a 2-hour one seen once: at most 2 h old
    assert.equal(couldExpire({ ...two, after: T0 - H }, H + 10, at + 10), false); // dumps some seconds late
    assert.equal(couldExpire({ ...two, after: T0 - 2 * H }, H, at), true); // seen twice: up to 3 h old
    assert.equal(couldExpire({ ...two, after: 0, start: -1 }, H, at), true); // age unknown
    assert.equal(couldExpire(tg(1, 1, 1, { left: MEDIUM, start: LONG, after: T0 - 6 * H }), H, at), false); // 8 h, 7 h old
    assert.equal(couldExpire(tg(1, 1, 1, { left: MEDIUM, start: LONG, after: T0 - 8 * H }), H, at), true);
    const r = run([{ ...two, after: T0 - H }, tg(11, 95, 5)], [tg(11, 95, 5)]);
    assert.equal(r.items.get(2589)?.sold, 20);
});

test("the real time between dumps counts, not an assumed hour", () => {
    assert.equal(couldExpire(tg(1, 1, 1, { left: LONG }), 2 * H, T0), false);
    assert.equal(couldExpire(tg(1, 1, 1, { left: LONG }), 2.5 * H, T0), true); // LONG may mean just over 2 h
    assert.equal(couldExpire(tg(1, 1, 1, { left: VLONG }), 3 * H, T0), false);
    assert.equal(run([tg(10, 90, 20)], [], { gap: 2.5 * H }).items.get(2589)?.unclear, 20);
});

test("trade goods far above last hour's price aren't sales", () => {
    const r = run([tg(10, 301, 1)], [], { was: { 2589: 100 } });
    assert.deepEqual(counts(r.items.get(2589)), { unclear: 1, prices: [] });
    assert.equal(run([tg(10, 300, 1)], [], { was: { 2589: 100 } }).items.get(2589)?.sold, 1);
});

test("gear: sold when it vanishes early; doubtful when a cheaper one stayed or the price was wild", () => {
    const r = run([gear(10, 90), gear(11, 100), gear(12, 130)], [gear(11, 100)]);
    assert.deepEqual(counts(r.items.get(7000)), { sold: 2, soldDoubt: 1, sales: 1, prices: [[90, 1]] });
    assert.equal(run([gear(10, 900)], []).items.get(7000)?.soldDoubt, 1);
});

test("gear: another version is another item, for undercutting and for relists", () => {
    const owl = variantOf([101]), bear = variantOf([102]);
    assert.notEqual(owl, bear);
    const r = run([gear(10, 100, { variant: owl }), gear(11, 50, { variant: bear })], [gear(11, 50, { variant: bear })]);
    assert.deepEqual(counts(r.items.get(7000)), { sold: 1, sales: 1, prices: [[100, 1]] });
    const re = run([gear(10, 100, { variant: owl }), gear(11, 90, { variant: owl })],
        [gear(11, 90, { variant: owl }), gear(12, 89, { variant: bear })]);
    assert.equal(re.items.get(7000)?.relisted, 0);
    assert.equal(variantOf([2, 1], []), variantOf([1, 2]));
    assert.equal(variantOf(), 0);
});

test("no data, not zero sales: the first dump, long gaps, and when most listings go at once", () => {
    const first = compare(undefined, [tg(1, 100, 1)], T0, market({}), market({}), OPTS);
    assert.deepEqual([first.ok, first.reason, first.items.size, first.state.listings.length], [false, "first", 0, 1]);
    const gap = run([tg(10, 100, 5, { fair: 1, after: 5, start: LONG })], [tg(10, 100, 4), tg(11, 100, 1)], { gap: 3 * H + 1 });
    assert.deepEqual([gap.ok, gap.reason, gap.items.size], [false, "gap", 0]);
    assert.deepEqual([gap.state.listings[0].fair, gap.state.listings[1].start], [1, -1]); // old facts kept, no guess for new ones
    const many = Array.from({ length: 100 }, (_, i) => tg(i + 1, 100, 1));
    const mass = run(many, many.slice(0, 49));
    assert.deepEqual([mass.ok, mass.reason, mass.items.size], [false, "mass", 0]);
    assert.equal(mass.state.at, T0); // the next dump is compared with the last good one
    assert.equal(run(many, many.slice(0, 50)).ok, true); // half is still fine
});

test("old listings that come back (after maintenance) aren't posted", () => {
    const r = run([tg(900_000, 100, 5)], [tg(900_000, 100, 5), tg(500_000, 100, 20), tg(899_990, 100, 1)]);
    assert.deepEqual(counts(r.items.get(2589)), { posted: 1, postedFair: 1, prices: [] });
});

test("listings from dumps, and the state file", async () => {
    assert.deepEqual(toListing({ id: 5, item: { id: 9 }, unit_price: 7, quantity: 20, time_left: "VERY_LONG" }, true),
        { id: 5, item: 9, variant: 0, unit: 7, qty: 20, left: VLONG, tradeGood: true, after: 0, start: -1, fair: -1 });
    assert.equal(toListing({ id: 5, item: { id: 9 }, quantity: 1, time_left: "LONG" }, false), null); // bid only
    assert.equal(toListing({ id: 5, item: { id: 9 }, buyout: 7, quantity: 1, time_left: "?" }, false), null);
    const s: Snapshot = { at: T0, listings: [gear(6_000_000_000, 11_999_999_999_880, { variant: variantOf([1], [{ type: 28, value: 60 }]),
        after: T0 - H, start: VLONG, fair: 1 }), tg(2, 3, 4)] };
    assert.deepEqual(decode(encode(s)), s);
    assert.equal(decode(Buffer.from("nope")), undefined);
    assert.equal(decode(encode(s).subarray(0, 40)), undefined);
    const dir = await mkdtemp(join(tmpdir(), "tb-"));
    try {
        const f = join(dir, "state.bin.gz");
        assert.equal(await loadState(f), undefined);
        await saveState(f, s);
        assert.deepEqual(await loadState(f), s);
        await writeFile(f, "broken");
        assert.equal(await loadState(f), undefined);
    } finally {
        await rm(dir, { recursive: true, force: true });
    }
});

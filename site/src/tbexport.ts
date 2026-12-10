// Reads the addon's /tb export string ("TBX1.<checksum>.<data>", Tradebook/Core/Share.lua has the
// format) and summarizes the share text inside. PURE: used by the contribute page (a preview
// before sending) and by functions/api/contribute.ts (the check before storing).

const B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
const MAX_CODE = 65535;
const B64_VALUE = new Int8Array(128).fill(-1);
for (let i = 0; i < 64; i++) B64_VALUE[B64.charCodeAt(i)] = i;

/** The longest export string the website takes (characters). */
export const MAX_INPUT = 256 * 1024;

/** The most share text one export may hold, in bytes (a share of everything known is about 0.5 MB). */
export const MAX_TEXT = 2_000_000;

export function adler32(bytes: Uint8Array): number {
    let a = 1;
    let b = 0;
    for (const byte of bytes) {
        a = (a + byte) % 65521;
        b = (b + a) % 65521;
    }
    return b * 65536 + a;
}

export type Unpacked = { text: string } | { error: string };

/** The share text in an export string, or why it can't be read. */
export function unpack(input: string): Unpacked {
    const s = input.replace(/\s+/g, "");
    const m = /^TBX1\.([0-9a-fA-F]{8})\.([A-Za-z0-9+/]*)$/.exec(s);
    if (!m) return { error: /^TBV1~/.test(s) ? "old" : "not an export" };
    const data = m[2];
    // Dictionary entry k (k >= 256) is entry prefix[k] followed by byte suffix[k]; first[k] is its
    // first byte and len[k] its length. Entries are written straight into one output buffer.
    const prefix = new Int32Array(MAX_CODE + 1);
    const suffix = new Uint8Array(MAX_CODE + 1);
    const first = new Uint8Array(MAX_CODE + 1);
    const len = new Int32Array(MAX_CODE + 1);
    for (let c = 0; c < 256; c++) {
        first[c] = c;
        len[c] = 1;
    }
    let out = new Uint8Array(Math.max(1024, data.length * 4));
    let size = 0;
    let acc = 0;
    let nbits = 0;
    let count = 0;
    let nextCode = 256;
    let prev = -1;
    // Code number i is min(16, bit length of 256 + i) bits wide.
    let w = 9;
    let widthUp = 512 - 256; // the code number that needs one more bit
    for (let i = 0; i < data.length; i++) {
        acc = acc * 64 + B64_VALUE[data.charCodeAt(i)];
        nbits += 6;
        if (nbits < w) continue;
        nbits -= w;
        const scale = 2 ** nbits;
        const code = Math.floor(acc / scale);
        acc -= code * scale;
        count++;
        if (count === widthUp && w < 16) {
            w++;
            widthUp = 2 ** w - 256;
        }
        let entry = code;
        let extra = -1; // the KwKwK case: the previous entry plus its own first byte
        if (code >= nextCode || (code >= 256 && len[code] === 0)) {
            if (prev < 0 || code !== nextCode) return { error: "damaged" };
            entry = prev;
            extra = first[prev];
        }
        const n = len[entry] + (extra >= 0 ? 1 : 0);
        if (size + n > MAX_TEXT) return { error: "too big" };
        if (size + n > out.length) {
            const grown = new Uint8Array(Math.min(MAX_TEXT, Math.max(out.length * 2, size + n)));
            grown.set(out.subarray(0, size));
            out = grown;
        }
        let at = size + len[entry] - 1;
        for (let k = entry; ; k = prefix[k]) {
            if (k < 256) {
                out[at] = k;
                break;
            }
            out[at--] = suffix[k];
        }
        if (extra >= 0) out[size + n - 1] = extra;
        if (prev >= 0 && nextCode <= MAX_CODE) {
            prefix[nextCode] = prev;
            suffix[nextCode] = out[size];
            first[nextCode] = first[prev];
            len[nextCode] = len[prev] + 1;
            nextCode++;
        }
        size += n;
        prev = code;
    }
    const bytes = out.subarray(0, size);
    if (adler32(bytes).toString(16).padStart(8, "0") !== m[1].toLowerCase()) return { error: "checksum" };
    return { text: new TextDecoder().decode(bytes) };
}

export interface ShareSummary {
    build: string;
    version: string;
    vendors: number;
    items: number;
    trainers: number;
    services: number;
    auctioneers: number;
    confirmed: number;
}

const ID = /^\d{1,8}$/;

/** What a share text holds, or null when it isn't one (no TBV1 header, or no NPC in it). Lines
 * of kinds this doesn't know (newer copies of Tradebook) are skipped, as the addon does. */
export function summarize(text: string): ShareSummary | null {
    const lines = text.split(/\r?\n/);
    const head = lines[0]?.split("~");
    if (!head || head[0] !== "TBV1") return null;
    const out: ShareSummary = {
        build: (head[1] ?? "").slice(0, 32), version: (head[2] ?? "").slice(0, 32),
        vendors: 0, items: 0, trainers: 0, services: 0, auctioneers: 0, confirmed: 0,
    };
    for (const line of lines.slice(1)) {
        const f = line.split("~");
        const id = ID.test(f[1] ?? "");
        if (f[0] === "V" && id) out.vendors++;
        else if (f[0] === "I" && id) out.items++;
        else if (f[0] === "T" && id) out.trainers++;
        else if (f[0] === "S") out.services++;
        else if (f[0] === "A" && id) out.auctioneers++;
        else if ((f[0] === "C" || f[0] === "CT") && id) out.confirmed++;
    }
    return out.vendors + out.trainers + out.auctioneers + out.confirmed > 0 ? out : null;
}

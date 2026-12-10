// /contribute/: paste an /tb export string, see what it holds, pass Cloudflare Turnstile and send it
// to functions/api/contribute.ts. The string is read here first (src/tbexport.ts), so a bad paste
// is caught before the check.

import { MAX_INPUT, type ShareSummary, summarize, unpack } from "./tbexport.ts";

interface Turnstile {
    render(el: HTMLElement, opts: Record<string, unknown>): string;
    reset(id: string): void;
}
declare global {
    interface Window { turnstile?: Turnstile }
}

const SCRIPT = "https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit";

function plural(n: number, one: string, many: string): string {
    return `${n.toLocaleString("en-US")} ${n === 1 ? one : many}`;
}

/** One sentence on what an export holds. */
export function describe(s: ShareSummary): string {
    const parts: string[] = [];
    if (s.vendors) parts.push(`${plural(s.vendors, "vendor", "vendors")} (${plural(s.items, "item", "items")})`);
    if (s.trainers) parts.push(`${plural(s.trainers, "trainer", "trainers")} (${plural(s.services, "recipe or rank", "recipes and ranks")})`);
    if (s.auctioneers) parts.push(plural(s.auctioneers, "auctioneer", "auctioneers"));
    if (s.confirmed) parts.push(`${plural(s.confirmed, "NPC", "NPCs")} confirmed unchanged`);
    const list = parts.length > 1 ? parts.slice(0, -1).join(", ") + " and " + parts[parts.length - 1] : parts[0];
    return `It holds ${list}${s.version ? `, from Tradebook ${s.version}` : ""}.`;
}

const PASTE_ERRORS: Record<string, string> = {
    "old": "This is share text from an older Tradebook. Update the addon, then type /tb export in game to get a string for this page.",
    "not an export": "This doesn't look like a /tb export string. It starts with TBX1.",
    "damaged": "Part of the string is missing or changed. In game, click Select all in the export window and copy it again.",
    "checksum": "Part of the string is missing or changed. In game, click Select all in the export window and copy it again.",
    "too big": "This export is too big for one go. Untick \"Include earlier scans\" in the export window and send what's new.",
    "empty": "There are no NPCs in this export yet. Open some vendors or trainers in game first.",
};

const SEND_ERRORS: Record<string, string> = {
    "captcha": "The check didn't go through. Please try again.",
    "rate": "That's a lot from one connection in the last hour. Please try again later.",
    "offline": "Sending is offline right now. Please try again later.",
};

function loadTurnstile(): Promise<Turnstile> {
    if (window.turnstile) return Promise.resolve(window.turnstile);
    return new Promise((resolve, reject) => {
        const s = document.createElement("script");
        s.src = SCRIPT;
        s.async = true;
        s.onload = () => (window.turnstile ? resolve(window.turnstile) : reject(new Error("no turnstile")));
        s.onerror = () => reject(new Error("turnstile didn't load"));
        document.head.appendChild(s);
    });
}

export function initContribute(box: HTMLElement): void {
    const area = box.querySelector<HTMLTextAreaElement>("textarea")!;
    const info = box.querySelector<HTMLElement>(".co-info")!;
    const check = box.querySelector<HTMLElement>(".co-check")!;
    const send = box.querySelector<HTMLButtonElement>(".co-send")!;
    const result = box.querySelector<HTMLElement>(".co-result")!;
    const sitekey = box.dataset.sitekey ?? "";
    let token = "";
    let widget = "";
    let valid = false;
    let api: Turnstile | null = null;

    const update = (): void => {
        send.disabled = !(valid && token);
    };
    const say = (el: HTMLElement, text: string, kind: "ok" | "bad" | "" = ""): void => {
        el.textContent = text;
        el.className = el.className.replace(/\s*is-(ok|bad)/g, "") + (kind ? ` is-${kind}` : "");
    };

    const read = (): void => {
        const value = area.value.trim();
        valid = false;
        if (!value) say(info, "");
        else if (value.length > MAX_INPUT) say(info, PASTE_ERRORS["too big"], "bad");
        else {
            const got = unpack(value);
            const sum = "text" in got ? summarize(got.text) : null;
            if ("error" in got) say(info, PASTE_ERRORS[got.error] ?? PASTE_ERRORS["damaged"], "bad");
            else if (!sum) say(info, PASTE_ERRORS["empty"], "bad");
            else {
                say(info, "This export reads fine. " + describe(sum), "ok");
                valid = true;
            }
        }
        update();
    };
    let timer = 0;
    area.addEventListener("input", () => {
        clearTimeout(timer);
        timer = window.setTimeout(read, 250);
    });

    loadTurnstile().then((t) => {
        api = t;
        check.textContent = "";
        widget = t.render(check, {
            sitekey,
            theme: "dark",
            callback: (tok: string) => { token = tok; update(); },
            "expired-callback": () => { token = ""; update(); },
            "error-callback": () => { token = ""; update(); },
        });
    }).catch(() => {
        check.textContent = "The anti-spam check couldn't load (a blocker may be stopping challenges.cloudflare.com).";
    });

    box.querySelector("form")!.addEventListener("submit", async (ev) => {
        ev.preventDefault();
        if (!valid || !token) return;
        send.disabled = true;
        say(result, "Sending…");
        let msg = SEND_ERRORS["offline"];
        let kind: "ok" | "bad" = "bad";
        try {
            const res = await fetch("/api/contribute", {
                method: "POST",
                headers: { "Content-Type": "application/json" },
                body: JSON.stringify({ data: area.value.trim(), token }),
                signal: AbortSignal.timeout(20000),
            });
            const out = await res.json() as { ok?: boolean; duplicate?: boolean; summary?: ShareSummary; error?: string };
            if (out.ok && out.duplicate) {
                msg = "This export was already received. Thank you!";
                kind = "ok";
            } else if (out.ok && out.summary) {
                msg = "Thank you! Received. " + describe(out.summary) + " It goes into a later update once it's checked against other players' reports.";
                kind = "ok";
                area.value = "";
                say(info, "");
                valid = false;
            } else if (out.error) {
                msg = SEND_ERRORS[out.error] ?? PASTE_ERRORS[out.error] ?? msg;
            }
        } catch {
            // offline message
        }
        say(result, msg, kind);
        token = "";
        if (api && widget) api.reset(widget);
        update();
    });
}

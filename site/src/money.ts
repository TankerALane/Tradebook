// Gold, silver and copper the way the game shows it: "12g 40s 5c" with coin colours (CSS coin
// dots, no game art). Same markup as money_html in scripts/build_site.py.

export function coins(copper: number): { g: number; s: number; c: number } {
    const n = Math.max(0, Math.round(copper));
    return { g: Math.floor(n / 10000), s: Math.floor(n / 100) % 100, c: n % 100 };
}

// PURE. HTML for an amount (numbers only, nothing to escape).
export function moneyHtml(copper: number): string {
    const { g, s, c } = coins(copper);
    const parts: string[] = [];
    if (g) parts.push(`<span class="coin gold">${g.toLocaleString("en-US")}</span>`);
    if (s) parts.push(`<span class="coin silver">${s}</span>`);
    if (c || parts.length === 0) parts.push(`<span class="coin copper">${c}</span>`);
    return `<span class="money">${parts.join("")}</span>`;
}

// PURE. Plain text ("12g 40s 5c"), for screen readers and titles.
export function moneyText(copper: number): string {
    const { g, s, c } = coins(copper);
    const parts: string[] = [];
    if (g) parts.push(`${g.toLocaleString("en-US")}g`);
    if (s) parts.push(`${s}s`);
    if (c || parts.length === 0) parts.push(`${c}c`);
    return parts.join(" ");
}

// Short axis labels: "1g 20s", "45s 10c", "8c".
// PURE.
export function axisMoney(copper: number): string {
    const { g, s, c } = coins(copper);
    if (g) return s ? `${g.toLocaleString("en-US")}g ${s}s` : `${g.toLocaleString("en-US")}g`;
    if (s) return c ? `${s}s ${c}c` : `${s}s`;
    return `${c}c`;
}

// "5 min ago", "3 h ago", "2 days ago".

// PURE. seconds = how long ago.
export function agoText(seconds: number): string {
    const s = Math.max(0, Math.floor(seconds));
    if (s < 90) return "just now";
    const m = Math.round(s / 60);
    if (m < 90) return `${m} min ago`;
    const h = Math.round(s / 3600);
    if (h < 36) return `${h} h ago`;
    const d = Math.round(s / 86400);
    return `${d} day${d === 1 ? "" : "s"} ago`;
}

// Prices older than this are marked as old (the server checks Blizzard every 10 minutes and
// Blizzard updates about hourly; the API's own "stale" mark is the same 2 hours).
export const OLD_AFTER_S = 2 * 3600;

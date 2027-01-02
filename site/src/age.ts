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

// Prices older than this are marked as old (Blizzard updates about hourly).
export const OLD_AFTER_S = 3 * 3600;

// Small HTML helpers shared by the page scripts.

export function esc(s: string): string {
    return s.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
}

// The path back to the site's root from this page ("../../"), so links work from any folder.
export function siteRoot(): string {
    return document.documentElement.dataset.root ?? "/";
}

let infoId = 0;

// An info button and its note (info.ts opens and closes it). text is HTML.
export function infoHtml(label: string, text: string): string {
    const id = `inf-${++infoId}`;
    return `<button type="button" class="info" aria-expanded="false" aria-controls="${id}" aria-label="${esc(label)}">i</button>`
        + `<span class="info-pop" id="${id}" role="note" hidden>${text}</span>`;
}

export function iconHtml(icon: string | undefined, quality: number, size = 24): string {
    if (!icon) return "";
    return `<img class="icon q${quality}-edge" src="https://render.worldofwarcraft.com/us/icons/${size > 18 ? 36 : 18}/${encodeURIComponent(icon)}.jpg"`
        + ` width="${size}" height="${size}" alt="" loading="lazy" decoding="async">`;
}

// This build's id (scripts/build_site.py, <meta name="tb-build">), added to the site's own data files
// the scripts fetch (?v=<id>), so a browser never mixes a new page with data cached from an old build.

export function withBuild(url: string): string {
    const id = typeof document === "undefined" ? "" : document.querySelector<HTMLMetaElement>('meta[name="tb-build"]')?.content ?? "";
    return id ? `${url}${url.includes("?") ? "&" : "?"}v=${encodeURIComponent(id)}` : url;
}

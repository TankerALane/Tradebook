// Item pages for link-preview bots (Discord, Reddit, ...): adds today's auction prices to the
// page's description tags (src/preview.ts). Everyone else gets the static page untouched. If the
// price server doesn't answer within 2 seconds, the preview is the static one.

import { isPreviewBot, previewText, PREVIEW_HOUSES } from "../../src/preview.ts";

const PRICES_API = "https://api.tradebook.cc";

export const onRequest: PagesFunction = async ({ request, next }) => {
    if (!isPreviewBot(request.headers.get("user-agent") ?? "")) return next();
    const m = new URL(request.url).pathname.match(/^\/item\/(\d+)\/?$/);
    const res = await next();
    if (!m || !res.ok || !(res.headers.get("content-type") ?? "").includes("text/html")) return res;
    let line: string | null = null;
    try {
        const houses = PREVIEW_HOUSES.map(([key]) => key).join(",");
        const r = await fetch(`${PRICES_API}/v1/items/${m[1]}/prices?houses=${houses}`, { signal: AbortSignal.timeout(2000) });
        if (r.ok) line = previewText((await r.json() as { prices?: [] }).prices ?? []);
    } catch {
        // offline: the static preview
    }
    if (!line) return res;
    const withLine = new HTMLRewriter()
        .on('meta[property="og:description"], meta[name="description"]', {
            element(el) {
                el.setAttribute("content", `${line} ${el.getAttribute("content") ?? ""}`.trim());
            },
        })
        .transform(res);
    const out = new Response(withLine.body, withLine);
    out.headers.set("Cache-Control", "no-store");
    return out;
};

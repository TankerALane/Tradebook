// /i/<id>: the short address Tradebook (in game) links to. Forwards to the item's page, keeping
// ?h=<house>, so link-preview bots (which don't run scripts) reach the page and its prices too.
// Items without a page get i/index.html, which explains (the same page the _redirects rewrite
// serves if this function isn't there).

interface Env {
    ASSETS: Fetcher;
}

export const onRequestGet: PagesFunction<Env, "id"> = async ({ request, env, params }) => {
    const url = new URL(request.url);
    const id = String(params.id);
    if (/^\d{1,9}$/.test(id)) {
        const page = await env.ASSETS.fetch(new URL(`/item/${id}/`, url));
        if (page.ok) return Response.redirect(new URL(`/item/${id}/${url.search}`, url).toString(), 302);
    }
    return env.ASSETS.fetch(new URL("/i/", url));
};

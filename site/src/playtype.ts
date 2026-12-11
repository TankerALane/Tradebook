// The play type picker in the site header: <div class="play-pick" hidden>, in site/templates/base.html.
// Shown only when the site has more than one play type. A click saves the choice in this browser,
// drops an addon link's ?h= (which would otherwise keep its own play type) and tells the price boxes
// and craft calculators to redraw (PLAY_EVENT).

import { PLAY_EVENT, SITE_RULESETS, STORE_PLAY, load, playType, rulesetName, save } from "./houses.ts";

export function initPlayPicker(el: HTMLElement): void {
    if (SITE_RULESETS.length < 2) return;

    function draw(): void {
        const now = playType(window.location.search, load(STORE_PLAY));
        el.innerHTML = '<span class="play-label" id="play-label">Play type</span>'
            + '<div class="play-opts" role="group" aria-labelledby="play-label">'
            + SITE_RULESETS.map((r) => `<button type="button" data-play="${r}" aria-pressed="${r === now}">${rulesetName(r)}</button>`).join("")
            + "</div>";
        el.querySelectorAll<HTMLButtonElement>("button[data-play]").forEach((b) => b.addEventListener("click", () => {
            const r = b.dataset.play!;
            save(STORE_PLAY, r);
            const url = new URL(window.location.href);
            if (url.searchParams.has("h")) {
                url.searchParams.delete("h");
                window.history.replaceState(null, "", url.toString());
            }
            draw();
            el.querySelector<HTMLButtonElement>(`button[data-play="${r}"]`)?.focus();
            document.dispatchEvent(new CustomEvent(PLAY_EVENT));
        }));
    }

    draw();
    el.hidden = false;
}

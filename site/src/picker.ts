// The market picker in the site header (<div class="market">, site/templates/base.html): one button
// that says the choice ("US · Normal") and opens a small panel with the regions and play types.

import { currentMarket, fitMarket, marketName, regionName, REGIONS, rulesetName, rulesetsOf, setMarket, type Market, type Region } from "./houses.ts";
import { registerPanel } from "./nav.ts";

const REGION_LABEL: Partial<Record<Region, string>> = { us: "US / Oceania" };

export function initPicker(box: HTMLElement): void {
    const button = box.querySelector<HTMLButtonElement>("button")!;
    const panel = box.querySelector<HTMLElement>(".market-panel")!;
    const name = box.querySelector<HTMLElement>(".market-name")!;
    const form = panel.querySelector<HTMLElement>(".market-opts")!;
    const note = panel.querySelector<HTMLElement>(".market-note")!;
    let m: Market = currentMarket();

    const radio = (group: string, value: string, label: string, on: boolean) =>
        `<label class="opt"><input type="radio" name="mk-${group}" value="${value}"${on ? " checked" : ""}><span>${label}</span></label>`;

    function draw(): void {
        name.textContent = marketName(m);
        button.setAttribute("aria-label", `Auction house market: ${marketName(m)}. Change`);
        form.innerHTML = `<fieldset><legend>Region</legend><div class="opts">${REGIONS.map((r) =>
            radio("region", r, REGION_LABEL[r] ?? regionName(r), r === m.region)).join("")}</div></fieldset>`
            + `<fieldset><legend>Play type</legend><div class="opts">${rulesetsOf(m.region).map((r) =>
                radio("type", r, rulesetName(r), r === m.ruleset)).join("")}</div></fieldset>`;
    }

    form.addEventListener("change", (e) => {
        const input = e.target as HTMLInputElement;
        const was = m;
        m = input.name === "mk-region" ? fitMarket(input.value as Region, was.ruleset) : { region: was.region, ruleset: input.value };
        note.textContent = m.ruleset !== was.ruleset && input.name === "mk-region"
            ? `${regionName(m.region)} has no ${rulesetName(was.ruleset)} houses, so the play type is now ${rulesetName(m.ruleset)}.` : "";
        draw();
        form.querySelector<HTMLInputElement>(`input[name="${input.name}"][value="${input.value}"]`)?.focus();
        setMarket(m);
    });

    draw();
    box.hidden = false;
    registerPanel(button, panel, () => { note.textContent = ""; });
}

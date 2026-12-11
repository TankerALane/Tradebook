// tradebook.cc interactive parts, built by esbuild into static/app.js (site/package.json). Pages
// work without it; it only fills in live prices.

import { initCharacter } from "./charpage.ts";
import { initContribute } from "./contribute.ts";
import { initCraft } from "./craft.ts";
import { initPlayPicker } from "./playtype.ts";
import { initPriceBox } from "./pricebox.ts";

function start(): void {
    document.querySelectorAll<HTMLElement>(".play-pick").forEach(initPlayPicker);
    document.querySelectorAll<HTMLElement>(".price-box[data-item]").forEach(initPriceBox);
    document.querySelectorAll<HTMLElement>(".craft-calc[data-calc]").forEach(initCraft);
    document.querySelectorAll<HTMLElement>(".char-lookup").forEach(initCharacter);
    document.querySelectorAll<HTMLElement>(".contribute[data-sitekey]").forEach(initContribute);
}

if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start);
else start();

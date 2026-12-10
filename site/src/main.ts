// tradebook.cc interactive parts, built by esbuild into static/app.js (site/package.json). Pages
// work without it; it only fills in live prices.

import { initCraft } from "./craft.ts";
import { initPriceBox } from "./pricebox.ts";

function start(): void {
    document.querySelectorAll<HTMLElement>(".price-box[data-item]").forEach(initPriceBox);
    document.querySelectorAll<HTMLElement>(".craft-calc[data-calc]").forEach(initCraft);
}

if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start);
else start();

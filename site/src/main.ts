// tradebook.cc interactive parts, built by esbuild into static/app.js (site/package.json). Pages
// work without it: it adds the menu panels, search, table sorting and live prices.

import { initBrowse, initLive } from "./browse.ts";
import { initCharacter } from "./charpage.ts";
import { initContribute } from "./contribute.ts";
import { initCraft } from "./craft.ts";
import { keepLinkedMarket } from "./houses.ts";
import { initInfo } from "./info.ts";
import { initNav } from "./nav.ts";
import { initPicker } from "./picker.ts";
import { initPriceBox } from "./pricebox.ts";
import { initSearch } from "./search.ts";
import { initTable } from "./table.ts";

function each<T extends HTMLElement>(sel: string, init: (el: T) => void): void {
    document.querySelectorAll<T>(sel).forEach(init);
}

function start(): void {
    keepLinkedMarket();
    initNav();
    each(".market", initPicker);
    initInfo();
    initSearch();
    each<HTMLTableElement>("table.tbl", initTable);
    each(".price-box[data-item]", initPriceBox);
    each(".craft-calc[data-calc]", initCraft);
    each(".browse", initBrowse);
    each(".live", initLive);
    each(".char-lookup", initCharacter);
    each(".contribute[data-sitekey]", initContribute);
}

if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", start);
else start();

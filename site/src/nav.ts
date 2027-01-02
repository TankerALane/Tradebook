// The header: panels under the menu (one open at a time, the page dimmed behind), the phone menu
// sheet, and the market picker's panel. Everything opens on a click, tap, Enter or Space, never on
// hover, and closes with Escape, the X, a click outside or by moving to another page.

interface Panel {
    button: HTMLButtonElement;
    panel: HTMLElement;
    closed?: () => void;
}

const panels: Panel[] = [];
let open: Panel | null = null;
let scrim: HTMLElement | null = null;
const phone = window.matchMedia("(max-width: 1023px)");

function dim(): void {
    document.documentElement.classList.toggle("dimmed", !!open || sheetOpen());
}

export function closePanel(focus = false): void {
    const p = open;
    if (!p) return;
    open = null;
    p.button.setAttribute("aria-expanded", "false");
    p.panel.hidden = true;
    p.closed?.();
    dim();
    if (focus) p.button.focus();
}

function openPanel(p: Panel): void {
    closePanel();
    if (sheetOpen() && !sheet!.contains(p.button)) closeSheet(false);
    open = p;
    p.panel.hidden = false;
    p.button.setAttribute("aria-expanded", "true");
    dim();
}

export function registerPanel(button: HTMLButtonElement, panel: HTMLElement, closed?: () => void): void {
    const p: Panel = { button, panel, closed };
    panels.push(p);
    button.addEventListener("click", () => (open === p ? closePanel() : openPanel(p)));
    panel.querySelector(".panel-x")?.addEventListener("click", () => closePanel(true));
}

// ---- The phone sheet ----

let header: HTMLElement | null = null;
let menuButton: HTMLButtonElement | null = null;
let sheet: HTMLElement | null = null;
const SHEET_STATE = "tradebookSheet";

function sheetOpen(): boolean {
    return menuButton?.getAttribute("aria-expanded") === "true";
}

function showSheet(on: boolean): void {
    if (!menuButton || !sheet || !header) return;
    menuButton.setAttribute("aria-expanded", String(on));
    menuButton.setAttribute("aria-label", on ? "Close menu" : "Menu");
    document.documentElement.classList.toggle("sheet-open", on);
    sheet.style.maxHeight = on ? `${Math.max(200, window.innerHeight - header.getBoundingClientRect().bottom)}px` : "";
    dim();
}

// The open sheet is a step in the browser's history, so Back closes it before leaving the page.
function openSheet(): void {
    closePanel();
    showSheet(true);
    window.history.pushState({ ...(window.history.state ?? {}), [SHEET_STATE]: true }, "");
}

function closeSheet(focus = true): void {
    if (!sheetOpen()) return;
    showSheet(false);
    closePanel();
    if (focus) menuButton?.focus();
    if (window.history.state?.[SHEET_STATE]) window.history.back();
}

export function initNav(): void {
    header = document.querySelector<HTMLElement>("header.top");
    menuButton = document.querySelector<HTMLButtonElement>(".menu-btn");
    sheet = document.getElementById("site-nav");
    if (!header || !menuButton || !sheet) return;
    scrim = document.querySelector<HTMLElement>(".scrim");

    sheet.querySelectorAll<HTMLButtonElement>("button[aria-controls]").forEach((b) => {
        const panel = document.getElementById(b.getAttribute("aria-controls")!);
        if (panel) registerPanel(b, panel);
    });

    menuButton.addEventListener("click", () => (sheetOpen() ? closeSheet() : openSheet()));
    window.addEventListener("popstate", () => {
        if (!sheetOpen()) return;
        showSheet(false);
        closePanel();
        menuButton?.focus();
    });
    // A link in the sheet takes the place of the sheet's step, so Back then returns to this page.
    sheet.addEventListener("click", (e) => {
        const a = (e.target as Element).closest<HTMLAnchorElement>("a[href]");
        if (!a || !sheetOpen() || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey || a.target || a.origin !== window.location.origin) return;
        e.preventDefault();
        showSheet(false);
        closePanel();
        window.location.replace(a.href);
    });

    scrim?.addEventListener("click", () => {
        closePanel();
        closeSheet();
    });
    document.addEventListener("click", (e) => {
        if (open && !open.panel.contains(e.target as Node) && !open.button.contains(e.target as Node)
            && !(sheetOpen() && sheet!.contains(e.target as Node))) closePanel();
    });
    document.addEventListener("keydown", (e) => {
        if (e.key !== "Escape") return;
        if (open) closePanel(true);
        else if (sheetOpen()) closeSheet();
    });
    // Tabbing out of an open panel closes it, so focus is never behind the dimmed page.
    header.addEventListener("focusout", (e) => {
        const to = e.relatedTarget as Node | null;
        if (!to) return;
        if (open && !open.panel.contains(to) && !open.button.contains(to) && !phone.matches) closePanel();
        if (sheetOpen() && !header!.contains(to)) closeSheet(false);
    });
    phone.addEventListener("change", () => {
        closePanel();
        closeSheet(false);
    });
    // Back to a page the browser kept: nothing left open.
    window.addEventListener("pageshow", (e) => {
        if (!e.persisted) return;
        closePanel();
        showSheet(false);
    });

    // The sticky header's height, for sticky table headers and jump targets.
    const size = () => document.documentElement.style.setProperty("--head", `${phone.matches ? 0 : header!.offsetHeight}px`);
    new ResizeObserver(size).observe(header);
    phone.addEventListener("change", size);
    size();
}

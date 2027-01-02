// Info buttons (.info): a click, tap, Enter or Space opens the note it controls; Escape, a second
// press or a click anywhere else closes it. The markup comes from html.ts infoHtml and build_site.py info().

let open: HTMLButtonElement | null = null;

function noteOf(b: HTMLElement): HTMLElement | null {
    return document.getElementById(b.getAttribute("aria-controls") ?? "");
}

function close(focus = false): void {
    if (!open) return;
    const b = open;
    open = null;
    b.setAttribute("aria-expanded", "false");
    const note = noteOf(b);
    if (note) note.hidden = true;
    if (focus) b.focus();
}

// Under the button, kept inside the window.
function place(b: HTMLElement, note: HTMLElement): void {
    note.hidden = false;
    note.style.left = "0";
    note.style.top = "0";
    const host = (note.offsetParent ?? document.body).getBoundingClientRect();
    const r = b.getBoundingClientRect();
    const width = document.documentElement.clientWidth;
    const left = Math.max(8, Math.min(r.left - 8, width - note.offsetWidth - 8));
    note.style.left = `${left - host.left}px`;
    note.style.top = `${r.bottom + 6 - host.top}px`;
}

export function initInfo(): void {
    document.addEventListener("click", (e) => {
        const t = e.target as Element;
        const b = t.closest<HTMLButtonElement>("button.info");
        if (b) {
            const again = b === open;
            close();
            const note = noteOf(b);
            if (!again && note) {
                open = b;
                b.setAttribute("aria-expanded", "true");
                place(b, note);
            }
        } else if (!t.closest(".info-pop")) close();
    });
    document.addEventListener("keydown", (e) => {
        if (e.key === "Escape" && open) {
            e.stopPropagation();
            close(true);
        }
    }, true);
    window.addEventListener("resize", () => close());
}

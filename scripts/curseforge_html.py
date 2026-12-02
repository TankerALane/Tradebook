"""Turns docs/CURSEFORGE_DESCRIPTION.md into a page to copy the CurseForge description from.

CurseForge's description editor is a rich-text editor: pasting Markdown shows the raw ** and |
characters, but pasting text copied from a web page keeps bold, headings, lists, links and
tables. This writes build/curseforge_description.html (gitignored) and opens it in the browser;
its buttons copy the summary line and the description, ready to paste.

    python -I scripts/curseforge_html.py            # write it and open it
    python -I scripts/curseforge_html.py --no-open  # just write it

The Markdown file stays the one to edit. It understands what that file uses: ## and ###
headings, "- " lists, | tables |, paragraphs, **bold**, `code`, [links](url) and bare URLs.
"""

import html
import re
import sys
import webbrowser
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "docs" / "CURSEFORGE_DESCRIPTION.md"
OUT = ROOT / "build" / "curseforge_description.html"


def inline(text):
    """Markdown inline formatting -> HTML."""
    text = html.escape(text, quote=False)
    text = re.sub(r"`([^`]+)`", r"<code>\1</code>", text)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"\[([^\]]+)\]\((https?://[^)\s]+)\)", r'<a href="\2">\1</a>', text)
    # Bare addresses (not ones already inside a link).
    text = re.sub(r'(?<![">])(https?://[^\s<)]+[^\s<).,])', r'<a href="\1">\1</a>', text)
    return text


def cells(row):
    return [c.strip() for c in row.strip().strip("|").split("|")]


def blocks(lines):
    """Markdown lines -> HTML lines."""
    out, items, table = [], [], []

    def flush():
        if items:
            out.append("<ul>")
            out.extend("  <li>%s</li>" % inline(i) for i in items)
            out.append("</ul>")
            items.clear()
        if table:
            out.append("<table>")
            head, *body = [cells(r) for r in table if not re.match(r"^\|[\s|:-]+\|$", r.strip())]
            out.append("  <tr>%s</tr>" % "".join("<th>%s</th>" % inline(c) for c in head))
            for row in body:
                out.append("  <tr>%s</tr>" % "".join("<td>%s</td>" % inline(c) for c in row))
            out.append("</table>")
            table.clear()

    for line in lines:
        s = line.rstrip()
        if s.startswith("- "):
            if table:
                flush()
            items.append(s[2:])
            continue
        if s.startswith("|"):
            if items:
                flush()
            table.append(s)
            continue
        flush()
        if not s:
            continue
        m = re.match(r"^(#{2,3}) (.*)$", s)
        if m:
            tag = "h2" if len(m.group(1)) == 2 else "h3"
            out.append("<%s>%s</%s>" % (tag, inline(m.group(2)), tag))
        else:
            out.append("<p>%s</p>" % inline(s))
    flush()
    return out


PAGE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>CurseForge description</title>
<style>
  body {{ font: 15px/1.5 system-ui, sans-serif; max-width: 860px; margin: 24px auto; padding: 0 16px;
         background: #fff; color: #1a1a1a; }}
  .bar {{ position: sticky; top: 0; background: #f3f1ec; border: 1px solid #ddd; border-radius: 8px;
          padding: 10px 14px; margin-bottom: 20px; }}
  .bar p {{ margin: 0 0 8px; }}
  button {{ font: inherit; padding: 6px 14px; margin-right: 8px; cursor: pointer; }}
  .done {{ color: #2a7a2a; font-weight: 600; }}
  .copy {{ border: 1px dashed #bbb; border-radius: 8px; padding: 4px 18px; margin-bottom: 24px; }}
  table {{ border-collapse: collapse; }}
  th, td {{ border: 1px solid #ccc; padding: 4px 8px; text-align: left; vertical-align: top; }}
  code {{ background: #f0f0f0; padding: 0 3px; }}
</style>
</head>
<body>
<div class="bar">
  <p>Copy each part with its button, then paste it into CurseForge's editor (Ctrl+V).
  Made from docs/CURSEFORGE_DESCRIPTION.md by scripts/curseforge_html.py.</p>
  <button data-copy="summary">Copy summary</button>
  <button data-copy="description">Copy description</button>
  <span id="status" class="done"></span>
</div>
<h3>Summary (the one line under the project name)</h3>
<div class="copy" id="summary"><p>{summary}</p></div>
<h3>Description</h3>
<div class="copy" id="description">
{description}
</div>
<script>
  // Selecting the text and copying it the way Ctrl+C does keeps the formatting.
  document.querySelectorAll("button[data-copy]").forEach(function (b) {{
    b.addEventListener("click", function () {{
      var el = document.getElementById(b.dataset.copy);
      var range = document.createRange();
      range.selectNodeContents(el);
      var sel = window.getSelection();
      sel.removeAllRanges();
      sel.addRange(range);
      var ok = false;
      try {{ ok = document.execCommand("copy"); }} catch (e) {{}}
      document.getElementById("status").textContent =
        ok ? "Copied the " + b.dataset.copy + "." : "Press Ctrl+C to copy the selected text.";
    }});
  }});
</script>
</body>
</html>
"""


def main():
    text = SOURCE.read_text(encoding="utf-8")
    m = re.search(r"^> (.+)$", text, re.M)
    if not m:
        sys.exit("no summary line (> ...) in " + str(SOURCE))
    summary = inline(m.group(1).strip())
    parts = re.split(r"^---\s*$", text, maxsplit=1, flags=re.M)
    if len(parts) != 2:
        sys.exit("no --- line before the description in " + str(SOURCE))
    description = "\n".join(blocks(parts[1].splitlines()))
    OUT.parent.mkdir(exist_ok=True)
    OUT.write_text(PAGE.format(summary=summary, description=description), encoding="utf-8")
    print("wrote", OUT)
    if "--no-open" not in sys.argv:
        webbrowser.open(OUT.as_uri())


if __name__ == "__main__":
    main()

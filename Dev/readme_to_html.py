"""Convert the kit's README.md into an accessible, self-contained README.html.

Handles only the Markdown the README uses: headings, paragraphs, bullet and
numbered lists, code blocks, notes (> lines), tables, bold, inline code and
links. Headings get the same ids GitHub gives them, so in-page links work in
both places.

Run:  python -I readme_to_html.py README.md README.html
"""

import html
import re
import sys

PUNCT = r"""!"#$%&'()*+,\-./:;<=>?@\[\\\]^_`{|}~"""


def slug(text):
    """GitHub's heading anchor: lower case, punctuation dropped, spaces to hyphens."""
    text = re.sub(r"<[^>]+>", "", text).lower()
    text = re.sub(r"[^\w\- ]", "", text)
    return text.replace(" ", "-")


def inline(text):
    codes = []

    def keep_code(m):
        codes.append("<code>" + html.escape(m.group(1)) + "</code>")
        return f"\x00{len(codes) - 1}\x00"

    text = re.sub(r"`([^`]+)`", keep_code, text)
    escapes = []

    def keep_escape(m):
        escapes.append(html.escape(m.group(1)))
        return f"\x01{len(escapes) - 1}\x01"

    text = re.sub(r"\\([" + PUNCT + r"])", keep_escape, text)
    text = html.escape(text, quote=False)
    text = re.sub(r"&lt;(https?://[^\s&]+)&gt;", r'<a href="\1">\1</a>', text)
    text = re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)",
                  lambda m: f'<a href="{html.escape(m.group(2))}">{m.group(1)}</a>', text)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"(?<![\w*])\*([^*\s][^*]*?)\*(?![\w*])", r"<em>\1</em>", text)
    text = re.sub("\x01(\\d+)\x01", lambda m: escapes[int(m.group(1))], text)
    return re.sub("\x00(\\d+)\x00", lambda m: codes[int(m.group(1))], text)


def cells(row):
    return [c.strip() for c in row.strip().strip("|").split("|")]


def convert(md):
    lines = md.splitlines()
    out, title, heading, i = [], "README", "", 0
    while i < len(lines):
        line = lines[i]
        if not line.strip():
            i += 1
            continue
        if line.startswith("```"):
            lang = line[3:].strip()
            body = []
            i += 1
            while i < len(lines) and not lines[i].startswith("```"):
                body.append(lines[i])
                i += 1
            i += 1
            label = f' aria-label="{html.escape(lang)} code"' if lang else ""
            out.append(f'<pre tabindex="0"{label}><code>' + html.escape("\n".join(body)) + "</code></pre>")
            continue
        m = re.match(r"(#{1,6}) (.*)", line)
        if m:
            level, text = len(m.group(1)), m.group(2).strip()
            if level == 1:
                title = text
            heading = text
            out.append(f'<h{level} id="{slug(text)}">{inline(text)}</h{level}>')
            i += 1
            continue
        if line.startswith(">"):
            body = []
            while i < len(lines) and lines[i].startswith(">"):
                body.append(lines[i][1:].strip())
                i += 1
            out.append('<div class="note" role="note"><p>' + inline(" ".join(body)) + "</p></div>")
            continue
        if line.startswith("|") and i + 1 < len(lines) and re.match(r"^\|[\s:|-]+\|$", lines[i + 1].strip()):
            head = cells(line)
            i += 2
            rows = []
            while i < len(lines) and lines[i].startswith("|"):
                rows.append(cells(lines[i]))
                i += 1
            t = [f"<table><caption>{inline(heading)}</caption><thead><tr>"]
            t += [f'<th scope="col">{inline(h)}</th>' for h in head]
            t.append("</tr></thead><tbody>")
            for r in rows:
                t.append("<tr>" + f'<th scope="row">{inline(r[0])}</th>'
                         + "".join(f"<td>{inline(c)}</td>" for c in r[1:]) + "</tr>")
            t.append("</tbody></table>")
            out.append("".join(t))
            continue
        lm = re.match(r"(- |\d+\. )", line)
        if lm:
            ordered = lm.group(1) != "- "
            pattern = r"\d+\. " if ordered else r"- "
            items = []
            while i < len(lines) and re.match(pattern, lines[i]):
                items.append(re.sub("^" + pattern, "", lines[i]))
                i += 1
            tag = "ol" if ordered else "ul"
            lst = f"<{tag}>" + "".join(f"<li>{inline(x)}</li>" for x in items) + f"</{tag}>"
            if not ordered and all(re.fullmatch(r"\[[^\]]+\]\(#[^)]+\)", x) for x in items):
                lst = f'<nav aria-label="Contents">{lst}</nav>'
            out.append(lst)
            continue
        para = []
        while i < len(lines) and lines[i].strip() and not re.match(r"(#{1,6} |```|>|\||- |\d+\. )", lines[i]):
            para.append(lines[i].strip())
            i += 1
        out.append("<p>" + inline(" ".join(para)) + "</p>")
    return title, "\n".join(out)


PAGE = """<!DOCTYPE html>
<html lang="en-GB">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<style>
  :root {{ color-scheme: light dark; --bg: #ffffff; --fg: #1a1a1a; --muted: #f3f3f3; --line: #767676;
          --link: #0b57d0; --note: #fff8e1; --focus: #b45309; }}
  @media (prefers-color-scheme: dark) {{
    :root {{ --bg: #121212; --fg: #ececec; --muted: #1f1f1f; --line: #8a8a8a;
            --link: #8ab4f8; --note: #2a2414; --focus: #fbbf24; }} }}
  body {{ background: var(--bg); color: var(--fg); font: 1.125rem/1.6 "Segoe UI", system-ui, sans-serif;
         max-width: 48rem; margin: 0 auto; padding: 1rem 1.25rem 4rem; }}
  a {{ color: var(--link); }}
  a:focus, pre:focus {{ outline: 3px solid var(--focus); outline-offset: 2px; }}
  .skip {{ position: absolute; left: -999rem; }}
  .skip:focus {{ position: static; display: inline-block; padding: .5rem; }}
  h1, h2 {{ line-height: 1.25; }}
  h2 {{ margin-top: 2.5rem; border-bottom: 1px solid var(--line); padding-bottom: .25rem; }}
  code {{ font-family: Consolas, "Cascadia Mono", monospace; background: var(--muted); padding: 0 .2em; }}
  pre {{ background: var(--muted); border: 1px solid var(--line); padding: .75rem; overflow-x: auto; white-space: pre-wrap; }}
  pre code {{ padding: 0; }}
  .note {{ background: var(--note); border-left: 4px solid var(--line); padding: .1rem 1rem; margin: 1rem 0; }}
  table {{ border-collapse: collapse; width: 100%; margin: 1rem 0; }}
  caption {{ text-align: left; font-weight: bold; padding-bottom: .25rem; }}
  th, td {{ border: 1px solid var(--line); padding: .4rem .6rem; text-align: left; vertical-align: top; }}
  thead th {{ background: var(--muted); }}
</style>
</head>
<body>
<a class="skip" href="#main">Skip to main content</a>
<main id="main">
{body}
</main>
</body>
</html>
"""


def main():
    src, dst = sys.argv[1], sys.argv[2]
    with open(src, encoding="utf-8") as f:
        title, body = convert(f.read())
    with open(dst, "w", encoding="utf-8", newline="\n") as f:
        f.write(PAGE.format(title=html.escape(title), body=body))


if __name__ == "__main__":
    main()

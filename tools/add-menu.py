#!/usr/bin/env python3
"""Header hamburger menu for getagentcut.com. Idempotent: run after editing pages or after build-blog.py.

Replaces the header Download button (and the homepage's separate GitHub icon) with one menu that holds the
downloads, the main sections and GitHub. Works without JavaScript (<details>); a small script closes it on an
outside click, a link click or Escape.
Usage: python3 tools/add-menu.py <site root>
"""
import pathlib
import re
import sys

R = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".")
GH = "https://github.com/AmirS2411/agentcut"

GH_SVG = ('<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M12 .5a12 12 0 0 0-3.8 23.4c.6.1.8-.3.8-.6v-2.1c-3.3.7-4-1.6-4-1.6-.6-1.4-1.4-1.8-1.4-1.8-1.1-.7.1-.7.1-.7 1.2.1 1.8 1.2 1.8 1.2 1.1 1.8 2.8 1.3 3.5 1 .1-.8.4-1.3.8-1.6-2.7-.3-5.5-1.3-5.5-5.9 0-1.3.5-2.4 1.2-3.2-.1-.3-.5-1.5.1-3.2 0 0 1-.3 3.3 1.2a11.5 11.5 0 0 1 6 0C17.3 4.7 18.3 5 18.3 5c.7 1.7.3 2.9.1 3.2.8.8 1.2 1.9 1.2 3.2 0 4.6-2.8 5.6-5.5 5.9.4.4.8 1.1.8 2.2v3.3c0 .3.2.7.8.6A12 12 0 0 0 12 .5Z"/></svg>')
APPLE_SVG = ('<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M16.4 12.6c0-2.6 2.1-3.8 2.2-3.9-1.2-1.8-3.1-2-3.7-2-1.6-.2-3.1.9-3.9.9-.8 0-2-.9-3.4-.9-1.7 0-3.3 1-4.2 2.6-1.8 3.1-.5 7.7 1.3 10.2.9 1.2 1.9 2.6 3.2 2.6 1.3-.1 1.8-.8 3.3-.8 1.6 0 2 .8 3.4.8 1.4 0 2.3-1.3 3.1-2.5 1-1.4 1.4-2.8 1.4-2.9 0 0-2.7-1-2.7-4.1ZM13.9 4.9c.7-.9 1.2-2 1-3.2-1 0-2.3.7-3 1.6-.7.8-1.2 2-1.1 3.1 1.2.1 2.3-.6 3.1-1.5Z"/></svg>')
WIN_SVG = ('<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M3 5.5 10.4 4.5v7H3v-6Zm0 13 7.4 1v-7.2H3v6.2Zm8.2 1.1L21 21v-8.7h-9.8v7.3Zm0-15.2v7.4H21V3l-9.8 1.4Z"/></svg>')

MENU = f"""<details class="hm"><summary aria-label="Menu"><svg class="io" viewBox="0 0 24 24" aria-hidden="true"><path d="M4 7h16M4 12h16M4 17h16"/></svg><svg class="ix" viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6 6 18"/></svg></summary><div class="hp">
<a class="hd" href="/download/mac">{APPLE_SVG}Download for Mac</a><a class="hd" href="/download/windows">{WIN_SVG}Download for Windows</a><a class="hg" href="{GH}" target="_blank" rel="noopener">{GH_SVG}GitHub</a>
<p>Product</p><a href="/#how">How it works</a><a href="/#features">Features</a><a href="/developers">Developers</a><a href="/releases">Releases</a>
<p>Learn</p><a href="/blog">Blog</a><a href="/blog/record-demo-video-with-claude-code">Record a demo with Claude Code</a>
<p>Company</p><a href="/about">About</a><a href="/contact">Contact</a>
</div></details>"""

CSS = """
/* hamburger-menu */
.hm{position:relative}
.hm summary{list-style:none;cursor:pointer;width:42px;height:42px;border-radius:11px;border:1px solid var(--line,#E8EDF6);background:#fff;display:grid;place-items:center;color:var(--ink,#0D1530)}
.hm summary::-webkit-details-marker{display:none}
.hm summary:hover{border-color:#cfd7e6}
.hm summary svg{width:22px;height:22px;fill:none;stroke:currentColor;stroke-width:2;stroke-linecap:round}
.hm .ix,.hm[open] .io{display:none}
.hm[open] .ix{display:block}
.hm .hp{position:absolute;right:0;top:52px;width:270px;max-height:calc(100vh - 90px);overflow:auto;background:#fff;border:1px solid var(--line,#E8EDF6);border-radius:16px;box-shadow:0 24px 60px -20px rgba(13,21,48,.35);padding:8px;z-index:80;text-align:left}
.hm .hp a{display:flex;align-items:center;gap:10px;padding:9px 12px;border-radius:10px;font-size:15px;color:var(--ink,#0D1530)}
.hm .hp a:hover{background:var(--soft,#F6F9FF)}
.hm .hp a svg{width:18px;height:18px;flex:none}
.hm .hp a.hd,.hm .hp a.hg{font-weight:600}
.hm .hp a.hd:first-child{background:var(--blue,#0A6CFF);color:#fff;margin-bottom:4px}
.hm .hp p{margin:10px 12px 4px;font-size:12px;font-weight:600;letter-spacing:.06em;text-transform:uppercase;color:var(--muted,#66708A)}
"""

JS = """<script>/* hamburger-menu */(()=>{const all=()=>document.querySelectorAll('details.hm[open]');document.addEventListener('click',e=>{all().forEach(d=>{if(!d.contains(e.target)||e.target.closest('.hp a'))d.removeAttribute('open')})});document.addEventListener('keydown',e=>{if(e.key==='Escape')all().forEach(d=>d.removeAttribute('open'))})})();</script>"""


def add(t):
    if "/* hamburger-menu */" not in t:
        t = t.replace("</style>", CSS + "</style>", 1)
        t = t.replace("</body>", JS + "\n</body>", 1)
    if 'class="hm"' in t:
        return re.sub(r'<details class="hm">.*?</details>', lambda m: MENU, t, count=1, flags=re.S)
    # Homepage: GitHub icon + Download button -> menu.
    t2 = re.sub(r'<a class="gh" href="[^"]*"[^>]*>.*?</a>\s*<a class="btn b1" href="#download">Download</a>', MENU, t, count=1, flags=re.S)
    if t2 == t:
        # Inner pages: drop the GitHub text link and the Download button, add the menu.
        t2 = re.sub(r'<a href="' + re.escape(GH) + r'" class="hide">GitHub</a><a class="btn" href="/#download">Download</a></nav>',
                    '</nav>' + MENU, t, count=1)
    return t2


changed = 0
for p in sorted(list(R.glob("*.html")) + list(R.glob("blog/*.html"))):
    t = p.read_text()
    n = add(t)
    if n != t:
        p.write_text(n)
        changed += 1
    if 'class="hm"' not in n:
        print("no menu:", p)
print("menu added/updated in", changed, "pages")

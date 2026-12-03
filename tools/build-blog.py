"""Builds the getagentcut.com blog and site-wide SEO changes into the website branch checkout.

Usage: python3 build.py /path/to/agentcut-website-checkout
Idempotent: safe to run again after editing blog/*.md.
"""
import html, json, re, sys, pathlib, markdown

R = pathlib.Path(sys.argv[1])
SITE = "https://getagentcut.com"
GH = "https://github.com/AmirS2411/agentcut"

POSTS_ORDER = [
    "screen-studio-alternative", "ai-step-by-step-guide-generator", "record-demo-video-with-claude-code",
    "agentcut-vs-cap", "mcp-screen-recorder", "bug-report-screen-recording",
]
SHORT = {
    "screen-studio-alternative": "Screen Studio alternative",
    "ai-step-by-step-guide-generator": "AI step-by-step guide generator",
    "record-demo-video-with-claude-code": "Record a demo with Claude Code",
    "agentcut-vs-cap": "AgentCut vs Cap",
    "mcp-screen-recorder": "MCP screen recorder",
    "bug-report-screen-recording": "Bug report screen recording",
}

# ---------- footer ----------
FOOTER_CSS = """
img[width][height]{height:auto}
footer.sf{border-top:1px solid var(--line);padding:48px 0 56px;margin-top:40px}
footer.sf .wrap{display:block;font-size:14px;color:var(--muted)}
footer.sf .fg{display:grid;grid-template-columns:1.4fr 1fr 1fr 1fr 1fr;gap:32px}
footer.sf .fb p{margin:12px 0 0;max-width:260px;line-height:1.6;font-size:14px;color:var(--muted)}
footer.sf h2{font-size:13px;font-weight:600;color:var(--ink);letter-spacing:.02em;margin:4px 0 12px}
footer.sf ul{list-style:none;margin:0;padding:0}
footer.sf li{margin:0 0 9px;font-size:14px;color:var(--muted)}
footer.sf a:hover{color:var(--ink)}
footer.sf .fl{display:flex;justify-content:space-between;flex-wrap:wrap;gap:12px;border-top:1px solid var(--line);margin-top:36px;padding-top:22px;font-size:13px}
@media(max-width:860px){footer.sf .fg{grid-template-columns:1fr 1fr;gap:28px 20px}footer.sf .fb{grid-column:1/-1}}
"""

def footer_html():
    guides = "".join(f'<li><a href="/blog/{s}">{SHORT[s]}</a></li>' for s in
                     ["ai-step-by-step-guide-generator", "record-demo-video-with-claude-code", "mcp-screen-recorder", "bug-report-screen-recording"])
    compare = "".join(f'<li><a href="/blog/{s}">{SHORT[s]}</a></li>' for s in ["screen-studio-alternative", "agentcut-vs-cap"])
    return f"""<footer class="sf"><div class="wrap">
<div class="fg">
<div class="fb"><a href="/" class="logo" style="font-size:16px"><img src="/assets/icon.png" alt="" width="26" height="26" style="width:26px">AgentCut</a>
<p>Free, open-source screen recorder that AI agents drive. One take gives you a finished video and a step-by-step guide.</p></div>
<div><h2>Guides</h2><ul>{guides}</ul></div>
<div><h2>Compare</h2><ul>{compare}<li><a href="/blog">All articles</a></li></ul></div>
<div><h2>Product</h2><ul><li><a href="/download/mac">Download for Mac</a></li><li><a href="/download/windows">Download for Windows</a></li><li><a href="/developers">Developers</a></li><li><a href="/releases">Releases</a></li><li><a href="{GH}">GitHub</a></li></ul></div>
<div><h2>Company</h2><ul><li><a href="/about">About</a></li><li><a href="/contact">Contact</a></li><li><a href="/privacy">Privacy</a></li><li><a href="{GH}/blob/main/LICENSE">MIT License</a></li><li><a href="/llms.txt">llms.txt</a></li></ul></div>
</div>
<div class="fl"><span>Created by Amir Shneider. All Rights Reserved ©</span><span>Recordings stay on your computer.</span></div>
</div></footer>"""

def apply_footer(text):
    text = re.sub(r"<footer[\s\S]*?</footer>", footer_html(), text, count=1)
    if "footer.sf{" not in text:
        text = text.replace("</style>", FOOTER_CSS + "</style>", 1)
    return text

# ---------- page template (from about.html) ----------
about = (R / "about.html").read_text()
STYLE = re.search(r"<style>[\s\S]*?</style>", about).group(0)
BLOG_CSS = """
.doc .meta{display:flex;gap:10px;flex-wrap:wrap}
.doc .crumbs{font-size:14px;color:var(--muted);margin-bottom:18px}
.doc .crumbs a{color:var(--muted)}
.doc .lede{font-size:19px;color:#2B3450;margin-bottom:26px}
.doc .cta{margin:40px 0 8px;padding:24px 26px;border:1px solid var(--line);border-radius:18px;background:var(--soft)}
.doc .cta p{margin:0 0 14px}
.doc .cta .btn{color:#fff}
.doc .cta .btn:hover{text-decoration:none}
.doc table{display:block;overflow-x:auto}
.posts{list-style:none;margin:8px 0 0!important;padding:0}
.posts li{margin:0!important;padding:22px 0;border-bottom:1px solid var(--line)}
.posts h2{font-size:21px;margin:0 0 6px}
.posts h2 a{color:var(--ink)!important}
.posts p{margin:0;font-size:15.5px;color:var(--muted)}
"""
STYLE_BLOG = STYLE.replace("</style>", BLOG_CSS + FOOTER_CSS + "</style>")

def header(active):
    def a(href, label, cls=""):
        cur = ' aria-current="page"' if href == active else ""
        c = f' class="{cls}"' if cls else ""
        return f'<a href="{href}"{cur}{c}>{label}</a>'
    return ('<header class="top"><div class="wrap">\n'
            '<a href="/" class="logo"><img src="/assets/icon.png" alt="" width="36" height="36">AgentCut</a>\n'
            f'<nav class="nl" aria-label="Main">{a("/blog", "Blog")}{a("/developers", "Developers")}{a("/about", "About", "hide")}'
            f'<a href="{GH}" class="hide">GitHub</a><a class="btn" href="/#download">Download</a></nav>\n</div></header>')

def page(title, description, url, md_href, schema, body, active, og_type="website"):
    return f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{html.escape(title)}</title>
<meta name="description" content="{html.escape(description)}">
<link rel="canonical" href="{url}">
<link rel="alternate" type="text/markdown" href="{md_href}">
<link rel="icon" type="image/png" href="/favicon.png">
<link rel="apple-touch-icon" href="/apple-touch-icon.png">
<meta property="og:type" content="{og_type}">
<meta property="og:site_name" content="AgentCut">
<meta property="og:title" content="{html.escape(title)}">
<meta property="og:description" content="{html.escape(description)}">
<meta property="og:url" content="{url}">
<meta property="og:image" content="{SITE}/assets/og-v2.jpg">
<meta name="twitter:card" content="summary_large_image">
<meta name="theme-color" content="#FFFFFF">
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link href="https://fonts.googleapis.com/css2?family=Poppins:wght@400;500;600;700&family=JetBrains+Mono:wght@400;500&display=swap" rel="stylesheet">
<script type="application/ld+json">
{json.dumps(schema, ensure_ascii=False)}
</script>
{STYLE_BLOG}
</head>
<body>
{header(active)}
<main class="doc">
{body}
</main>
{footer_html()}
</body>
</html>
"""

def parse_md(path):
    t = path.read_text()
    m = re.match(r"---\n([\s\S]*?)\n---\n", t)
    fm = {}
    for line in m.group(1).splitlines():
        k, v = line.split(":", 1)
        fm[k.strip()] = v.strip().strip('"')
    return fm, t[m.end():]

def md_to_html(md):
    return markdown.markdown(md, extensions=["tables", "fenced_code"])

BREAD = lambda items: {"@type": "BreadcrumbList", "itemListElement": [
    {"@type": "ListItem", "position": i + 1, "name": n, "item": u} for i, (n, u) in enumerate(items)]}

CTA = ('<div class="cta"><p><strong>Try AgentCut.</strong> Free and open source for macOS 15+ and Windows 10+. '
       'Record once, get a finished video and a step-by-step guide.</p>'
       '<a class="btn" href="/download/mac">Download for Mac</a> &nbsp; <a href="/download/windows">Windows (preview)</a> &nbsp; '
       '<a href="/developers">Connect to Claude Code</a></div>')

posts = []
for slug in POSTS_ORDER:
    fm, body = parse_md(R / "blog" / f"{slug}.md")
    url = f"{SITE}/blog/{slug}"
    h = md_to_html(body)
    # first paragraph after H1 becomes the lede
    h = re.sub(r"(</h1>\s*)<p>", r'\1<p class="lede">', h, count=1)
    h = h.replace("</h1>", '</h1>\n<p class="meta">By Amir Shneider · Updated December 2, 2026</p>', 1)
    h = '<p class="crumbs"><a href="/">AgentCut</a> / <a href="/blog">Blog</a></p>\n' + h
    # CTA before Related line (last paragraph starting with Related)
    h = re.sub(r"(<p>Related:)", CTA + r"\n\1", h, count=1)
    h = h.replace(f'href="{SITE}/', 'href="/')
    schema = {"@context": "https://schema.org", "@graph": [
        {"@type": "BlogPosting", "@id": url + "#post", "headline": fm["title"], "description": fm["description"],
         "url": url, "mainEntityOfPage": url, "datePublished": fm["date"], "dateModified": fm["date"],
         "inLanguage": "en", "image": f"{SITE}/assets/og-v2.jpg",
         "author": {"@type": "Person", "name": "Amir Shneider", "url": f"{SITE}/about"},
         "publisher": {"@id": f"{SITE}/#org"},
         "about": {"@id": f"{SITE}/#app"},
         "isPartOf": {"@type": "Blog", "name": "AgentCut blog", "url": f"{SITE}/blog"}},
        {"@type": "Organization", "@id": f"{SITE}/#org", "name": "AgentCut", "url": f"{SITE}/", "logo": f"{SITE}/assets/icon.png"},
        {"@type": "SoftwareApplication", "@id": f"{SITE}/#app", "name": "AgentCut", "url": f"{SITE}/",
         "applicationCategory": "MultimediaApplication", "operatingSystem": "macOS 15+, Windows 10+",
         "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"}},
        BREAD([("AgentCut", f"{SITE}/"), ("Blog", f"{SITE}/blog"), (fm["title"], url)]) | {"@id": url + "#breadcrumb"},
    ]}
    (R / "blog" / f"{slug}.html").write_text(page(fm["seo_title"], fm["description"], url, f"/blog/{slug}.md", schema, h, "/blog", "article"))
    posts.append((slug, fm, body))

# ---------- blog index ----------
items = "\n".join(f'<li><h2><a href="/blog/{s}">{html.escape(fm["title"])}</a></h2><p>{html.escape(fm["description"])}</p></li>' for s, fm, _ in posts)
idx_desc = "Guides and comparisons for recording demo videos and step-by-step guides with AgentCut, Claude Code and other AI agents."
idx_body = f"""<p class="crumbs"><a href="/">AgentCut</a> / Blog</p>
<h1>AgentCut blog</h1>
<p class="lede">How to record product demos, onboarding videos, bug reports and step-by-step guides, by hand or with an AI agent.</p>
<ul class="posts">
{items}
</ul>
{CTA}"""
idx_schema = {"@context": "https://schema.org", "@type": "Blog", "name": "AgentCut blog", "url": f"{SITE}/blog", "description": idx_desc,
              "publisher": {"@type": "Organization", "name": "AgentCut", "url": f"{SITE}/"},
              "blogPost": [{"@type": "BlogPosting", "headline": fm["title"], "url": f"{SITE}/blog/{s}", "datePublished": fm["date"]} for s, fm, _ in posts],
              "breadcrumb": BREAD([("AgentCut", f"{SITE}/"), ("Blog", f"{SITE}/blog")])}
(R / "blog.html").write_text(page("AgentCut blog: AI demo videos and step-by-step guides", idx_desc, f"{SITE}/blog", "/blog.md", idx_schema, idx_body, "/blog"))
idx_md = f"---\ntitle: AgentCut blog\nurl: {SITE}/blog\ndescription: {idx_desc}\n---\n\n# AgentCut blog\n\n" + \
    "\n".join(f"- [{fm['title']}]({SITE}/blog/{s}.md): {fm['description']}" for s, fm, _ in posts) + "\n"
(R / "blog.md").write_text(idx_md)

# ---------- existing pages: titles, descriptions, nav, footer ----------
META = {
    "index.html": ("AgentCut: AI agent screen recorder for demo videos and step guides",
                   "Free, open-source screen recorder your AI agent drives over MCP. One take gives you a polished demo video and a step-by-step guide. Mac and Windows."),
    "developers.html": ("AgentCut for developers: MCP tools and local HTTP API",
                        "Set up AgentCut with Claude Code or any MCP client. Quickstart, the 15 MCP tools, the local HTTP API, command line options and template fields."),
    "about.html": ("About AgentCut: the open-source screen recorder for AI agents",
                   "Who builds AgentCut, why it exists and how the free, MIT-licensed project is run. Built by Amir Shneider with Claude, for macOS and Windows."),
    "contact.html": ("Contact AgentCut: report a bug or ask a question",
                     "Report a bug, request a feature or ask a question about AgentCut. Open a GitHub issue or email the maintainer directly."),
    "privacy.html": ("AgentCut privacy policy: recordings stay on your computer",
                     "What the AgentCut app and getagentcut.com collect, and what they do not. Recordings stay local, typed text is never stored and the API is localhost-only."),
}
for fn, (title, desc) in META.items():
    p = R / fn
    t = p.read_text()
    t = re.sub(r"<title>.*?</title>", f"<title>{html.escape(title)}</title>", t, count=1)
    t = re.sub(r'<meta name="description" content=".*?">', f'<meta name="description" content="{html.escape(desc)}">', t, count=1)
    t = re.sub(r'<meta property="og:title" content=".*?">', f'<meta property="og:title" content="{html.escape(title)}">', t, count=1)
    if fn != "index.html":
        t = re.sub(r'<meta property="og:description" content=".*?">', f'<meta property="og:description" content="{html.escape(desc)}">', t, count=1)
    t = apply_footer(t)
    if fn == "index.html":
        if 'href="/blog"' not in t.split("</nav>")[0]:
            t = t.replace('<a href="/developers">Developers</a></div>', '<a href="/developers">Developers</a><a href="/blog">Blog</a></div>', 1)
        # image dimensions
        t = t.replace('<a href="#" class="logo"><img src="/assets/icon.png" alt="">', '<a href="#" class="logo"><img src="/assets/icon.png" alt="" width="36" height="36">', 1)
        t = t.replace('<img class="ic" src="/assets/icon.png" alt="AgentCut app icon">', '<img class="ic" src="/assets/icon.png" alt="AgentCut app icon" width="96" height="96" fetchpriority="high">', 1)
        t = re.sub(r'(\n\s*)<img src="/assets/icon.png" alt="">', r'\1<img src="/assets/icon.png" alt="" width="64" height="64">', t, count=1)
    else:
        t = re.sub(r'<nav class="nl" aria-label="Main">', '<nav class="nl" aria-label="Main"><a href="/blog">Blog</a>', t, count=1) if 'href="/blog"' not in t.split("</header>")[0] else t
    p.write_text(t)
    mdp = R / fn.replace(".html", ".md")
    if mdp.exists():
        mt = mdp.read_text()
        mt = re.sub(r"^description: .*$", f"description: {desc}", mt, count=1, flags=re.M)
        mdp.write_text(mt)

t = (R / "404.html").read_text()
(R / "404.html").write_text(apply_footer(t))

# ---------- homepage hero: full first screen on wide screens, always above the fold ----------
HERO_CSS = """
/* hero-fold */
@media(min-width:900px){
.hero{min-height:100vh;min-height:100svh;display:flex;align-items:center;padding:88px 0 40px}
.hero>.wrap{width:100%}
.hero img.ic{width:clamp(60px,10vh,96px);height:auto;margin-bottom:clamp(12px,2.6vh,26px)}
.hero h1{font-size:clamp(40px,min(7vw,9.4vh),86px);max-width:11.2em;text-wrap:balance}
.hero .sub{margin-top:clamp(12px,2.2vh,22px)}
}
"""
t = (R / "index.html").read_text()
if "/* hero-fold */" not in t:
    t = t.replace("</style>", HERO_CSS + "</style>", 1)
    (R / "index.html").write_text(t)

# ---------- privacy: disclose Cloudflare Web Analytics ----------
OLD = "- getagentcut.com is a static site hosted on Cloudflare Pages. It sets no cookies and runs no analytics or advertising scripts."
NEW = "- getagentcut.com is a static site hosted on Cloudflare Pages. It sets no cookies and runs no advertising scripts. It uses Cloudflare Web Analytics, which counts page views without cookies and without tracking you across sites."
for fn in ["privacy.md", "privacy.html", "llms-full.txt"]:
    p = R / fn
    t = p.read_text()
    t = t.replace(OLD, NEW)
    t = t.replace(OLD[2:].replace("getagentcut.com is", "getagentcut.com is"), NEW[2:])
    t = t.replace("It sets no cookies and runs no analytics or advertising scripts.", "It sets no cookies and runs no advertising scripts. It uses Cloudflare Web Analytics, which counts page views without cookies and without tracking you across sites.")
    p.write_text(t)

# ---------- sitemap ----------
urls = [("/", "2026-12-02"), ("/developers", "2026-12-02"), ("/blog", "2026-12-02")] + \
       [(f"/blog/{s}", fm["date"]) for s, fm, _ in posts] + \
       [("/about", "2026-12-02"), ("/contact", "2026-12-02"), ("/privacy", "2026-12-02")]
(R / "sitemap.xml").write_text('<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n' +
    "".join(f"<url><loc>{SITE}{u}</loc><lastmod>{d}</lastmod></url>\n" for u, d in urls) + "</urlset>\n")

# ---------- llms.txt ----------
lt = (R / "llms.txt").read_text()
if "## Blog" not in lt:
    block = "## Blog\n\n" + "\n".join(f"- [{fm['title']}]({SITE}/blog/{s}.md): {fm['description']}" for s, fm, _ in posts) + "\n\n"
    lt = lt.replace("## Company", block + "## Company", 1)
    (R / "llms.txt").write_text(lt)

# ---------- llms-full.txt ----------
lf = (R / "llms-full.txt").read_text()
lf = re.sub(r"\n---\n\nURL: https://getagentcut.com/blog/[\s\S]*?(?=\n---\n\nURL: |\Z)", "", lf)
for s, fm, body in posts:
    lf = lf.rstrip("\n") + f"\n\n---\n\nURL: {SITE}/blog/{s}\n\n{body.strip()}\n"
(R / "llms-full.txt").write_text(lf)

# ---------- worker ----------
w = (R / "_worker.js").read_text()
if '"/blog"' not in w:
    add = '  "/blog": "/blog.md",\n' + "".join(f'  "/blog/{s}": "/blog/{s}.md",\n' for s in POSTS_ORDER)
    w = w.replace('  "/developers": "/developers.md",\n', '  "/developers": "/developers.md",\n' + add, 1)
if "Strict-Transport-Security" not in w:
    w = w.replace("export default {\n  async fetch(request, env) {",
"""const SECURITY_HEADERS = {
  "Strict-Transport-Security": "max-age=31536000; includeSubDomains",
  "X-Frame-Options": "DENY",
  "Permissions-Policy": "camera=(), microphone=(), geolocation=()",
};

function secure(res) {
  if (!res || res.status === 101) return res;
  const out = new Response(res.body, res);
  for (const [k, v] of Object.entries(SECURITY_HEADERS)) out.headers.set(k, v);
  return out;
}

export default {
  async fetch(request, env) {
    return secure(await handle(request, env));
  },
};

async function handle(request, env) {
  {""", 1)
    # close: original ended with "  },\n};\n" -> handle body ends
    w = re.sub(r"\n    return res;\n  },\n};\s*$", "\n    return res;\n  }\n}\n", w)
    (R / "_worker.js").write_text(w)
else:
    (R / "_worker.js").write_text(w)
# ---------- header hamburger menu (replaces the Download button; see tools/add-menu.py) ----------
import subprocess
subprocess.run([sys.executable, str(pathlib.Path(__file__).with_name("add-menu.py")), str(R)], check=True)
print("built", len(posts), "posts")

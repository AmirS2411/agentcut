// Cloudflare Pages advanced-mode worker for getagentcut.com.
// Adds agent-friendly behavior on top of the static assets:
//  - Markdown content negotiation (Accept: text/markdown) on every page, with Vary: Accept
//  - ?mode=agent view (structured Markdown)
//  - Real 404 status, with a Markdown body for agents
//  - Correct Content-Type for .md and .txt files

const MD_FOR_PATH = {
  "/": "/index.md",
  "/index.html": "/index.md",
  "/about": "/about.md",
  "/releases": "/releases.md",
  "/contact": "/contact.md",
  "/privacy": "/privacy.md",
  "/developers": "/developers.md",
  "/blog": "/blog.md",
  "/blog/screen-studio-alternative": "/blog/screen-studio-alternative.md",
  "/blog/ai-step-by-step-guide-generator": "/blog/ai-step-by-step-guide-generator.md",
  "/blog/record-demo-video-with-claude-code": "/blog/record-demo-video-with-claude-code.md",
  "/blog/agentcut-vs-cap": "/blog/agentcut-vs-cap.md",
  "/blog/mcp-screen-recorder": "/blog/mcp-screen-recorder.md",
  "/blog/bug-report-screen-recording": "/blog/bug-report-screen-recording.md",
};

const MD_TYPE = "text/markdown; charset=utf-8";

function normalize(pathname) {
  if (pathname.length > 1 && pathname.endsWith("/")) pathname = pathname.slice(0, -1);
  if (pathname.endsWith(".html") && pathname !== "/index.html") pathname = pathname.slice(0, -5);
  return pathname;
}

// Returns true when the client prefers Markdown over HTML.
function wantsMarkdown(accept) {
  if (!accept) return false;
  let md = -1, html = -1, any = -1;
  for (const part of accept.toLowerCase().split(",")) {
    const [type, ...params] = part.trim().split(";").map((s) => s.trim());
    let q = 1;
    for (const p of params) if (p.startsWith("q=")) q = parseFloat(p.slice(2)) || 0;
    if (type === "text/markdown" || type === "text/x-markdown") md = Math.max(md, q);
    else if (type === "text/html" || type === "application/xhtml+xml") html = Math.max(html, q);
    else if (type === "*/*" || type === "text/*") any = Math.max(any, q);
  }
  return md > 0 && md >= html && md >= any;
}

function estimateTokens(text) {
  return String(Math.ceil(text.length / 4));
}

async function markdownResponse(env, request, assetPath, status, canonical) {
  const res = await env.ASSETS.fetch(new Request(new URL(assetPath, request.url)));
  if (!res.ok) return null;
  const body = await res.text();
  const headers = new Headers({
    "Content-Type": MD_TYPE,
    "Vary": "Accept",
    "Cache-Control": "public, max-age=0, must-revalidate",
    "X-Markdown-Tokens": estimateTokens(body),
    "X-Content-Type-Options": "nosniff",
    "Access-Control-Allow-Origin": "*",
  });
  if (canonical) headers.set("Link", `<${canonical}>; rel="canonical"`);
  return new Response(request.method === "HEAD" ? null : body, { status, headers });
}

function withHeaders(res, extra) {
  const out = new Response(res.body, res);
  for (const [k, v] of Object.entries(extra)) {
    if (k === "Link") {
      const cur = out.headers.get("Link");
      out.headers.set("Link", cur ? `${cur}, ${v}` : v);
    } else if (k === "Vary") {
      const cur = out.headers.get("Vary");
      if (!cur) out.headers.set("Vary", v);
      else if (!cur.toLowerCase().split(",").map((s) => s.trim()).includes(v.toLowerCase())) out.headers.set("Vary", `${cur}, ${v}`);
    } else {
      out.headers.set(k, v);
    }
  }
  return out;
}

const SECURITY_HEADERS = {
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
  {
    const url = new URL(request.url);

    // Canonical host
    if (url.hostname === "www.getagentcut.com") {
      url.hostname = "getagentcut.com";
      return Response.redirect(url.toString(), 301);
    }

    if (request.method !== "GET" && request.method !== "HEAD") {
      return env.ASSETS.fetch(request);
    }

    const path = normalize(url.pathname);
    const mdPath = MD_FOR_PATH[path];
    const canonical = mdPath ? `https://getagentcut.com${path === "/index.html" ? "/" : path}` : null;

    // Agent view
    if (url.searchParams.get("mode") === "agent" && mdPath) {
      const res = await markdownResponse(env, request, path === "/" || path === "/index.html" ? "/agent.md" : mdPath, 200, canonical);
      if (res) return res;
    }

    // Markdown negotiation on HTML pages
    if (mdPath && wantsMarkdown(request.headers.get("Accept"))) {
      const res = await markdownResponse(env, request, mdPath, 200, canonical);
      if (res) return res;
    }

    const res = await env.ASSETS.fetch(request);

    // Real 404s: JSON for API-style requests, Markdown for agents
    if (res.status === 404) {
      const accept = request.headers.get("Accept") || "";
      if (/application\/(json|problem\+json)/i.test(accept) && !/text\/html/i.test(accept) || url.pathname.startsWith("/api/") || url.pathname.startsWith("/v1/")) {
        return new Response(JSON.stringify({
          error: "not_found",
          status: 404,
          message: `No resource at ${url.pathname}. getagentcut.com hosts docs only; the AgentCut API runs locally at http://127.0.0.1:7878.`,
          docs: "https://getagentcut.com/developers",
          openapi: "https://getagentcut.com/openapi.json",
          llms: "https://getagentcut.com/llms.txt",
        }, null, 2), { status: 404, headers: { "Content-Type": "application/json; charset=utf-8", "Vary": "Accept", "Access-Control-Allow-Origin": "*" } });
      }
      if (wantsMarkdown(accept) || !/text\/html/i.test(accept)) {
        const md = await markdownResponse(env, request, "/404.md", 404, null);
        if (md) return md;
      }
      return withHeaders(res, { "Vary": "Accept" });
    }

    if (url.pathname === "/.well-known/api-catalog") {
      return withHeaders(res, { "Content-Type": 'application/linkset+json; profile="https://www.rfc-editor.org/info/rfc9727"', "Access-Control-Allow-Origin": "*" });
    }
    if (url.pathname.endsWith(".json")) {
      return withHeaders(res, { "Content-Type": url.pathname === "/openapi.json" ? "application/openapi+json; charset=utf-8" : "application/json; charset=utf-8", "Access-Control-Allow-Origin": "*" });
    }

    // Plain-text and Markdown files
    if (url.pathname.endsWith(".md")) {
      return withHeaders(res, { "Content-Type": MD_TYPE, "Access-Control-Allow-Origin": "*" });
    }
    if (url.pathname.endsWith(".txt")) {
      return withHeaders(res, { "Content-Type": "text/plain; charset=utf-8", "Access-Control-Allow-Origin": "*" });
    }

    // HTML pages: advertise the Markdown alternate and vary on Accept
    if (mdPath) {
      return withHeaders(res, {
        "Vary": "Accept",
        "Link": `<${mdPath}>; rel="alternate"; type="text/markdown", </llms.txt>; rel="describedby"; type="text/plain", </.well-known/api-catalog>; rel="api-catalog", </openapi.json>; rel="service-desc"`,
      });
    }

    return res;
  }
}

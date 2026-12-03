() => {
  // AgentCut page cleaner: closes cookie/consent banners (rejects optional cookies) and promo popups
  // (newsletter, discount, get-the-app) in the current page and its open shadow roots.
  // Playwright MCP: pass this function to browser_evaluate. Claude in Chrome: run `(<this>)()` with javascript_tool.
  // Keep in sync with the copies in Sources/AgentCutMCP/main.swift and windows/src/AgentCut.Mcp/Program.cs.
  const done = [];
  const norm = s => (s || '').replace(/\s+/g, ' ').trim().toLowerCase().replace(/[.!:…]+$/, '');
  const REJECT = /^(reject|decline|refuse|deny)( all)?( cookies)?$|^(only|use) (necessary|essential)|^(necessary|essential)( cookies)? only$|^continue without (accepting|agreeing)$|^reject (non-essential|optional|additional)|^(i )?do not accept$|^allow (necessary|essential) only$/;
  const NEUTRAL = /^(ok|okay|got it|i understand|understood|dismiss|close( banner| dialog| modal| popup)?|no,? thanks|no thank you|not now|maybe later|skip|x|×|✕|✖)$/;
  const CONSENT_HINT = /cookie|consent|gdpr|onetrust|didomi|cookiebot|usercentrics|truste|quantcast|qc-cmp|sp_message|fc-consent|cmp|cc-banner|cc-window|iubenda|osano|termly/;
  const CONSENT_TEXT = /cookie|consent|gdpr|your privacy|privacy choices|privacy preferences|personal data/;
  const PROMO_TEXT = /newsletter|subscribe|sign up for|% off|discount|coupon|download (our|the) app|get the app|open in app|turn on notifications|enable notifications|join our/;
  const DIALOG = el => el.matches?.('[role=dialog],[role=alertdialog],[aria-modal=true],dialog[open]') ||
    /modal|popup|pop-up|overlay|newsletter|interstitial|lightbox/.test(String(el.className || '') + ' ' + (el.id || ''));
  const visible = el => {
    const r = el.getBoundingClientRect(), cs = getComputedStyle(el);
    return r.width > 0 && r.height > 0 && cs.visibility !== 'hidden' && cs.display !== 'none' && cs.opacity !== '0';
  };
  const label = el => norm(el.innerText || el.value || el.getAttribute('aria-label') || el.title || '');
  const up = el => el.parentElement || (el.getRootNode && el.getRootNode().host) || null;
  const buttons = [];
  const collect = root => {
    root.querySelectorAll('button,[role=button],a,input[type=button],input[type=submit]').forEach(b => buttons.push(b));
    root.querySelectorAll('*').forEach(e => { if (e.shadowRoot) collect(e.shadowRoot); });
  };
  collect(document);
  const handled = new Set();
  const containerOf = b => {
    for (let a = up(b), i = 0; a && a !== document.body && a !== document.documentElement && i < 14; a = up(a), i++) {
      const hint = (String(a.className || '') + ' ' + (a.id || '') + ' ' + (a.getAttribute('aria-label') || '')).toLowerCase();
      const text = (a.innerText || '').toLowerCase();
      const small = text.length < 1800;
      if (CONSENT_HINT.test(hint) || (small && CONSENT_TEXT.test(text))) return [a, 'consent'];
      if (DIALOG(a) && small && PROMO_TEXT.test(text)) return [a, 'promo'];
    }
    return null;
  };
  const groups = new Map();
  for (const b of buttons) {
    if (!visible(b)) continue;
    const l = label(b);
    if (!l || l.length > 60) continue;
    const c = containerOf(b);
    if (!c) continue;
    if (!groups.has(c[0])) groups.set(c[0], { kind: c[1], items: [] });
    groups.get(c[0]).items.push([b, l]);
  }
  for (const [box, g] of groups) {
    if ([...handled].some(h => h.contains(box) || box.contains(h))) continue;
    const pick = re => g.items.find(([, l]) => re.test(l));
    const hit = g.kind === 'consent'
      ? (pick(REJECT) || g.items.find(([, l]) => /cookie/.test(l) && /reject|decline|necessary|essential/.test(l)) || pick(NEUTRAL))
      : pick(NEUTRAL);
    if (!hit) continue;
    hit[0].click();
    handled.add(box);
    done.push(g.kind + ': ' + hit[1]);
  }
  return { dismissed: done, note: done.length ? 'Closed ' + done.length + ' popup(s).' : 'Nothing to close in this frame.' };
}

/* Concept demo. Plain JavaScript, no build step: open index.html in a browser.
   Content lives in data/*.js. This file only draws it. */
(function () {
  'use strict';
  var D = window.DEMO;
  var app = document.getElementById('app');
  var nav = document.getElementById('rail');
  var reduceMotion = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  var state = { route: 'home', cap: 1, showcase: 0, view: 'case', mode: 'unsecured', step: 0, part: 'groups',
                rule: { who: 'rebecca', via: 'assistant', tool: 'approve_claim' }, filter: 0, capView: 'why', evView: 'records', tstep: -1, tvar: 0, link: 'payment', playing: false, flip: false };
  var timer = null, raf = null;

  var VIEWS = [['case', 'The case'], ['play', 'Play it'], ['built', 'How it is built'], ['rule', 'Try the rule'], ['record', 'The record']];
  var CAPVIEWS = [['why', '', 'Why it matters'], ['tech', '/tech', 'Red Hat technology'], ['map', '/map', 'Where it sits'], ['together', '/together', 'How it works together'], ['demo', '/demo', 'In our demo']];
  var IDVIEWS = [['why', '', 'Why an ID'], ['sa', '/sa', 'Service account'], ['spiffe', '/spiffe', 'SPIFFE: issuing'], ['use', '/use', 'SPIFFE: in use'], ['principal', '/principal', 'Keycloak principal'], ['choose', '/choose', 'Which to use']];
  var EVVIEWS = [['records', '', 'What is recorded'], ['chain', '/chain', 'One payout, followed back'], ['night', '/night', 'An operator\u2019s night'], ['kill', '/kill', 'The kill switch']];

  function esc(s) { return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;'); }
  function sc(n) { return D.showcases.filter(function (s) { return s.n === n; })[0]; }
  function cap(n) { return D.capabilities.filter(function (c) { return c.n === n; })[0]; }
  function capsOf(n) { return D.capabilities.filter(function (c) { return c.showcases.indexOf(n) >= 0 && c.showcases.length < D.showcases.length; }); }

  /* ------------------------------------------------------------------ fit: each screen is laid out on a canvas of at least
     1600 x 900 (wider or taller when the window is) and scaled to the window, like a slide */
  var stage = document.getElementById('stage'), root = document.documentElement;
  /* the hands-on guide. Served by a cluster's Showroom (/antora/concept-demo/), it is the Showroom itself: the guide beside
     the live apps, at its start (the guided Showroom does not open at a page). On GitHub Pages the static guide next to
     this page, at the showcase's page; from disk, the online one */
  var SHOWROOM = /\/antora\/concept-demo\//.test(location.pathname) ? location.pathname.replace(/antora\/concept-demo\/.*$/, '') : null;
  function guide(page) {
    if (SHOWROOM) return SHOWROOM;
    return (location.protocol === 'file:' ? D.site.guideOnline : D.site.guideBase) + (page || 'index.html');
  }
  function fit() {
    var w = window.innerWidth, h = window.innerHeight, s = Math.min(w / 1600, h / 900);
    root.classList.add('fit'); stage.style.zoom = s; stage.style.width = (w / s) + 'px'; stage.style.height = (h / s) + 'px';
  }
  window.addEventListener('resize', fit);   // fill() follows, registered below

  /* ------------------------------------------------------------------ routing: one screen per address, in one order */
  function viewOf(list, v) { return list.some(function (x) { return x[0] === v; }) ? v : list[0][0]; }
  function suffixOf(list, v) { return list.filter(function (x) { return x[0] === v; })[0][1]; }
  function here() {
    var r = state.route;
    return r === 'cap' ? '#/c/' + state.cap + suffixOf(CAPVIEWS, state.capView) : r === 'ident' ? '#/identity' + suffixOf(IDVIEWS, state.idView) : r === 'evidence' ? '#/evidence' + suffixOf(EVVIEWS, state.evView)
      : r === 'showcases' ? '#/showcases' : r === 'showcase' ? '#/s/' + state.showcase + '/' + state.view : '#/';
  }
  var ORDER = null;
  function order() {   // the menu order: overview, the controls, the showcases, the evidence. The pager and the keys walk this list
    if (ORDER) return ORDER;
    var o = [['#/', 'Overview']];
    D.capabilities.forEach(function (c) { CAPVIEWS.forEach(function (v) { o.push(['#/c/' + c.n + v[1], c.name + ': ' + v[2]]); });
      if (c.n === 2) IDVIEWS.forEach(function (v) { o.push(['#/identity' + v[1], 'Agent identity: ' + v[2]]); }); });   // the deep dive follows its control
    o.push(['#/showcases', 'Demo showcases']);
    D.showcases.forEach(function (s) { var d = D.details[s.n]; if (d) VIEWS.forEach(function (v) { if (v[0] !== 'rule' || d.rule) o.push(['#/s/' + s.n + '/' + v[0], 'Showcase ' + s.n + ': ' + v[1]]); }); });
    EVVIEWS.forEach(function (v) { o.push(['#/evidence' + v[1], 'Evidence: ' + v[2]]); });
    return (ORDER = o);
  }
  function pos(h) { var o = order(); for (var i = 0; i < o.length; i++) if (o[i][0] === h) return i; return -1; }
  function go(dir) { var t = order()[pos(here()) + (dir === 'fwd' ? 1 : -1)]; if (t) location.hash = t[0]; }

  function readHash() {
    var m = (location.hash || '#/').replace(/^#\/?/, '').split('/'), from = pos(here());
    state.route = 'home';
    if (m[0] === 'c' && cap(parseInt(m[1], 10))) { state.route = 'cap'; if (state.cap !== parseInt(m[1], 10)) state.tvar = 0; state.cap = parseInt(m[1], 10); state.capView = viewOf(CAPVIEWS, m[2]); state.tstep = -1; }
    else if (m[0] === 'identity') { state.route = 'ident'; state.idView = viewOf(IDVIEWS, m[1]); state.tstep = -1; }
    else if (m[0] === 'evidence') { state.route = 'evidence'; state.evView = viewOf(EVVIEWS, m[1]); }
    else if (m[0] === 'showcases') state.route = 'showcases';
    else if (m[0] === 's' && D.details[parseInt(m[1], 10)]) {
      var was = state.showcase;
      state.route = 'showcase'; state.showcase = parseInt(m[1], 10);
      if (was !== state.showcase) { state.step = 0; state.mode = 'unsecured'; state.part = D.details[state.showcase].parts[0].id; }
      state.view = VIEWS.some(function (v) { return v[0] === m[2]; }) ? m[2] : 'case';
    }
    stopPlay();
    var to = pos(here());
    render(from < 0 || to < 0 || from === to ? 'fade' : to > from ? 'fwd' : 'back');
    window.scrollTo(0, 0);
  }

  function drawNav() {
    var items = [['home', '#/', 'Overview'], ['cap', '#/c/' + state.cap, 'Controls'], ['demos', '#/showcases', 'Demo showcases'], ['evidence', '#/evidence', 'Evidence']];
    nav.innerHTML = items.map(function (i) {
      var on = i[0] === 'demos' ? state.route === 'showcase' || state.route === 'showcases' : i[0] === 'cap' ? state.route === 'cap' || state.route === 'ident' : state.route === i[0];
      return '<a class="nav-item' + (on ? ' is-on' : '') + '" href="' + i[1] + '"' + (on ? ' aria-current="page"' : '') + '>' + i[2] + '</a>';
    }).join('');
    document.getElementById('guide-link').href = guide();
    document.getElementById('repo-link').href = D.site.repo;
  }

  /* ------------------------------------------------------------------ the frame of a screen: a compact head, the views, the pager */
  function pager() {
    var o = order(), i = pos(here()), p = o[i - 1], n = o[i + 1];
    return '<nav class="pager" aria-label="Screens">' +
      (p ? '<a class="pg pg-prev" href="' + p[0] + '" title="' + esc(p[1]) + '" aria-label="Previous: ' + esc(p[1]) + '">←</a>' : '') +
      (n ? '<a class="pg pg-next" href="' + n[0] + '"><i>Next</i>' + esc(n[1]) + ' →</a>' : '') + '</nav>';
  }
  function tabs(list, cur, base) {
    return '<nav class="tabs" aria-label="Views">' + list.map(function (v) { var on = v[0] === cur;
      return '<a class="tab' + (on ? ' is-on' : '') + '" href="' + base + v[1] + '"' + (on ? ' aria-current="page"' : '') + '>' + esc(v[2]) + '</a>'; }).join('') + '</nav>';
  }
  function shead(o) {
    return '<header class="sh">' + (o.icon ? '<span class="sh-ico">' + ico(o.icon, 34) + '</span>' : '') +
        '<div class="sh-t"><p class="sh-crumb">' + o.crumb + '</p><h1>' + esc(o.title) + '</h1>' + (o.sub ? '<p class="sh-sub">' + esc(o.sub) + '</p>' : '') + '</div>' +
        (o.side ? '<div class="sh-side">' + o.side + '</div>' : '') + '</header>' +
      '<div class="sh-bar">' + (o.nav || '<span></span>') + pager() + '</div>';
  }
  function prodIcon(by) { return /OpenShift/.test(by) ? 'img/logo-openshift-icon.svg' : 'img/redhat-hat.svg'; }

  /* ------------------------------------------------------------------ icons: simple line drawings, 24 by 24 */
  var ICON = {
    shield: '<path d="M12 3l7 3v5c0 4.5-3 8-7 10-4-2-7-5.5-7-10V6z"/><path d="M9 11.5l2.2 2.2 3.8-4.2"/>',
    id: '<rect x="3" y="5.5" width="18" height="13" rx="2.2"/><circle cx="9" cy="10.8" r="2"/><path d="M5.8 15.6c.7-2 5.7-2 6.4 0M15 10h3.2M15 13.5h3.2"/>',
    tool: '<path d="M15.5 3.5a5 5 0 0 0-4.6 6.9l-7.4 7.4a1.9 1.9 0 0 0 2.7 2.7l7.4-7.4a5 5 0 0 0 6.9-4.6l-3 3-3-1-1-3z"/>',
    filter: '<path d="M3.5 5h17l-6.5 7.5v5.5l-4 2v-7.500z"/>',
    key: '<circle cx="8" cy="15.5" r="4"/><path d="M11 12.5L20 3.500M17 6.500l3 3M14 9.500l2.200 2.200"/>',
    seal: '<circle cx="12" cy="12" r="9"/><path d="M7.800 12.300l3 3 5.400-6.200"/>',
    eye: '<path d="M2 12c3.200-6.500 16.800-6.500 20 0-3.200 6.500-16.800 6.500-20 0z"/><circle cx="12" cy="12" r="3.200"/>',
    trace: '<path d="M4 4v16M4 7h8M8 12h10M12 17h8"/>',
    chart: '<path d="M3 20h18M6 20v-8M11 20V6M16 20v-5M20 9l-2.500-3-2.500 3"/>',
    box: '<path d="M12 3l8 4.200v9.600L12 21l-8-4.200V7.200z"/><path d="M4 7.200l8 4.300 8-4.300M12 11.500V21"/>',
    agent: '<rect x="4" y="8" width="16" height="11.500" rx="3.200"/><path d="M12 8V5.200M1.800 12.500v3M22.200 12.500v3M9.500 16.200h5"/><circle cx="12" cy="3.800" r="1.400"/><circle class="dot" cx="9" cy="12.400" r="1.300"/><circle class="dot" cx="15" cy="12.400" r="1.300"/>'
  };
  function ico(name, size) { return '<svg class="ico" viewBox="0 0 24 24" width="' + size + '" height="' + size + '" aria-hidden="true">' + ICON[name] + '</svg>'; }
  function icoAt(name, cx, cy, size) { var s = size / 24; return '<g class="ico" transform="translate(' + (cx - size / 2) + ' ' + (cy - size / 2) + ') scale(' + s + ')">' + ICON[name] + '</g>'; }

  /* ------------------------------------------------------------------ the platform map (SVG) */
  var P = {
    people: { x: 10, y: 146, w: 150, h: 70, t: 'People', s: 'their own rights', kind: 'person' },
    agent: { x: 206, y: 146, w: 170, h: 70, t: 'Agent', s: 'in a sandbox', kind: 'app' },
    keycloak: { x: 450, y: 20, w: 210, h: 66, t: 'Keycloak', s: 'the user plus the agent', kind: 'control' },
    guard: { x: 450, y: 114, w: 166, h: 66, t: 'Guardrails', s: 'prompts and answers', kind: 'control' },
    aigw: { x: 640, y: 114, w: 204, h: 66, t: 'AI gateway', s: 'access, keys, budgets', kind: 'control' },
    models: { x: 868, y: 114, w: 122, h: 66, t: 'Models', s: 'inside, outside', kind: 'app' },
    gateway: { x: 450, y: 208, w: 394, h: 74, t: 'MCP gateway', s: 'identity, a rule per tool, guardrails on results', kind: 'control' },
    tools: { x: 868, y: 212, w: 122, h: 66, t: 'Tools', s: 'MCP servers', kind: 'app' },
    pipeline: { x: 10, y: 352, w: 380, h: 74, t: 'Release pipeline', s: 'build, scan, evaluate, sign, verify, promote', kind: 'control' },
    observe: { x: 450, y: 352, w: 540, h: 74, t: 'Observability and control', s: 'traces, metrics, alerts, audit chain, kill switch', kind: 'control' }
  };
  var PE = [
    [[160, 181], [206, 181]],
    [[291, 146], [291, 53], [450, 53]],
    [[376, 168], [420, 168], [420, 147], [450, 147]],
    [[616, 147], [640, 147]], [[844, 147], [868, 147]],
    [[376, 196], [420, 196], [420, 245], [450, 245]],
    [[844, 245], [868, 245]],
    [[291, 352], [291, 262]]
  ];
  function pmap(hi) {
    hi = hi || [];
    function cls(id) { return hi.length ? (hi.indexOf(id) >= 0 ? ' is-lit' : ' is-quiet') : ''; }
    var nodes = Object.keys(P).map(function (id) {
      var n = P[id], tx = n.kind === 'person' ? n.x + 16 : n.x + 16;
      return '<g class="node node-' + (n.kind === 'person' ? 'app' : n.kind) + cls(id) + '" data-part="' + id + '">' +
        '<rect x="' + n.x + '" y="' + n.y + '" width="' + n.w + '" height="' + n.h + '" rx="10"/>' +
        '<text class="node-t" x="' + tx + '" y="' + (n.y + 30) + '">' + esc(n.t) + '</text>' +
        '<text class="node-s" x="' + tx + '" y="' + (n.y + 52) + '">' + esc(n.s) + '</text></g>';
    }).join('');
    var edges = PE.map(function (p) { return '<path class="edge" d="' + pathD(p) + '" marker-end="url(#arrow2)"/>'; }).join('');
    return '<div class="board pmap" id="pmap"><svg class="board-svg" viewBox="0 0 1000 446" role="img" aria-label="The platform around one agent">' +
      '<defs><marker id="arrow2" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0 L10 5 L0 10 z"/></marker></defs>' +
      // observability spans the whole platform: a frame round every part, standing on its own box
      '<g class="bound obs-frame' + cls('observe') + '" data-part="observe"><rect x="3" y="7" width="994" height="432" rx="16"/>' +
        '<text x="16" y="30">observed: every part reports traces, metrics and audit</text></g>' +
      '<g class="bound' + cls('boundary') + '" data-part="boundary"><rect x="184" y="108" width="214" height="154" rx="14"/><text x="194" y="99">isolation</text></g>' +
      edges + nodes + '</svg></div>';
  }
  function lightMap(parts, root) {
    var els = document.querySelectorAll((root || '#pmap') + ' [data-part]');
    Array.prototype.forEach.call(els, function (el) {
      var id = el.getAttribute('data-part');
      el.classList.toggle('is-lit', !!parts && parts.indexOf(id) >= 0);
      el.classList.toggle('is-quiet', !!parts && parts.indexOf(id) < 0);
    });
  }

  /* ------------------------------------------------------------------ one agent, the controls around it (SVG) */
  var RC = { x: 570, y: 298 };
  var RP = { 2: [570, 102, 'top'], 3: [800, 172, 'right'], 4: [866, 326, 'right'], 5: [720, 468, 'right'], 7: [420, 468, 'left'], 6: [274, 326, 'left'], 1: [340, 172, 'left'] };
  function wrap(s, max) {
    var out = [], line = '';
    s.split(' ').forEach(function (w) { if (line && (line + ' ' + w).length > max) { out.push(line); line = w; } else line = line ? line + ' ' + w : w; });
    if (line) out.push(line);
    return out;
  }
  /* the platform: the Red Hat OpenShift icon and wordmark, then Red Hat AI (img/), named by site.platform for screen readers.
     The Red Hat AI letters are kept no taller than the OpenShift ones. Reverse (white) versions on the dark board. */
  var PM = { icon: 44, word: 40, wordAR: 157.5 / 66.5, ai: 24, aiAR: 900 / 181 };
  function platformMark() {
    var y = 560, ww = PM.word * PM.wordAR, aw = PM.ai * PM.aiAR, gap = 40;
    var x0 = RC.x - (PM.icon + 10 + ww + gap + aw) / 2, xd = x0 + PM.icon + 10 + ww + gap / 2;
    return '<g class="pmark" role="img" aria-label="' + esc(D.site.platform) + '">' +
      '<image href="img/logo-openshift-icon-reverse.svg" x="' + x0 + '" y="' + y + '" width="' + PM.icon + '" height="' + PM.icon + '"/>' +
      '<image href="img/openshift-wordmark-reverse.svg" x="' + (x0 + PM.icon + 10) + '" y="' + (y + (PM.icon - PM.word) / 2) + '" width="' + ww + '" height="' + PM.word + '"/>' +
      '<path class="pm-div" d="M' + xd + ' ' + (y + 4) + ' V' + (y + PM.icon - 4) + '"/>' +
      '<image href="img/logo-redhat-ai-reverse.png" x="' + (xd + gap / 2) + '" y="' + (y + (PM.icon - PM.ai) / 2) + '" width="' + aw + '" height="' + PM.ai + '"/></g>';
  }

  function ring() {
    var ag = D.site.agent;
    var spokes = D.capabilities.map(function (c) { var p = RP[c.n];
      return '<path class="spoke" data-part="c' + c.n + '" d="M' + RC.x + ' ' + RC.y + ' L' + p[0] + ' ' + p[1] + '"/>'; }).join('');
    var nodes = D.capabilities.map(function (c) {
      var p = RP[c.n], side = p[2], x = p[0], y = p[1], label;
      if (side === 'top') label = '<text class="rn-t" x="' + x + '" y="' + (y - 74) + '" text-anchor="middle">' + esc(c.name) + '</text>' +
        '<text class="rn-s" x="' + x + '" y="' + (y - 51) + '" text-anchor="middle">' + esc(c.short) + '</text>';
      else { var tx = side === 'right' ? x + 52 : x - 52, anchor = side === 'right' ? 'start' : 'end';
        label = '<text class="rn-t" x="' + tx + '" y="' + (y - 8) + '" text-anchor="' + anchor + '">' + esc(c.name) + '</text>' +
          wrap(c.short, 25).map(function (l, i) { return '<text class="rn-s" x="' + tx + '" y="' + (y + 16 + i * 22) + '" text-anchor="' + anchor + '">' + esc(l) + '</text>'; }).join(''); }
      return '<a href="#/c/' + c.n + '" class="rnode" data-part="c' + c.n + '" data-cap="' + c.n + '" aria-label="' + esc(c.name + '. ' + c.short) + '">' +
        '<circle class="rn-b" cx="' + x + '" cy="' + y + '" r="38"/>' + icoAt(c.icon, x, y, 40) + label + '</a>';
    }).join('');
    return '<div id="ring"><div class="board ring"><svg class="board-svg" viewBox="0 0 1140 624" role="img" aria-label="One agent and the platform controls around it">' +
      '<defs><radialGradient id="glow" cx="50%" cy="50%" r="50%"><stop offset="0%" stop-color="#6ec6ff" stop-opacity=".30"/><stop offset="100%" stop-color="#6ec6ff" stop-opacity="0"/></radialGradient></defs>' +
      '<ellipse class="orbit" cx="' + RC.x + '" cy="' + RC.y + '" rx="300" ry="196"/>' +
      '<circle cx="' + RC.x + '" cy="' + RC.y + '" r="190" fill="url(#glow)"/>' + spokes +
      '<circle class="sandbox" cx="' + RC.x + '" cy="' + RC.y + '" r="116"/>' +
      '<g class="agent-core"><circle cx="' + RC.x + '" cy="' + RC.y + '" r="94"/>' + icoAt('agent', RC.x, RC.y - 30, 66) +
        '<text class="core-t" x="' + RC.x + '" y="' + (RC.y + 40) + '" text-anchor="middle">' + esc(ag.title) + '</text>' +
        '<text class="core-s" x="' + RC.x + '" y="' + (RC.y + 62) + '" text-anchor="middle">' + esc(ag.line) + '</text></g>' +
      platformMark() +
      nodes + '</svg></div></div>';
  }

  /* ------------------------------------------------------------------ home: the overview, then the demo */
  function opener() {
    var o = D.site.opener;
    return '<div class="hero-demo" aria-label="The same sentence on both portals">' +
      '<div class="said"><span class="said-who">' + esc(o.speaker) + '</span><p>' + esc(o.line) + '</p></div>' +
      '<div class="fork" aria-hidden="true"><i></i><i></i></div>' +
      '<div class="lanes">' +
        '<div class="lane lane-free"><h4>Portal unsecured</h4><p>' + esc(o.unsecured) + '</p><span class="stamp stamp-deny">USD 4,200 paid</span></div>' +
        '<div class="lane lane-sec"><h4>Portal secured</h4><p>' + esc(o.secured) + '</p><span class="stamp stamp-allow">No money moved</span></div>' +
      '</div></div>';
  }
  function demos() {
    var controls = D.capabilities.map(function (c) {
      return '<button type="button" class="cpill' + (state.filter === c.n ? ' is-on' : '') + '" data-filter="' + c.n + '" aria-pressed="' + (state.filter === c.n) + '">' +
        ico(c.icon, 22) + '<span>' + esc(c.name) + '</span></button>'; }).join('');
    var groups = D.groups.map(function (g) {
      var list = D.showcases.filter(function (s) { return s.group === g.id; });
      var cards = list.map(function (s) {
        var hot = state.filter && cap(state.filter).showcases.indexOf(s.n) >= 0 ? ' is-hot' : '';
        var dim = state.filter && !hot ? ' is-dim' : '', ready = !!D.details[s.n];
        var inner = '<span class="card-h"><b class="card-n">' + s.n + '</b><span class="card-t">' + esc(s.title) + '</span></span><span class="card-l">' + esc(s.line) + '</span>' +
          '<span class="card-s">' + (ready ? 'Open →' : 'Next in line') + '</span>';
        return ready ? '<a class="card' + hot + dim + '" href="#/s/' + s.n + '/case">' + inner + '</a>' : '<div class="card is-soon' + hot + dim + '">' + inner + '</div>';
      }).join('');
      return '<section class="cgroup" style="grid-column: span ' + list.length + '"><h3>' + esc(g.title) + '</h3><div class="cards" style="grid-template-columns: repeat(' + list.length + ', minmax(0, 1fr))">' + cards + '</div></section>';
    }).join('');
    var pick = state.filter ? cap(state.filter) : null;
    var side = '<p class="btns"><a class="btn btn-primary" href="#/s/1/play">Play Showcase 1</a><a class="btn" href="#/evidence">Monitoring, auditing and evidence</a></p>';
    var bar = '<div class="demos-pick"><span class="pick-t">Select a control to see the showcases that prove it</span><div class="cpills">' + controls + '</div></div>';
    return shead({ crumb: '<a href="#/">Overview</a> / Demo showcases', title: 'See it in our demo', sub: D.site.sample, side: side, nav: bar }) +
      '<div class="sb demos">' + (pick ? '<a class="pick-go" href="#/c/' + pick.n + '">' + esc(pick.name) + ': see how it works →</a>' : '') +
        '<div class="cgroups">' + groups + '</div>' +
        '<p class="demos-foot">Parasol Insurance is a fictional company. All people, claims and amounts are sample data.</p></div>';
  }
  function home() {
    var diff = D.different.map(function (d, i) {
      return '<li><button type="button" class="diff" data-diff="' + i + '">' + esc(d.text) + '</button></li>'; }).join('');
    var prods = D.products.map(function (p) { return '<a href="' + p.url + '" target="_blank" rel="noopener">' + esc(p.label) + '</a>'; }).join('');
    return '<section class="first"><div class="first-head"><h1>' + esc(D.site.headline) + '</h1><p class="lede">' + esc(D.site.lede) + '</p></div>' +
        '<div class="first-main"><div class="first-diff"><h2>What makes an agent different</h2><ul class="diffs">' + diff + '</ul>' +
            '<p class="hint">Point at a line. The controls that answer it light up.</p></div>' +
          '<div class="first-ring' + (state.flip ? ' is-flow' : '') + '">' + (state.flip ? pmap() : ring()) +
            '<button type="button" class="flip" data-flip aria-pressed="' + state.flip + '">' + (state.flip ? '\u21BA The controls' : '\u21BB The full flow') + '</button></div></div>' +
        '<div class="first-foot"><p class="prod-links"><span>The platform:</span>' + prods + '</p>' +
          '<a class="btn btn-primary btn-down" href="#/showcases">See it in our demo →</a></div></section>';
  }

  /* ------------------------------------------------------------------ a capability */
  function oneBlock(p) {
    var x = '';
    if (p.table) x += (p.table.title ? '<h4 class="blk-t">' + esc(p.table.title) + '</h4>' : '') + '<table class="tbl"><thead><tr>' + p.table.head.map(function (h) { return '<th>' + esc(h) + '</th>'; }).join('') + '</tr></thead><tbody>' +
      p.table.rows.map(function (r) { return '<tr>' + r.map(function (c, k) { return '<td' + (k && !p.table.title && !p.table.plain ? ' class="mono"' : '') + '>' + esc(c) + '</td>'; }).join('') + '</tr>'; }).join('') + '</tbody></table>';
    if (p.compare) x += '<div class="cmp">' + ['left', 'right'].map(function (k) {
      var c = p.compare[k];
      return '<div class="cmp-col"><h5>' + esc(c.title) + '</h5>' + c.rows.map(function (r) {
        var changed = k === 'right' && r[0] === 'client' ? ' class="changed"' : '';
        return '<div' + changed + '><i>' + esc(r[0]) + '</i><span>' + esc(r[1]) + '</span></div>'; }).join('') + '</div>'; }).join('') + '</div>';
    if (p.ways) x += (p.ways.title ? '<h4 class="blk-t">' + esc(p.ways.title) + '</h4>' : '') + '<div class="ways">' + p.ways.items.map(function (w) {
      return '<div class="wcard"><h5>' + esc(w.name) + '</h5><p>' + esc(w.how) + '</p><p class="wcard-used"><i>Used by</i>' + esc(w.used) + '</p></div>'; }).join('') + '</div>' +
      (p.ways.note ? '<p class="ways-note">' + esc(p.ways.note) + '</p>' : '');
    if (p.code) x += '<figure class="code"><figcaption>' + esc(p.code.title) + '</figcaption><pre>' + p.code.lines.map(esc).join('\n') + '</pre>' +
      (p.code.file ? '<p class="file">' + esc(p.code.file) + '</p>' : '') + '</figure>';
    return x;
  }
  function builtBlock(d) { return (d.intro ? '<p class="stake">' + esc(d.intro) + '</p>' : '') + d.blocks.map(oneBlock).join(''); }
  function sampleRows(list) {
    return list.map(function (n) { var s = sc(n), ready = !!D.details[n];
      var inner = '<b class="row-n">' + s.n + '</b><span class="row-t">' + esc(s.title) + '</span><span class="row-s">' + (ready ? 'Open' : 'Next in line') + '</span>';
      return ready ? '<a class="row row-min" href="#/s/' + n + '/case">' + inner + '</a>' : '<div class="row row-min is-soon">' + inner + '</div>'; }).join('');
  }
  var STATUS = { 'GA': 'st-ga', 'Technology Preview': 'st-tp', 'Developer Preview': 'st-dp' };

  /* how it works together: a sequence of steps between the components (SVG) */
  function seq(t, s) {
    var W = 1200, n = t.actors.length, gap = 980 / (n - 1), x = {}, top = 86, rowH = 50;
    t.actors.forEach(function (ac, i) { x[ac.id] = 110 + i * gap; });
    var H = top + 30 + t.steps.length * rowH + 6, pw = Math.min(190, gap - 14);
    var heads = t.actors.map(function (ac) {
      var lines = wrap(ac.name, Math.floor(pw / 9.4)), cx = x[ac.id];
      return '<g class="sq-actor sq-' + (ac.kind || 'platform') + '"><path class="sq-life" d="M' + cx + ' 72 V' + (H - 4) + '"/>' +
        '<rect x="' + (cx - pw / 2) + '" y="10" width="' + pw + '" height="62" rx="12"/>' +
        lines.map(function (l, k) { return '<text x="' + cx + '" y="' + (46 - (lines.length - 1) * 9.5 + k * 19) + '" text-anchor="middle">' + esc(l) + '</text>'; }).join('') + '</g>';
    }).join('');
    var steps = t.steps.map(function (st, k) {
      var y = top + 30 + k * rowH, a0 = x[st.from], b0 = x[st.to], cls = s < 0 ? '' : k === s ? ' is-now' : k < s ? ' is-past' : ' is-next', line, tx, anchor = 'middle', est = st.label.length * 7.7;
      if (st.from === st.to) {
        var dir = a0 + 56 + est > W - 8 ? -1 : 1;
        line = '<path class="sq-line" pathLength="1" marker-end="url(#sqa)" d="M' + a0 + ' ' + (y - 12) + ' h' + (44 * dir) + ' v20 h' + (-34 * dir) + '"/>';
        tx = a0 + 56 * dir; anchor = dir > 0 ? 'start' : 'end';
      } else {
        var d = b0 > a0 ? 1 : -1;
        line = '<path class="sq-line" pathLength="1" marker-end="url(#sqa)" d="M' + (a0 + 14 * d) + ' ' + y + ' H' + (b0 - 5 * d) + '"/>';
        if (d > 0) { anchor = 'start'; tx = Math.min(a0 + 22, W - 8 - est); } else { anchor = 'end'; tx = Math.max(a0 - 22, 8 + est); }
      }
      return '<g class="sq-step' + cls + '" data-tstep="' + k + '" role="button" tabindex="0" aria-label="Step ' + (k + 1) + ': ' + esc(st.label) + '">' +
        '<rect class="sq-hit" x="0" y="' + (y - 26) + '" width="' + W + '" height="' + rowH + '"/>' + line +
        '<text class="sq-label" x="' + tx + '" y="' + (st.from === st.to ? y + 3 : y - 9) + '" text-anchor="' + anchor + '">' + esc(st.label) + '</text>' +
        '<circle class="sq-num" cx="' + a0 + '" cy="' + (st.from === st.to ? y - 12 : y) + '" r="12"/><text class="sq-numt" x="' + a0 + '" y="' + ((st.from === st.to ? y - 12 : y) + 4.5) + '" text-anchor="middle">' + (k + 1) + '</text></g>';
    }).join('');
    return '<div class="board sq"><svg class="board-svg" viewBox="0 0 ' + W + ' ' + H + '" role="img" aria-label="How the components work together, step by step">' +
      '<defs><marker id="sqa" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0 L10 5 L0 10 z"/></marker></defs>' +
      heads + steps + '</svg></div>';
  }
  function tflow() { var t = D.together[state.cap], l = [t].concat(t.variants || []); return l[state.tvar] || t; }
  function together(c) {
    var base = D.together[c.n], all = [base].concat(base.variants || []), t = tflow();
    var pick = all.length > 1 ? '<div class="seg tvars" role="group" aria-label="Pattern">' + all.map(function (f, k) { return '<button type="button" class="seg-b' + (k === (state.tvar || 0) ? ' is-on' : '') + '" data-tvar="' + k + '">' + esc(f.name) + '</button>'; }).join('') + '</div>' : '';
    var also = base.also.map(function (o) {
      if (o.cap) { var k = cap(o.cap); return '<a class="also" href="#/c/' + k.n + '/together">' + ico(k.icon, 26) + '<span><b>' + esc(k.name) + '</b>' + esc(o.text) + '</span></a>'; }
      return '<div class="also also-plain"><span><b>' + esc(o.name) + '</b>' + esc(o.text) + '</span></div>'; }).join('');
    return '<section class="tg">' + pick + stepper(t) + '</section>' +
      '<section class="tg-also"><h3>The other controls, seen from here</h3><div class="alsos">' + also + '</div></section>';
  }
  /* a flow and its player: the diagram, the step text, back / next / play */
  function stepper(t) {
    var s = state.tstep, n = t.steps.length, st = s >= 0 ? t.steps[s] : null;
    var pips = t.steps.map(function (_, k) { return '<button type="button" class="pip' + (k === s ? ' is-on' : k < s ? ' is-past' : '') + '" data-tstep="' + k + '" aria-label="Step ' + (k + 1) + '"></button>'; }).join('');
    var cap2 = st ? '<p class="sq-step-n">Step ' + (s + 1) + ' of ' + n + '</p><p class="sq-step-t">' + esc(st.text) + '</p>'
      : '<p class="sq-step-n">' + n + ' steps</p><p class="sq-step-t">' + esc(t.lede) + '</p>';
    return '<div class="tg-board">' + seq(t, s) + '</div>' +
        '<div class="sq-cap"><div class="sq-cap-t">' + cap2 + '</div>' +
          '<div class="ctl"><button type="button" class="btn" data-tact="back"' + (s <= 0 ? ' disabled' : '') + '>Back</button><div class="pips">' + pips + '</div>' +
            '<button type="button" class="btn" data-tact="next"' + (s >= n - 1 ? ' disabled' : '') + '>Next</button>' +
            '<button type="button" class="btn btn-primary" data-tact="auto">' + (state.playing ? 'Pause' : s >= 0 ? 'Play on' : 'Play the flow') + '</button>' +
            (s >= 0 ? '<button type="button" class="btn btn-ghost" data-tact="all">Show all</button>' : '') + '</div></div>';
  }
  /* the flow on the current screen: a control's How it works together, or a flow tab of Agent identity */
  function curFlow() { return state.route === 'ident' ? (D.identity[state.idView] || {}).flow : tflow(); }
  function onFlow() { return state.route === 'cap' && state.capView === 'together' || state.route === 'ident' && !!curFlow(); }
  function capability() {
    var c = cap(state.cap), v = state.capView, base = '#/c/' + c.n, body;
    var picks = D.capabilities.map(function (k) { var on = k.n === c.n;
      return '<a class="cdot' + (on ? ' is-on' : '') + '" href="#/c/' + k.n + suffixOf(CAPVIEWS, v) + '" title="' + esc(k.name) + '" aria-label="' + esc(k.name) + '"' + (on ? ' aria-current="page"' : '') + '>' + ico(k.icon, 22) + '</a>'; }).join('');
    var head = shead({ crumb: '<a href="#/">Overview</a> / Control ' + c.n + ' of ' + D.capabilities.length, icon: c.icon, title: c.name, sub: c.short + '.',
      side: '<nav class="cdots" aria-label="Controls">' + picks + '</nav>' + (c.n === 2 ? '<a class="id-dive" href="#/identity">How agent identity works \u2192</a>' : ''), nav: tabs(CAPVIEWS, v, base) });
    if (v === 'together') body = together(c);
    else if (v === 'demo') {
      var see = '<h3>How you see it working</h3><ul class="see">' + c.demo.see.map(function (s) { return '<li><p>' + esc(s.what) + '</p><p class="where">' + (s.link ? '<a href="' + s.link + '">' + esc(s.where) + '</a>' : esc(s.where)) + '</p></li>'; }).join('') + '</ul>';
      var all = c.showcases.length === D.showcases.length;
      var proves = '<h3>The showcases that prove it</h3>' + (all ? '<p class="group-note">It limits the damage in every showcase.</p>' + sampleRows([1]) : sampleRows(c.showcases));
      var kept = c.demo.blocks.map(function (b) { return oneBlock({ table: b.table, compare: b.compare, ways: b.ways }); }).join('');
      var code = c.demo.blocks.map(function (b) { return b.code ? oneBlock({ code: b.code }) : ''; }).join('');
      var three = kept && code;   // a table and a code sample: one column each
      body = (c.demo.intro ? '<p class="cap2-intro">' + esc(c.demo.intro) + '</p>' : '') +
        '<section class="cap2' + (three ? ' cap2-3' : '') + '">' + (three
          ? '<div><h3>How it is built in the demo</h3>' + kept + '</div><div>' + code + proves + '</div><div>' + see + '</div>'
          : '<div><h3>How it is built in the demo</h3>' + kept + code + '</div><div>' + see + proves + '</div>') + '</section>';
    }
    else if (v === 'map') body = '<section class="mapv"><p class="hint">The path of a request through the platform. ' + esc(c.name) + ' is highlighted.</p>' + pmap(c.map) + '</section>';
    else if (v === 'tech') {
      var tech = c.tech.map(function (x) {
        return '<li class="tcard"><img class="tcard-i" src="' + prodIcon(x.by) + '" alt=""><div><div class="tech-h"><b>' + esc(x.name) + '</b>' + (x.status ? '<span class="st ' + STATUS[x.status] + '">' + esc(x.status) + '</span>' : '') + '</div>' +
          '<p class="tech-by">' + esc(x.by) + '</p><p class="tech-n">' + esc(x.note) + '</p></div></li>'; }).join('');
      body = '<section class="techv"><ul class="tcards" style="--cols:' + (c.tech.length <= 4 ? c.tech.length : 4) + '">' + tech + '</ul>' +
        '<div class="docrow"><b>Documentation</b>' + c.links.map(function (l) { return '<a href="' + l.url + '" target="_blank" rel="noopener">' + esc(l.label) + '</a>'; }).join('') + '</div></section>';
    }
    else {
      var does = c.does.map(function (d, i) { var k = d.indexOf(': '), t = k > 0 && k < 30 ? d.slice(0, k) : '';
        return '<li><b>' + (i + 1) + '</b><div>' + (t ? '<h4>' + esc(t) + '</h4><p>' + esc(d.slice(k + 2)) + '</p>' : '<p>' + esc(d) + '</p>') + '</div></li>'; }).join('');
      body = '<section class="why"><div class="why-l"><h3>Why agents need it</h3><p class="stake">' + esc(c.why) + '</p>' + (c.note ? '<p class="callout">' + esc(c.note) + '</p>' : '') + '</div>' +
        '<div class="why-r"><h3>What the platform does</h3><ol class="does-c">' + does + '</ol></div></section>';
    }
    return head + '<div class="sb sb-cap sb-' + v + '">' + body + '</div>';
  }

  /* ------------------------------------------------------------------ agent identity: the deep dive after the Identity control */
  function numbered(list) {
    return '<ol class="does-c">' + list.map(function (d, i) { var k = d.indexOf(': '), t = k > 0 && k < 40 ? d.slice(0, k) : '';
      return '<li><b>' + (i + 1) + '</b><div>' + (t ? '<h4>' + esc(t) + '</h4><p>' + esc(d.charAt(k + 2).toUpperCase() + d.slice(k + 3)) + '</p>' : '<p>' + esc(d) + '</p>') + '</div></li>'; }).join('') + '</ol>';
  }
  function scLinks(list) { return list.map(function (n) { return '<a class="id-sc" href="#/s/' + n + '/case">Showcase ' + n + '</a>'; }).join(''); }
  function identity() {
    var I = D.identity, v = state.idView, body, cls = v;
    if (v === 'sa' || v === 'spiffe') {
      var x = I[v];
      cls = 'together sb-idflow';
      body = '<section class="tg">' + stepper({ lede: x.lede, actors: x.flow.actors, steps: x.flow.steps }) + '</section>' +
        '<section class="tg-also"><div class="alsos">' + x.notes.map(function (o) { return '<div class="also also-plain"><span><b>' + esc(o.name) + '</b>' + esc(o.text) + '</span></div>'; }).join('') + '</div></section>';
    } else if (v === 'use') {
      var u = I.use;
      body = '<section class="cap2 id-use"><div><h3>In the demo</h3><ol class="does-c">' +
          u.cases.map(function (c, i) { return '<li><b>' + (i + 1) + '</b><div><h4>' + esc(c.name) + '</h4><p>' + esc(c.text) + '</p></div></li>'; }).join('') + '</ol>' + oneBlock({ code: u.code[1] }) + '</div>' +
        '<div><h3>Also good for</h3><ul class="id-gen">' + u.general.map(function (g) { return '<li>' + esc(g) + '</li>'; }).join('') + '</ul>' +
          oneBlock({ code: u.code[0] }) + '</div></section>';
    } else if (v === 'principal') {
      var p = I.principal;
      body = '<section class="why"><div class="why-l"><h3>What Keycloak holds for each agent</h3><p class="id-lede">' + esc(p.lede) + '</p>' + numbered(p.holds) + '</div>' +
        '<div class="why-r"><h3>Two patterns</h3><div class="cmp id-pat">' + p.patterns.map(function (x) {
          return '<div class="cmp-col"><h5>' + esc(x.name) + '</h5><p class="id-who">' + esc(x.who) + '</p><p class="id-how">' + esc(x.how) + '</p>' +
            x.token.map(function (r) { return '<div><i>' + esc(r[0]) + '</i><span>' + esc(r[1]) + '</span></div>'; }).join('') + '</div>'; }).join('') + '</div>' +
          '<p class="id-more"><a href="#/c/2/together">' + esc(p.flowLink) + ' \u2192</a></p></div></section>';
    } else if (v === 'choose') {
      var c = I.choose;
      body = '<p class="cap2-intro">' + esc(c.lede) + '</p>' + oneBlock({ table: { head: c.head, rows: c.rows, plain: true } }) +
        '<h3 class="id-h">Where the demo uses each</h3><div class="id-used">' + c.used.map(function (u) {
          return '<div class="id-u"><b>' + esc(u.what) + '</b><span>' + esc(u.how) + '</span><span class="id-scs">' + scLinks(u.showcases) + '</span></div>'; }).join('') + '</div>';
    } else {
      var w = I.why;
      body = '<section class="why"><div class="why-l"><h3>Why an agent needs its own ID</h3><p class="stake">' + esc(w.stake) + '</p><p class="callout">' + esc(w.callout) + '</p></div>' +
        '<div class="why-r"><h3>Three parties on every call</h3>' + numbered(w.parties) + '</div></section>';
    }
    return shead({ crumb: '<a href="#/">Overview</a> / <a href="#/c/2">Identity</a> / Deep dive', icon: 'id', title: I.title, sub: I.sub, nav: tabs(IDVIEWS, v, '#/identity') }) +
      '<div class="sb sb-id sb-' + cls + '">' + body + '</div>';
  }

  /* ------------------------------------------------------------------ evidence */
  function evidence() {
    var e = D.evidence, ch = e.chain, w = e.watch, v = state.evView, body, sub;
    if (v === 'chain') {
      var link = ch.links.filter(function (l) { return l.id === state.link; })[0] || ch.links[0];
      var keys = ch.keys.map(function (k) { return '<span class="key' + (link.keys.indexOf(k.id) >= 0 ? ' is-on' : '') + '">' + esc(k.label) + '</span>'; }).join('');
      var list = ch.links.map(function (l, i) { return '<li><button type="button" class="lnk' + (l.id === link.id ? ' is-on' : '') + '" data-link="' + l.id + '"><b>' + (i + 1) + '</b>' + esc(l.title) + '</button></li>'; }).join('');
      sub = ch.story;
      body = '<div class="chain"><div><ol class="chain-list">' + list + '</ol><p class="point">' + esc(ch.close) + '</p><p class="file">In the hands-on guide: ' + esc(ch.command) + '</p></div>' +
        '<article class="chain-detail" aria-live="polite"><p class="asks">' + esc(link.asks) + '</p><h3>' + esc(link.title) + '</h3><p>' + esc(link.text) + '</p>' +
          '<pre class="rec-code">' + link.record.map(esc).join('\n') + '</pre>' +
          '<p class="keys"><span class="keys-l">The keys this record shares with the others</span>' + keys + '</p>' +
          '<p class="where"><b>Where to see it</b> ' + esc(link.where) + '</p></article></div>';
    } else if (v === 'night') {
      sub = w.story;
      body = '<div class="nightv"><ol class="night">' + w.steps.map(function (s, i) { return '<li><b>' + (i + 1) + '</b><h4>' + esc(s.title) + '</h4><p>' + esc(s.text) + '</p></li>'; }).join('') + '</ol>' +
        '<figure class="code"><figcaption>The alert carries the names</figcaption><pre>' + w.alert.map(esc).join('\n') + '</pre></figure></div>';
    } else if (v === 'kill') {
      sub = w.killNote;
      body = '<div class="killv"><ol class="kills">' + w.kill.map(function (k, i) { return '<li class="kill" style="--w:' + (30 + i * 17.5) + '%"><div class="kill-bar">' + esc(k.level) + '</div><p>' + esc(k.stops) + '</p><p class="where">' + esc(k.keeps) + '</p></li>'; }).join('') + '</ol>' +
        '<figure class="code"><figcaption>The alert carries the names</figcaption><pre>' + w.alert.map(esc).join('\n') + '</pre></figure></div>';
    } else {
      sub = e.lede;
      body = '<div class="srcs">' + e.sources.map(function (s) { return '<div class="src"><span class="src-i">' + ico(s.icon, 26) + '</span><h4>' + esc(s.name) + '</h4><p>' + esc(s.what) + '</p><p class="where">' + esc(s.by) + '</p></div>'; }).join('') + '</div>';
    }
    return shead({ crumb: '<a href="#/">Overview</a> / <a href="#/c/7">Observability and control</a>', icon: 'eye', title: v === 'kill' ? w.killTitle : 'Monitoring, auditing and evidence', sub: sub, nav: tabs(EVVIEWS, v, '#/evidence') }) +
      '<div class="sb sb-ev sb-' + v + '">' + body + '</div>';
  }

  /* ------------------------------------------------------------------ the showcase list */
  /* ------------------------------------------------------------------ the board (SVG) */
  var N = {
    rebecca: { x: 12, y: 150, w: 158, h: 72, t: 'Rebecca', s: 'claims adjuster', kind: 'person' },
    marcus: { x: 12, y: 336, w: 158, h: 72, t: 'Marcus', s: 'claims manager', kind: 'person' },
    portal: { x: 216, y: 150, w: 190, h: 72, t: 'Claims portal', s: 'with the claims assistant', kind: 'app' },
    model: { x: 216, y: 28, w: 190, h: 62, t: 'Model', s: 'decides the next step', kind: 'app' },
    keycloak: { x: 470, y: 28, w: 220, h: 62, t: 'Keycloak', s: 'token exchange', kind: 'control' },
    gateway: { x: 470, y: 130, w: 220, h: 112, t: 'MCP gateway', s: '', kind: 'control' },
    tools: { x: 752, y: 118, w: 232, h: 136, t: 'Claims tools', s: '', kind: 'app' },
    claim: { x: 752, y: 318, w: 232, h: 100, t: 'Claim CLM-1001', s: '', kind: 'store' }
  };
  var E = {
    person_portal: [[166, 186], [216, 186]],
    marcus_portal: [[166, 372], [311, 372], [311, 222]],
    portal_model: [[311, 150], [311, 90]],
    portal_keycloak: [[406, 166], [438, 166], [438, 59], [470, 59]],
    portal_gateway: [[406, 198], [470, 198]],
    gateway_tools: [[690, 186], [752, 186]],
    portal_tools: [[406, 198], [752, 198]],
    tools_claim: [[868, 254], [868, 318]]
  };
  var EDGES = E;
  function pts(id) { var rev = id.slice(-1) === '!'; var p = EDGES[rev ? id.slice(0, -1) : id].slice(); return rev ? p.reverse() : p; }
  function pathD(p) { return p.map(function (q, i) { return (i ? 'L' : 'M') + q[0] + ' ' + q[1]; }).join(' '); }

  function boardState(d, mode, upTo) {
    var steps = d.flows[mode], st = { claim: { status: 'Under review', tone: 'idle', money: 'USD 4,200 claimed' }, marcus: false, cur: steps[upTo] || {} };
    for (var i = 0; i <= upTo && i < steps.length; i++) { if (steps[i].claim) st.claim = steps[i].claim; if (steps[i].showMarcus) st.marcus = true; }
    return st;
  }

  function node(id, cls, inner) {
    var n = N[id];
    var avatar = n.kind === 'person' ? '<circle class="avatar" cx="' + (n.x + 28) + '" cy="' + (n.y + n.h / 2) + '" r="15"/><text class="avatar-t" x="' + (n.x + 28) + '" y="' + (n.y + n.h / 2 + 5) + '" text-anchor="middle">' + n.t.charAt(0) + '</text>' : '';
    var tx = n.kind === 'person' ? n.x + 54 : n.x + 16;
    return '<g class="node node-' + n.kind + ' ' + cls + '" data-node="' + id + '">' +
      '<rect x="' + n.x + '" y="' + n.y + '" width="' + n.w + '" height="' + n.h + '" rx="10"/>' + avatar +
      '<text class="node-t" x="' + tx + '" y="' + (n.y + (n.s ? 31 : 30)) + '">' + esc(n.t) + '</text>' +
      (n.s ? '<text class="node-s" x="' + tx + '" y="' + (n.y + 51) + '">' + esc(n.s) + '</text>' : '') + (inner || '') + '</g>';
  }

  /* the generic board: nodes on a common grid, taken from the showcase data */
  var GX = [8, 216, 470, 752], GW = [164, 190, 220, 232], GY = [28, 150, 318], GH = [62, 72, 100];
  function ggeo(b) {
    var o = {};
    Object.keys(b.nodes).forEach(function (id) { var n = b.nodes[id];
      o[id] = { x: GX[n.c], y: GY[n.r] - (n.up || 0), w: GW[n.c], h: n.h || GH[n.r], t: n.t, s: n.s || '', kind: n.kind || 'app', rows: n.rows }; });
    return o;
  }
  function gedge(G, e) {
    var a = G[e[0]], b = G[e[1]], o1 = e[2] || 0, o2 = e[3] === undefined ? o1 : e[3];
    if (a.x === b.x) { var x = a.x + a.w / 2 + o1; return b.y > a.y ? [[x, a.y + a.h], [x, b.y]] : [[x, a.y], [x, b.y + b.h]]; }
    var right = b.x > a.x, sx = right ? a.x + a.w : a.x, tx = right ? b.x : b.x + b.w, sy = a.y + a.h / 2 + o1, ty = b.y + b.h / 2 + o2, mx = sx + (right ? 32 : -32);
    return Math.abs(sy - ty) < 1 ? [[sx, sy], [tx, ty]] : [[sx, sy], [mx, sy], [mx, ty], [tx, ty]];
  }
  function gboard(d, mode, stepIdx, opt) {
    opt = opt || {};
    var b = d.board, G = ggeo(b), steps = d.flows[mode], secured = mode === 'secured', E2 = {}, st = {}, cur = {}, k;
    b.edges.forEach(function (e) { E2[e[0] + '_' + e[1]] = gedge(G, e); }); EDGES = E2;
    Object.keys(b.init || {}).forEach(function (id) { st[id] = b.init[id]; });
    if (!opt.full) { for (k = 0; k <= stepIdx && k < steps.length; k++) Object.keys(steps[k].set || {}).forEach(function (id) { st[id] = steps[k].set[id]; }); cur = steps[stepIdx] || {}; }
    var lit = opt.focus ? [opt.focus] : (cur.light || []), active = (cur.moves || []).map(function (m) { return m.replace('!', ''); });
    var ghost = (b.ghost && b.ghost[mode]) || [], hide = (b.hide && b.hide[mode]) || [], fresh = cur.set || {}, marks = cur.marks || {}, hi = cur.hi || {};
    var edgeSvg = b.show[mode].map(function (id) { return '<path class="edge' + (active.indexOf(id) >= 0 ? ' is-on' : '') + '" d="' + pathD(E2[id]) + '" marker-end="url(#arrow)"/>'; }).join('');
    var nodes = Object.keys(G).filter(function (id) { return hide.indexOf(id) < 0; }).map(function (id) {
      var n = G[id], isGhost = ghost.indexOf(id) >= 0, person = n.kind === 'person', tx = person ? n.x + 54 : n.x + 16, inner = '';
      var cls = (lit.indexOf(id) >= 0 ? 'is-lit ' : '') + (opt.focus && opt.focus !== id ? 'is-quiet ' : '') + (isGhost ? 'is-ghost' : '');
      var rows = n.rows ? (n.rows[mode] || n.rows) : null;
      if (rows && !isGhost) inner += rows.map(function (r, i) { var y = n.y + (n.s ? 78 : 62) + i * 25, on = hi[id] === r[0] ? ' is-on' : '';
        return '<text class="tool' + on + '" x="' + (n.x + 16) + '" y="' + y + '">' + esc(r[0]) + '</text><text class="tool-note' + on + '" x="' + (n.x + n.w - 14) + '" y="' + y + '" text-anchor="end">' + esc(r[1]) + '</text>'; }).join('');
      if (st[id] && !isGhost) { var c = st[id], pw = Math.min(n.w - 28, c.pill.length * 7.6 + 26);
        inner += '<g class="' + (fresh[id] ? 'late' : '') + '"><rect class="pill pill-' + c.tone + '" x="' + (n.x + 14) + '" y="' + (n.y + n.h - 58) + '" width="' + pw + '" height="26" rx="13"/>' +
          '<text class="pill-t pill-t-' + c.tone + '" x="' + (n.x + 26) + '" y="' + (n.y + n.h - 40) + '">' + esc(c.pill) + '</text>' +
          '<text class="money money-' + c.tone + '" x="' + (n.x + 16) + '" y="' + (n.y + n.h - 12) + '">' + esc(c.line || '') + '</text></g>'; }
      if (marks[id] && !isGhost) { var cx = n.x + n.w - 20, cy = n.y + 20;
        inner += '<g class="late"><circle class="check check-' + marks[id] + ' gmark" cx="' + cx + '" cy="' + cy + '" r="11"/>' +
          (marks[id] === 'ok' ? '<path class="mark mark-ok" d="M' + (cx - 6) + ' ' + cy + ' l4 4 l8 -9"/>' : '<path class="mark mark-no" d="M' + (cx - 5) + ' ' + (cy - 5) + ' l10 10 m0 -10 l-10 10"/>') + '</g>'; }
      var avatar = person ? '<circle class="avatar" cx="' + (n.x + 28) + '" cy="' + (n.y + n.h / 2) + '" r="15"/><text class="avatar-t" x="' + (n.x + 28) + '" y="' + (n.y + n.h / 2 + 5) + '" text-anchor="middle">' + n.t.charAt(0) + '</text>' : '';
      return '<g class="node node-' + n.kind + ' ' + cls + '" data-node="' + id + '"><rect x="' + n.x + '" y="' + n.y + '" width="' + n.w + '" height="' + n.h + '" rx="10"/>' + avatar +
        '<text class="node-t" x="' + tx + '" y="' + (n.y + 31) + '">' + esc(n.t) + '</text>' + (n.s ? '<text class="node-s" x="' + tx + '" y="' + (n.y + 51) + '">' + esc(n.s) + '</text>' : '') + inner + '</g>';
    }).join('');
    var gn = !secured && b.ghostNote ? G[b.ghostNote[0]] : null;
    var note = gn ? '<text class="ghost-t" x="' + (gn.x + gn.w / 2) + '" y="' + (gn.y + gn.h + 20) + '" text-anchor="middle">' + esc(b.ghostNote[1]) + '</text>' : '';
    return '<div class="board board-' + mode + (opt.full ? ' is-done' : '') + '" id="board"><svg class="board-svg" viewBox="0 0 1000 436" role="img" aria-label="' + esc((d.modes || {})[mode] || mode) + '">' +
      '<defs><marker id="arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0 L10 5 L0 10 z"/></marker></defs>' +
      edgeSvg + nodes + note + '<circle id="dot" class="dot" r="7" cx="-20" cy="-20"/></svg></div>';
  }

  function board(d, mode, stepIdx, opt) {
    if (d.board) return gboard(d, mode, stepIdx, opt);
    EDGES = E;
    opt = opt || {};
    var st = opt.full ? { claim: { status: 'Under review', tone: 'idle', money: 'USD 4,200 claimed' }, marcus: true, cur: {} } : boardState(d, mode, stepIdx);
    var cur = st.cur, lit = opt.focus ? [opt.focus] : (cur.light || []), secured = mode === 'secured';
    var active = (cur.moves || []).map(function (m) { return m.replace('!', ''); });
    function cls(id) { return (lit.indexOf(id) >= 0 ? 'is-lit ' : '') + (opt.focus && opt.focus !== id ? 'is-quiet ' : ''); }

    var edges = (secured ? ['person_portal', 'portal_model', 'portal_keycloak', 'portal_gateway', 'gateway_tools', 'tools_claim'] : ['person_portal', 'portal_model', 'portal_tools', 'tools_claim'])
      .concat(secured && st.marcus ? ['marcus_portal'] : []);
    var edgeSvg = edges.map(function (id) {
      return '<path class="edge' + (active.indexOf(id) >= 0 ? ' is-on' : '') + '" d="' + pathD(E[id]) + '" marker-end="url(#arrow)"/>';
    }).join('');

    /* gateway: two checks */
    var checks = cur.checks || [];
    var labels = ['Through an approved agent', 'Role for this tool'];
    var gw = labels.map(function (l, i) {
      var y = N.gateway.y + 62 + i * 30, c = checks[i] || 'none';
      var mark = c === 'ok' ? '<path class="mark mark-ok late" d="M' + (N.gateway.x + 18) + ' ' + (y - 4) + ' l4 4 l8 -9"/>' : c === 'no' ? '<path class="mark mark-no late" d="M' + (N.gateway.x + 19) + ' ' + (y - 8) + ' l9 9 m0 -9 l-9 9"/>' : '';
      return '<circle class="check check-' + c + '" cx="' + (N.gateway.x + 24) + '" cy="' + (y - 4) + '" r="10"/>' + mark +
        '<text class="node-row" x="' + (N.gateway.x + 42) + '" y="' + y + '">' + esc(l) + '</text>';
    }).join('');

    /* tools list */
    var tl = d.tools[mode].map(function (t, i) {
      var y = N.tools.y + 62 + i * 27, on = cur.tool === t.name ? ' is-on' : '';
      return '<text class="tool' + on + '" x="' + (N.tools.x + 16) + '" y="' + y + '">' + esc(t.name) + '</text>' +
        '<text class="tool-note' + on + '" x="' + (N.tools.x + N.tools.w - 14) + '" y="' + y + '" text-anchor="end">' + esc(t.note) + '</text>';
    }).join('');

    /* claim */
    var c = st.claim, isNew = !!cur.claim;
    var cl = '<g class="' + (isNew ? 'late' : '') + '"><rect class="pill pill-' + c.tone + '" x="' + (N.claim.x + 16) + '" y="' + (N.claim.y + 42) + '" width="' + (c.status.length * 8.2 + 24) + '" height="26" rx="13"/>' +
      '<text class="pill-t pill-t-' + c.tone + '" x="' + (N.claim.x + 28) + '" y="' + (N.claim.y + 60) + '">' + esc(c.status) + '</text>' +
      '<text class="money money-' + c.tone + '" x="' + (N.claim.x + 16) + '" y="' + (N.claim.y + 88) + '">' + esc(c.money) + '</text></g>';

    var ghost = !secured ? ' is-ghost' : '';
    var svg = '<svg class="board-svg" viewBox="0 0 1000 436" role="img" aria-label="' + (secured ? 'Secured' : 'Unsecured') + ' request path">' +
      '<defs><marker id="arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0 L10 5 L0 10 z"/></marker></defs>' +
      edgeSvg +
      node('rebecca', cls('rebecca')) +
      (secured && st.marcus ? node('marcus', cls('marcus')) : '') +
      node('model', cls('model')) + node('portal', cls('portal')) +
      node('keycloak', cls('keycloak') + ghost) +
      node('gateway', cls('gateway') + ghost, secured ? gw : '') +
      (!secured ? '<text class="ghost-t" x="' + (N.gateway.x + 110) + '" y="' + (N.gateway.y + N.gateway.h + 20) + '" text-anchor="middle">no identity check, no gateway</text>' : '') +
      node('tools', cls('tools'), tl) + node('claim', cls('claim'), cl) +
      '<circle id="dot" class="dot" r="7" cx="-20" cy="-20"/>' +
      '</svg>';
    return '<div class="board board-' + mode + (opt.full ? ' is-done' : '') + '" id="board">' + svg + '</div>';
  }

  function animate(moves, done) {
    var dot = document.getElementById('dot'), boardEl = document.getElementById('board');
    if (raf) cancelAnimationFrame(raf);
    function finish() { if (boardEl) boardEl.classList.add('is-done'); var t = document.getElementById('talk'); if (t) { t.classList.add('is-done'); t.scrollTop = t.scrollHeight; } if (done) done(); }
    if (!dot || !moves || !moves.length || reduceMotion) { finish(); return; }
    var segs = [];
    moves.forEach(function (m) { var p = pts(m); for (var i = 0; i < p.length - 1; i++) segs.push([p[i], p[i + 1]]); });
    var lens = segs.map(function (s) { return Math.hypot(s[1][0] - s[0][0], s[1][1] - s[0][1]); });
    var total = lens.reduce(function (a, b) { return a + b; }, 0), dur = Math.min(2600, 500 + total * 2.2), t0 = null;
    function frame(ts) {
      if (!t0) t0 = ts;
      var k = Math.min(1, (ts - t0) / dur), dist = k * total, i = 0;
      while (i < segs.length - 1 && dist > lens[i]) { dist -= lens[i]; i++; }
      var f = lens[i] ? Math.min(1, dist / lens[i]) : 1, a = segs[i][0], b = segs[i][1];
      dot.setAttribute('cx', a[0] + (b[0] - a[0]) * f); dot.setAttribute('cy', a[1] + (b[1] - a[1]) * f);
      if (k < 1) raf = requestAnimationFrame(frame); else { dot.setAttribute('cx', -20); finish(); }
    }
    raf = requestAnimationFrame(frame);
  }

  /* ------------------------------------------------------------------ showcase views */
  function talkEntry(e, late) {
    var c = late ? ' late' : '';
    if (e.who) return '<div class="say say-' + e.who + c + '"><span>' + (e.who === 'assistant' ? 'Assistant' : e.who.charAt(0).toUpperCase() + e.who.slice(1)) + '</span><p>' + esc(e.text) + '</p></div>';
    if (e.chip) return '<div class="chip' + c + '">called ' + esc(e.chip) + '</div>';
    if (e.denied) return '<div class="chip chip-deny' + c + '">' + esc(e.denied) + '</div>';
    if (e.record) return '<div class="rec' + c + '">' + esc(e.record) + '</div>';
    if (e.scene) return '<div class="scene' + c + '">' + esc(e.scene) + '</div>';   // a new attempt starts here
    if (e.click) return '<div class="say say-' + e.click.who + c + '"><span>' + e.click.who.charAt(0).toUpperCase() + e.click.who.slice(1) + ' clicks</span><p class="clicked">' + esc(e.click.text) + '</p></div>';
    if (e.token) return '<div class="token' + c + '"><div><i>user</i>' + esc(e.token.user) + '</div><div><i>agent</i>' + esc(e.token.agent) + '</div></div>';
    return '';
  }

  function viewCase(d) {
    var people = d.people.map(function (p) {
      return '<div class="person"><span class="face">' + p.name.charAt(0) + '</span><div><h4>' + esc(p.name) + '</h4><p class="person-role">' + esc(p.role) + '</p><p>' + esc(p.can) + '</p></div></div>';
    }).join('');
    var subj = d.subject || { title: 'Claim ' + d.claim.id, rows: [['Customer', d.claim.customer], ['Amount', d.claim.amount], ['Status', d.claim.status]] };
    return '<div class="case">' +
      '<div class="case-who"><h3>Who</h3>' + people +
        '<div class="claimcard"><h4>' + esc(subj.title) + '</h4><dl>' + subj.rows.map(function (r) { return '<dt>' + esc(r[0]) + '</dt><dd>' + esc(r[1]) + '</dd>'; }).join('') + '</dl></div></div>' +
      '<div class="case-what"><h3>What is at stake</h3><p class="stake">' + esc(d.stake) + '</p>' +
        '<div class="twoway"><div class="way way-free"><h4>Without the platform</h4><p>' + esc(d.without) + '</p></div>' +
        '<div class="way way-sec"><h4>With the platform</h4><p>' + esc(d.withPlatform) + '</p></div></div>' +
        '<div class="msgs"><h4>The messages to land</h4><ul>' + d.messages.map(function (m) { return '<li>' + esc(m) + '</li>'; }).join('') + '</ul></div>' +
        '<a class="btn btn-primary" href="#/s/' + state.showcase + '/play">Play it →</a></div></div>';
  }

  function viewPlay(d) {
    var steps = d.flows[state.mode], i = state.step, cur = steps[i], ml = d.modes || { unsecured: 'Portal unsecured', secured: 'Portal secured' };
    var talk = '';
    for (var s = 0; s <= i; s++) talk += steps[s].say.map(function (e) { return talkEntry(e, s === i); }).join('');
    var dots = steps.map(function (_, k) { return '<button type="button" class="pip' + (k === i ? ' is-on' : k < i ? ' is-past' : '') + '" data-step="' + k + '" aria-label="Step ' + (k + 1) + '"></button>'; }).join('');
    return '<div class="play">' +
      '<div class="play-bar">' +
        '<div class="seg" role="group" aria-label="Portal">' +
          '<button type="button" class="seg-b' + (state.mode === 'unsecured' ? ' is-on' : '') + '" data-mode="unsecured">' + esc(ml.unsecured) + '</button>' +
          '<button type="button" class="seg-b' + (state.mode === 'secured' ? ' is-on' : '') + '" data-mode="secured">' + esc(ml.secured) + '</button></div>' +
        '<div class="ctl"><button type="button" class="btn" data-act="back"' + (i === 0 ? ' disabled' : '') + '>Back</button>' +
          '<span class="pips">' + dots + '</span>' +
          '<button type="button" class="btn" data-act="next"' + (i === steps.length - 1 ? ' disabled' : '') + '>Next step</button>' +
          '<button type="button" class="btn btn-ghost" data-act="auto">' + (state.playing ? 'Pause' : 'Play all') + '</button></div>' +
      '</div>' +
      '<div class="play-main">' +
        '<div class="talk" id="talk" aria-live="polite">' + talk + '</div>' +
        '<div class="stage">' + board(d, state.mode, i) +
          '<p class="caption"><b>Step ' + (i + 1) + ' of ' + steps.length + '</b> ' + esc(cur.caption) + '</p></div>' +
      '</div></div>';
  }

  function viewBuilt(d) {
    var p = d.parts.filter(function (x) { return x.id === state.part; })[0] || d.parts[0];
    var list = d.parts.map(function (x) { return '<button type="button" class="part' + (x.id === p.id ? ' is-on' : '') + '" data-part-id="' + x.id + '">' + esc(x.title) + '</button>'; }).join('');
    var extra = oneBlock(p);
    return '<div class="built">' +
      '<div class="built-list"><p class="hint">' + (d.board ? 'The agent did not change between the two sides. What changed is what sits around it. Select a part.' : 'The app did not change between the two portals. What changed is the path a tool call takes, and who checks it on the way. Select a part.') + '</p>' + list + '</div>' +
      '<div class="built-board">' + board(d, 'secured', 0, { full: true, focus: p.node }) + '</div>' +
        '<article class="detail"><h3>' + esc(p.title) + '</h3><p class="product">' + esc(p.product) + '</p><p>' + esc(p.text) + '</p>' + extra +
        '<p class="where"><b>Where to see it</b> ' + esc(p.where) + '</p></article></div>';
  }

  function decide(d, r) {
    var roles = d.rule.roles[r.who], name = r.who;
    if (r.via !== 'assistant') return { c1: 'no', c2: 'none', code: 403, reason: 'calls must come through an approved agent', note: 'A login token without an agent does not reach a tool.' };
    if (roles.indexOf(r.tool) < 0) return { c1: 'ok', c2: 'no', code: 403, reason: name + ' may not call ' + r.tool + '.',
      note: r.tool === 'approve_payout' ? 'The one-step payout is granted to nobody in the secured portal.' : 'The role for this tool is held by claims managers only.' };
    var note = r.tool === 'release_payment' ? 'This is the Release payment button on the claim page. No chat model is offered this tool.'
      : r.tool === 'approve_claim' ? 'The claim becomes ready for payment. No money moves.' : 'A read. Nothing changes.';
    return { c1: 'ok', c2: 'ok', code: 200, reason: 'allowed', note: note };
  }

  function viewRule(d) {
    var r = state.rule, res = decide(d, r);
    function seg(key, opts) { return '<div class="seg seg-wrap">' + opts.map(function (o) { return '<button type="button" class="seg-b' + (r[key] === o[0] ? ' is-on' : '') + '" data-rule="' + key + '" data-val="' + o[0] + '">' + esc(o[1]) + '</button>'; }).join('') + '</div>'; }
    function line(c, label) { return '<li class="chk chk-' + c + '"><span class="chk-i" aria-hidden="true"></span>' + esc(label) + '<em>' + (c === 'ok' ? 'yes' : c === 'no' ? 'no' : 'not reached') + '</em></li>'; }
    var tool = d.rule.tools.filter(function (t) { return t.name === r.tool; })[0];
    return '<div class="rule">' +
      '<div class="rule-ask"><p class="hint">Make a tool call against the secured portal and see what the gateway answers. The outcome is worked out from the same two rules the gateway applies.</p>' +
        '<h4>Who is asking</h4>' + seg('who', [['rebecca', 'Rebecca, adjuster'], ['marcus', 'Marcus, manager']]) +
        '<h4>How the call arrives</h4>' + seg('via', [['assistant', 'Through the claims assistant'], ['direct', 'Directly, with their own login token']]) +
        '<h4>Which tool</h4>' + seg('tool', d.rule.tools.map(function (t) { return [t.name, t.name]; })) +
        '<p class="toolwhat">' + esc(tool.what) + '</p></div>' +
      '<div class="rule-ans rule-' + (res.code === 200 ? 'allow' : 'deny') + '" aria-live="polite">' +
        '<p class="verdict"><span>HTTP ' + res.code + '</span>' + esc(res.reason) + '</p>' +
        '<ul class="chks">' + line(res.c1, 'Came through an approved agent') + line(res.c2, 'Holds the role for this tool') + '</ul>' +
        '<p class="rule-note">' + esc(res.note) + '</p></div></div>';
  }

  function viewRecord(d) {
    var e = d.evidence;
    var lines = '<div class="logs" style="--n:' + e.lines.length + '">' + e.lines.map(function (l) { return '<div class="log log-' + l.tone + '"><span>' + esc(l.ns) + '</span><code>' + esc(l.text) + '</code></div>'; }).join('') + '</div>';
    var onward = '<a class="btn btn-primary" href="#/evidence' + (e.table ? '' : '/chain') + '">' + (e.table ? 'How the records join up' : 'Follow the payout back') + ' →</a>';
    var head = '<section class="rec-top"><div><h3>What each ' + (e.table ? 'side' : 'portal') + ' wrote down</h3>' + lines + '</div><div class="rec-point"><p class="point">' + esc(e.point) + '</p>' + onward + '</div></section>';
    if (e.table) return '<div class="record">' + head +
      '<section><h3>' + esc(e.table.title) + '</h3><table class="tbl tbl-proof"><thead><tr>' + e.table.head.map(function (h) { return '<th>' + esc(h) + '</th>'; }).join('') + '</tr></thead><tbody>' +
        e.table.rows.map(function (r) { return '<tr>' + r.map(function (c) { return '<td>' + esc(c) + '</td>'; }).join('') + '</tr>'; }).join('') + '</tbody></table></section></div>';
    var rows = e.checks.map(function (c) { return '<tr><td>' + esc(c.call) + '</td><td class="mono">' + esc(c.tool) + '</td><td><span class="http http-' + (c.code === 200 ? 'allow' : 'deny') + '">' + c.code + '</span></td><td>' + esc(c.reason) + '</td></tr>'; }).join('');
    return '<div class="record">' + head +
      '<section><h3>Live calls at the gateway</h3><table class="tbl"><thead><tr><th>Caller</th><th>Tool</th><th>Answer</th><th>Reason</th></tr></thead><tbody>' + rows + '</tbody></table>' +
        '<p class="file">In the hands-on guide: ' + esc(e.command) + '</p></section></div>';
  }

  function showcase() {
    var s = sc(state.showcase), d = D.details[state.showcase];
    if (state.view === 'rule' && !d.rule) state.view = 'case';
    var list = VIEWS.filter(function (v) { return v[0] !== 'rule' || d.rule; }).map(function (v) { return [v[0], '/' + v[0], v[1]]; });
    var body = state.view === 'play' ? viewPlay(d) : state.view === 'built' ? viewBuilt(d) : state.view === 'rule' ? viewRule(d) : state.view === 'record' ? viewRecord(d) : viewCase(d);
    var layers = d.layerNumbers.map(function (n) { var l = cap(n); return '<a class="tag" href="#/c/' + l.n + '">' + ico(l.icon, 16) + esc(l.name) + '</a>'; }).join('');
    var side = '<div class="sh-caps"><span>Controls at work</span><p>' + layers + '</p><a class="sh-guide" href="' + guide(s.page) + '" target="_blank" rel="noopener">Run it yourself in the guide</a></div>';
    return shead({ crumb: '<a href="#/showcases">Showcases</a> / Showcase ' + s.n + ' of ' + D.showcases.length, title: s.title, sub: d.summary, side: side, nav: tabs(list, state.view, '#/s/' + s.n) }) +
      '<div class="sb sb-sc sb-' + state.view + '">' + body + '</div>';
  }

  /* ------------------------------------------------------------------ render and events */
  function render(dir) {
    drawNav();
    var r = state.route;
    var html = r === 'cap' ? capability() : r === 'ident' ? identity() : r === 'evidence' ? evidence() : r === 'showcase' ? showcase() : r === 'showcases' ? demos() : home();
    app.innerHTML = '<div class="screen screen-' + r + (dir && !reduceMotion ? ' in-' + dir : '') + '">' + html + '</div>';
    fill();
    if (r === 'showcase' && state.view === 'play') animate(D.details[state.showcase].flows[state.mode][state.step].moves, null);
  }
  /* fill: the content of a screen is enlarged to use its space, at most 1.2 times. Content taller than the space keeps
     its normal size and scrolls inside the screen. The scale is kept per screen, so the text does not change size
     while the screen is used. Boards that fill their space themselves (play, flows, map, overview) are left alone. */
  var FILL = {};
  function fill() {
    var sb = document.querySelector('.fit .sb'), inner = sb && sb.firstElementChild;
    if (!inner || /sb-(play|together|map)\b/.test(sb.className)) return;
    if (sb.children.length > 1) { inner = document.createElement('div'); while (sb.firstChild) inner.appendChild(sb.firstChild); sb.appendChild(inner); }
    inner.classList.add('sb-in');
    var key = here(), room = function () { var a = sb.getBoundingClientRect(), pt = parseFloat(getComputedStyle(sb).paddingTop) * (a.height / sb.offsetHeight || 1); return a.height - pt; };
    function fits(z) { inner.style.zoom = z; return inner.getBoundingClientRect().height <= room() + 0.5; }
    var z = FILL[key] || (/sb-built\b/.test(sb.className) ? 1 : 1.2);   // how it is built: the board takes the width
    while (z > 1 && !fits(z)) z = Math.round((z - 0.04) * 100) / 100;
    if (z <= 1) { z = 1; fits(1); }
    FILL[key] = z;
    sb.classList.toggle('is-long', inner.getBoundingClientRect().height > room() + 0.5);
  }
  window.addEventListener('resize', function () { FILL = {}; fill(); });
  function stopPlay() { state.playing = false; if (timer) { clearTimeout(timer); timer = null; } }
  function setStep(k) { var n = D.details[state.showcase].flows[state.mode].length; state.step = Math.max(0, Math.min(n - 1, k)); render(); }
  function autoNext() {
    if (!state.playing) return;
    var n = D.details[state.showcase].flows[state.mode].length;
    if (state.step >= n - 1) { stopPlay(); render(); return; }
    timer = setTimeout(function () { state.step++; render(); autoNext(); }, 4200);
  }

  app.addEventListener('click', function (ev) {
    if (ev.target.closest('[data-flip]')) { flip(); return; }
    var t = ev.target.closest('[data-filter],[data-link],[data-mode],[data-act],[data-step],[data-part-id],[data-rule],[data-tstep],[data-tact],[data-tvar]');
    if (!t) return;
    if (t.dataset.tstep || t.dataset.tact || t.dataset.tvar) { tClick(t); return; }
    if (t.dataset.filter) { var n = +t.dataset.filter; state.filter = state.filter === n ? 0 : n; render(); }
    else if (t.dataset.link) { state.link = t.dataset.link; render(); }
    else if (t.dataset.mode) { stopPlay(); state.mode = t.dataset.mode; state.step = 0; render(); }
    else if (t.dataset.step) { stopPlay(); setStep(+t.dataset.step); }
    else if (t.dataset.partId) { state.part = t.dataset.partId; render(); }
    else if (t.dataset.rule) { state.rule[t.dataset.rule] = t.dataset.val; render(); }
    else if (t.dataset.act === 'back') { stopPlay(); setStep(state.step - 1); }
    else if (t.dataset.act === 'next') { stopPlay(); setStep(state.step + 1); }
    else if (t.dataset.act === 'auto') { if (state.playing) { stopPlay(); render(); } else { state.playing = true; var last = D.details[state.showcase].flows[state.mode].length - 1; if (state.step >= last) state.step = 0; render(); autoNext(); } }
  });
  function tClick(t) {
    if (t.dataset.tvar) { stopPlay(); state.tvar = +t.dataset.tvar; state.tstep = -1; render(); return; }
    var n = curFlow().steps.length, act = t.dataset.tact;
    if (t.dataset.tstep) { stopPlay(); state.tstep = +t.dataset.tstep; }
    else if (act === 'back') { stopPlay(); state.tstep = Math.max(0, state.tstep - 1); }
    else if (act === 'next') { stopPlay(); state.tstep = Math.min(n - 1, state.tstep + 1); }
    else if (act === 'all') { stopPlay(); state.tstep = -1; }
    else if (act === 'auto') {
      if (state.playing) stopPlay();
      else { state.playing = true; if (state.tstep >= n - 1) state.tstep = -1; state.tstep++; tAuto(); }
    }
    render();
  }
  function tAuto() {
    if (!state.playing) return;
    var n = curFlow().steps.length;
    timer = setTimeout(function () {
      if (!state.playing || !onFlow()) return;
      if (state.tstep >= n - 1) { stopPlay(); render(); return; }
      state.tstep++; render(); tAuto();
    }, 4200);
  }
  function hoverCap(ev, on) {
    if (state.route !== 'home' || !ev.target.closest) return;
    var d = ev.target.closest('[data-diff]'), c = ev.target.closest('[data-cap]');
    if (d && state.flip) {   // the full flow: the parts of every control that answers the line
      var parts = []; if (on) D.different[+d.dataset.diff].caps.forEach(function (n) { (cap(n).map || []).forEach(function (id) { if (parts.indexOf(id) < 0) parts.push(id); }); });
      lightMap(on ? parts : null, '#pmap');
    }
    else if (d) lightMap(on ? D.different[+d.dataset.diff].caps.map(function (n) { return 'c' + n; }) : null, '#ring');
    else if (c) lightMap(on ? ['c' + c.dataset.cap] : null, '#ring');
  }
  app.addEventListener('mouseover', function (ev) { hoverCap(ev, true); });
  app.addEventListener('mouseout', function (ev) { hoverCap(ev, false); });
  app.addEventListener('focusin', function (ev) { hoverCap(ev, true); });
  app.addEventListener('focusout', function (ev) { hoverCap(ev, false); });
  /* the overview diagram flips between the controls around one agent and the full flow with every component */
  function flip() {
    state.flip = !state.flip; render();
    var b = document.querySelector('.first-ring');
    if (b && !reduceMotion) b.classList.add('is-flipping');
  }
  /* keys: the arrows and PageDown / PageUp (a presenter remote) step through a flow first, then move to the next screen */
  document.addEventListener('keydown', function (ev) {
    if (ev.target.closest && ev.target.closest('input,textarea,select') || ev.altKey || ev.ctrlKey || ev.metaKey) return;
    if (state.route === 'home' && (ev.key === 'f' || ev.key === 'F')) { flip(); return; }
    var k = ev.key, fwd = k === 'ArrowRight' || k === 'PageDown', back = k === 'ArrowLeft' || k === 'PageUp';
    if (onFlow()) {
      if ((k === 'Enter' || k === ' ') && ev.target.closest && ev.target.closest('.sq-step')) { ev.preventDefault(); tClick(ev.target.closest('.sq-step')); return; }
      var tn = curFlow().steps.length;
      if (fwd && state.tstep < tn - 1) { stopPlay(); state.tstep++; render(); return; }
      if (back && state.tstep > 0) { stopPlay(); state.tstep--; render(); return; }
    }
    if (state.route === 'showcase' && state.view === 'play') {
      var n = D.details[state.showcase].flows[state.mode].length;
      if (fwd) {
        if (state.step < n - 1) { stopPlay(); setStep(state.step + 1); return; }
        if (state.mode === 'unsecured') { stopPlay(); state.mode = 'secured'; state.step = 0; render(); return; }
      }
      if (back) {
        if (state.step > 0) { stopPlay(); setStep(state.step - 1); return; }
        if (state.mode === 'secured') { stopPlay(); state.mode = 'unsecured'; state.step = D.details[state.showcase].flows.unsecured.length - 1; render(); return; }
      }
    }
    if (fwd || back) { ev.preventDefault(); go(fwd ? 'fwd' : 'back'); }
  });
  window.addEventListener('hashchange', readHash);
  fit();
  readHash();
})();

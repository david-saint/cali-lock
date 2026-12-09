/* CaliLock landing: scroll-driven multi-plane stage.
   Everything visual is a pure, reversible function of scroll progress U (0..UNITS).
   QA hooks: ?p=<0..1>, ?screenshot=1, ?reducedMotion=1 */
(() => {
  'use strict';

  const root = document.documentElement;
  root.classList.add('has-js');

  const qs = new URLSearchParams(location.search);
  const SHOT = qs.get('screenshot') === '1';
  if (SHOT) root.classList.add('is-shot');
  const RM = qs.get('reducedMotion') === '1' || matchMedia('(prefers-reduced-motion: reduce)').matches;
  const FINE = matchMedia('(pointer: fine)').matches && !matchMedia('(pointer: coarse)').matches && !RM;
  const P_FIXED = qs.has('p') ? clamp(parseFloat(qs.get('p')) || 0, 0, 1) : null;

  /* ---------- Timeline (in units; one unit ~ 0.9 viewport heights of scroll) ---------- */
  const UNITS = 11;
  const REST = [[0, 1.0], [1.8, 3.0], [3.8, 5.0], [6.0, 7.2], [8.0, 9.2], [10.0, 11.0]];
  const TRANS = [
    { kind: 'vflat', a: 1.0, b: 1.8, wipe: 'w1', flip: false },
    { kind: 'zoom', a: 3.0, b: 3.8 },
    { kind: 'curtain', a: 5.0, b: 6.0 },
    { kind: 'crane', a: 7.2, b: 8.0 },
    { kind: 'vflat', a: 9.2, b: 10.0, wipe: 'w2', flip: true },
  ];

  /* ---------- Per-scene depth config ----------
     k: drift in % of frame width across one rest window (camera dollies right, layers slide left).
     base: [x%, y%] resting offset of the layer. anchor: edges that must stay bled offscreen.
     fx: focal x kept centred on portrait crops. zoom: dolly target inside the frame (scene 2). */
  const CFG = [
    { fx: 0.62, scene: { k: 1.8 }, title: { k: 3.2 }, mid: { k: 2.4 }, near: { k: 9, anchor: 'rb', base: [6, 6] } },
    { fx: 0.38, zoom: [0.215, 0.46], scene: { k: 1.8 }, mid: { k: 2.3 }, near: { k: 9, anchor: 'lb', base: [-3, 2] } },
    { fx: 0.68, scene: { k: 1.8 }, mid: { k: 2.4 }, near: { k: 9, anchor: 'lb', base: [-9, 24] } },
    { fx: 0.55, scene: { k: 1.8 }, mid: { k: 2.4 }, near: { k: 8, anchor: 'lb', base: [-2, 8] } },
    { fx: 0.40, scene: { k: 1.8 }, mid: { k: 2.4 }, near: { k: 8, anchor: 'rt', base: [12, -25] } },
    { fx: 0.62, scene: { k: 1.4 }, mid: { k: 1.9 }, near: { k: 7, anchor: 'lt', base: [-9, -18] } },
  ];
  const POINTER = { scene: 0.35, title: 0.55, mid: 0.7, near: -1.7 }; // % of frame, near opposes
  const DEPTH = { scene: 1, title: 1.15, mid: 1.3, near: 2.3 };        // lateral push multipliers

  /* ---------- DOM ---------- */
  const $ = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => Array.from(r.querySelectorAll(s));
  const stage = $('#stage');
  const track = $('#track');
  const chrome = $('#chrome');
  const loader = $('#stage-loader');
  const veil = $('#veil');
  const curtains = $('#curtains');
  const curtainL = $('.curtain-l');
  const curtainR = $('.curtain-r');
  const wipes = { w1: $('#w1'), w2: $('#w2') };

  const scenes = $$('.scene').map((el, i) => ({
    i, el,
    frame: $('.frame', el),
    layers: {
      scene: $('.z-scene', el),
      title: $('.cover-title', el),
      mid: $('.z-mid', el),
      near: $('.z-near', el),
    },
    pan: 0,
    on: false,
  }));
  const copies = $$('.copy');

  /* ---------- Math ---------- */
  function clamp(v, a, b) { return Math.min(b, Math.max(a, v)); }
  const lerp = (a, b, t) => a + (b - a) * t;
  const smooth = (a, b, v) => { const t = clamp((v - a) / (b - a), 0, 1); return t * t * (3 - 2 * t); };
  const easeInOut = (t) => (t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2);
  const easeInQuad = (t) => t * t;
  const easeOut = (t) => 1 - Math.pow(1 - t, 3);

  /* ---------- Geometry ---------- */
  let vw = 0, vh = 0, W = 0, H = 0, FL0 = 0, FT0 = 0, unit = 1, portrait = false;
  const TALL = matchMedia('(max-aspect-ratio: 4/5)');
  // Opaque V-flat spine bounds (fractions of the wipe image width), measured with inspect-alpha.
  const SPINE = [0.345, 0.655];

  function measure() {
    vw = window.innerWidth;
    vh = window.innerHeight;
    portrait = TALL.matches;
    // Mirrors the CSS: cover-sized 16:9 frame, or a top-anchored picture on tall screens.
    W = portrait ? Math.max(vw * 1.08, vh * 1.138) : Math.max(vw * 1.08, vh * 1.92);
    H = (W * 9) / 16;
    FL0 = (vw - W) / 2;
    FT0 = portrait ? 0 : (vh - H) / 2;
    unit = vh * 0.9;
    track.style.height = `${Math.round(UNITS * unit + vh)}px`;
    for (const s of scenes) {
      const cfg = CFG[s.i];
      const margin = W * 0.06;
      const want = portrait ? W * (0.5 - cfg.fx) : 0;
      s.pan = portrait ? clamp(want, (vw - W) / 2 + margin, (W - vw) / 2 - margin) : 0;
      // Viewport centre in frame pixels, so the cover title centres on narrow crops.
      s.frame.style.setProperty('--vcx', `${(vw / 2 - (FL0 + s.pan)).toFixed(1)}px`);
    }
  }

  /* ---------- Pointer parallax ---------- */
  const ptr = { x: 0, y: 0, tx: 0, ty: 0 };
  if (FINE && !SHOT) {
    window.addEventListener('pointermove', (e) => {
      ptr.tx = (e.clientX / vw) * 2 - 1;
      ptr.ty = (e.clientY / vh) * 2 - 1;
      kick();
    }, { passive: true });
  }

  /* ---------- Layer transform ---------- */
  const lastT = new WeakMap();
  function setT(el, x, y, sc, origin) {
    if (!el) return;
    const t = `translate3d(${x.toFixed(2)}px,${y.toFixed(2)}px,0) scale(${sc.toFixed(4)})`;
    if (lastT.get(el) !== t) { el.style.transform = t; lastT.set(el, t); }
    const o = origin || '50% 50%';
    if (el.style.transformOrigin !== o) el.style.transformOrigin = o;
  }
  function setOn(s, on) {
    if (s.on === on) return;
    s.on = on;
    s.el.classList.toggle('is-on', on);
    if (!on) {
      for (const l of Object.values(s.layers)) if (l) l.style.filter = 'none';
      s.el.style.clipPath = '';
      s.frame.style.maskImage = s.frame.style.webkitMaskImage = '';
      s.el.style.opacity = '';
    }
  }

  // Bottom of the picture window: the viewport, or the clipped frame on tall screens.
  const picBottom = () => (portrait ? FT0 + H : vh);

  // Keep a cut edge of an edge-anchored cutout offscreen: clamp inward travel only.
  function clampAnchor(anchor, x, y, s) {
    const FL = FL0 + s.pan;
    if (anchor.includes('r')) x = Math.max(x, vw + 2 - (FL + W));
    if (anchor.includes('l')) x = Math.min(x, -2 - FL);
    if (anchor.includes('b')) y = Math.max(y, picBottom() + 2 - (FT0 + H));
    if (anchor.includes('t')) y = Math.min(y, -2 - FT0);
    return [x, y];
  }
  // Keep an opaque plate covering the viewport.
  function clampCover(x, y, s, sc = 1) {
    const FL = FL0 + s.pan;
    const grow = (W * (sc - 1)) / 2;
    const growY = (H * (sc - 1)) / 2;
    x = clamp(x, vw - (FL + W + grow), -(FL - grow));
    y = clamp(y, picBottom() - (FT0 + H + growY), -(FT0 - growY));
    return [x, y];
  }

  /* ---------- Render ---------- */
  // Drift coordinate: 0 at a scene's designed moment (the rest centre; the cover is designed for p = 0).
  function sceneS(i, U) {
    const [a, b] = REST[i];
    const centre = i === 0 ? a : (a + b) / 2;
    return (U - centre) / (b - a);
  }

  function render(U) {
    const states = scenes.map(() => ({
      on: false, dx: 0, dy: 0, sc: 1, origin: null, clip: '', mask: '', opacity: 1, push: 0,
      zoomZ: 0, lift: 0, free: false,
    }));

    // Rest windows.
    REST.forEach(([a, b], i) => { if (U >= a && U <= b) states[i].on = true; });

    // Transitions.
    let activeWipe = null, curtainState = null, veilOp = 0;
    TRANS.forEach((t, ti) => {
      if (U <= t.a || U >= t.b) return;
      const u = (U - t.a) / (t.b - t.a);
      const out = states[ti];
      const inc = states[ti + 1];
      if (RM) {
        out.on = u < 0.5; out.opacity = 1 - smooth(0, 0.5, u);
        inc.on = u >= 0.5; inc.opacity = smooth(0.5, 1, u);
        return;
      }
      if (t.kind === 'vflat') {
        const e = easeInOut(u);
        const Ww = vh * 1.18 * (16 / 9);
        const [sl, sr] = t.flip ? [1 - SPINE[1], 1 - SPINE[0]] : SPINE;
        const imgLeft = lerp(vw - sl * Ww + 2, -sr * Ww - 2, e);
        const xc = imgLeft + ((sl + sr) / 2) * Ww;
        activeWipe = { id: t.wipe, x: imgLeft, flip: t.flip };
        out.on = xc > 0;
        out.push = -e;
        inc.on = u > 0 && xc < vw;
        inc.push = 1 - e;
        inc.clip = `inset(0 0 0 ${Math.max(0, xc).toFixed(1)}px)`;
      } else if (t.kind === 'zoom') {
        const k = clamp(u / 0.66, 0, 1);
        out.on = u < 0.66;
        out.zoomZ = Math.exp(Math.log(8) * easeInQuad(k));
        out.origin = CFG[ti].zoom;
        veilOp = smooth(0.34, 0.62, u) * (1 - smooth(0.66, 0.98, u));
        inc.on = u >= 0.62;
        inc.sc = lerp(1.12, 1, easeOut(clamp((u - 0.62) / 0.38, 0, 1)));
        inc.free = true;
      } else if (t.kind === 'curtain') {
        let c;
        if (u < 0.42) c = easeInOut(u / 0.42);
        else if (u < 0.58) c = 1;
        else c = 1 - easeInOut((u - 0.58) / 0.42);
        curtainState = c;
        out.on = u < 0.5;
        out.sc = lerp(1, 1.05, smooth(0, 0.5, u));
        inc.on = u >= 0.5;
        inc.sc = lerp(1.05, 1, smooth(0.5, 1, u));
      } else if (t.kind === 'crane') {
        const e = easeInOut(u);
        const travel = vh * 1.16;
        out.on = e < 0.999;
        out.lift = e * travel;
        out.mask = `linear-gradient(to bottom, transparent 0%, #000 ${(Math.min(1, e * 3) * 38).toFixed(1)}%)`;
        out.free = true;
        inc.on = u > 0;
        inc.lift = -(1 - e) * travel;
        inc.mask = `linear-gradient(to top, transparent 0%, #000 ${(Math.min(1, (1 - e) * 3) * 38).toFixed(1)}%)`;
        inc.free = true;
      }
    });

    // Apply scenes.
    const m = FINE ? ptr : { x: 0, y: 0 };
    scenes.forEach((s, i) => {
      const st = states[i];
      setOn(s, st.on);
      if (!st.on) return;
      const cfg = CFG[i];
      const sS = RM ? 0 : sceneS(i, U);
      s.el.style.clipPath = st.clip;
      s.el.style.opacity = st.opacity < 1 ? st.opacity.toFixed(3) : '';
      s.frame.style.maskImage = s.frame.style.webkitMaskImage = st.mask;
      const ft = `translate3d(${s.pan.toFixed(1)}px,${st.lift.toFixed(1)}px,0)`;
      if (lastT.get(s.frame) !== ft) { s.frame.style.transform = ft; lastT.set(s.frame, ft); }

      for (const [name, el] of Object.entries(s.layers)) {
        if (!el) continue;
        const lc = cfg[name] || { k: 0 };
        const depth = DEPTH[name];
        let x = (-(lc.k || 0) / 100) * W * sS;
        let y = 0;
        if (lc.base) { x += (lc.base[0] / 100) * W; y += (lc.base[1] / 100) * H; }
        x += (POINTER[name] / 100) * W * m.x;
        y += (POINTER[name] / 100) * H * m.y * 0.6;
        x += st.push * 0.06 * W * depth;
        y += st.lift * (name === 'scene' ? 0 : name === 'near' ? 0.28 : 0.1);
        let sc = st.sc;
        let origin = null;
        if (name === 'title') {
          const fade = 1 - smooth(0.12, 0.9, U);
          el.style.opacity = fade.toFixed(3);
          y -= smooth(0.05, 1.0, U) * H * 0.06;
        }
        if (st.zoomZ) {
          const zPow = name === 'scene' ? 1 : name === 'near' ? 1.7 : 1.3;
          sc *= Math.pow(st.zoomZ, zPow);
          origin = `${(st.origin[0] * 100).toFixed(2)}% ${(st.origin[1] * 100).toFixed(2)}%`;
          if (name === 'near') {
            const blur = Math.min(16, (st.zoomZ - 1) * 2.2);
            el.style.filter = blur > 0.3 ? `blur(${blur.toFixed(1)}px)` : 'none';
          }
        } else if (name === 'near' && el.style.filter && el.style.filter !== 'none') {
          el.style.filter = 'none';
        }
        if (!st.zoomZ && !st.free && st.push === 0) {
          if (name === 'scene') [x, y] = clampCover(x, y, s, sc);
          if (name === 'near' && lc.anchor) [x, y] = clampAnchor(lc.anchor, x, y, s);
        } else if (name === 'near' && lc.anchor && !st.zoomZ && !st.lift) {
          [x, y] = clampAnchor(lc.anchor, x, y, s);
        }
        setT(el, x, y, sc, origin);
      }
    });

    // Wipe props.
    for (const [id, el] of Object.entries(wipes)) {
      const on = activeWipe && activeWipe.id === id;
      el.classList.toggle('is-on', !!on);
      if (on) {
        el.firstElementChild.style.transform =
          `translate3d(${activeWipe.x.toFixed(1)}px,0,0)${activeWipe.flip ? ' scaleX(-1)' : ''}`;
      }
    }

    // Curtains.
    curtains.classList.toggle('is-on', curtainState !== null);
    if (curtainState !== null) {
      const Wc = Math.max(vw * 1.12, vh * 1.99);
      const closed = 0.036 * Wc;
      const open = vw / 2 - 0.03 * Wc + 12;
      setT(curtainL, lerp(-open, closed, curtainState), 0, 1);
      setT(curtainR, lerp(open, -closed, curtainState), 0, 1);
    }

    // Veil (the dark of the locked display, scene 2 -> 3).
    veil.style.visibility = veilOp > 0.001 ? 'visible' : 'hidden';
    veil.style.opacity = veilOp.toFixed(3);

    // Copy beats.
    copies.forEach((el, i) => {
      const [a, b] = REST[i];
      const fadeIn = i === 0 ? 1 : smooth(a - 0.02, a + 0.22, U);
      const fadeOut = i === copies.length - 1 ? 1 : 1 - smooth(b - 0.26, b - 0.02, U);
      const op = Math.min(fadeIn, fadeOut);
      const on = op > 0.002;
      el.classList.toggle('is-on', on);
      if (el.hasAttribute('inert') === op > 0.6) el.toggleAttribute('inert', op <= 0.6);
      el.style.opacity = op.toFixed(3);
      const dy = RM ? 0 : (1 - fadeIn) * 16 - (1 - fadeOut) * 16;
      el.style.transform = dy ? `translate3d(0,${dy.toFixed(1)}px,0)` : '';
    });

    // Corner chrome appears once the cover starts to move.
    const chromeOn = U > 0.06;
    if (chrome.classList.contains('is-on') !== chromeOn) {
      chrome.classList.toggle('is-on', chromeOn);
      chrome.toggleAttribute('inert', !chromeOn);
    }
  }

  /* ---------- Loop ---------- */
  let Ucur = 0, Utarget = 0, raf = 0, lastTime = 0;
  const readScroll = () => clamp(window.scrollY / unit, 0, UNITS);

  function frame(now) {
    raf = 0;
    const dt = Math.min(0.05, lastTime ? (now - lastTime) / 1000 : 0.016);
    lastTime = now;
    if (P_FIXED === null || !SHOT) Utarget = readScroll();
    if (RM || SHOT) Ucur = Utarget;
    else Ucur += (Utarget - Ucur) * (1 - Math.exp(-dt * 10));
    if (Math.abs(Utarget - Ucur) < 0.0004) Ucur = Utarget;
    ptr.x += (ptr.tx - ptr.x) * (1 - Math.exp(-dt * 5));
    ptr.y += (ptr.ty - ptr.y) * (1 - Math.exp(-dt * 5));
    render(Ucur);
    const moving = Ucur !== Utarget || Math.abs(ptr.tx - ptr.x) > 0.001 || Math.abs(ptr.ty - ptr.y) > 0.001;
    if (moving) kick();
    else lastTime = 0;
  }
  function kick() { if (!raf) raf = requestAnimationFrame(frame); }

  window.addEventListener('scroll', kick, { passive: true });
  window.addEventListener('resize', () => { measure(); Utarget = readScroll(); Ucur = Utarget; render(Ucur); });

  /* ---------- Controls ---------- */
  $$('[data-jump]').forEach((a) => a.addEventListener('click', (e) => {
    e.preventDefault();
    const u = parseFloat(a.dataset.jump) || 0;
    window.scrollTo({ top: u * unit, behavior: RM ? 'auto' : 'smooth' });
  }));
  $$('[data-open]').forEach((b) => b.addEventListener('click', () => {
    const d = document.getElementById(b.dataset.open);
    if (d && !d.open) d.showModal();
  }));
  $$('dialog').forEach((d) => d.addEventListener('click', (e) => { if (e.target === d) d.close(); }));
  $$('.copy-btn').forEach((b) => b.addEventListener('click', async () => {
    const code = b.parentElement.querySelector('code');
    try {
      await navigator.clipboard.writeText(code.textContent.trim());
      b.textContent = 'Copied';
      b.classList.add('is-copied');
      setTimeout(() => { b.textContent = 'Copy'; b.classList.remove('is-copied'); }, 1600);
    } catch (_) {
      const r = document.createRange();
      r.selectNodeContents(code);
      const sel = getSelection();
      sel.removeAllRanges();
      sel.addRange(r);
    }
  }));

  /* ---------- Boot ---------- */
  const ready = (img) => img.complete && img.naturalWidth > 0;
  function waitFor(imgs, timeoutMs) {
    return new Promise((resolve) => {
      let left = imgs.filter((i) => !ready(i)).length;
      if (!left) return resolve();
      const done = () => { if (--left <= 0) resolve(); };
      imgs.forEach((i) => {
        if (ready(i)) return;
        i.addEventListener('load', done, { once: true });
        i.addEventListener('error', done, { once: true });
      });
      setTimeout(resolve, timeoutMs);
    });
  }

  measure();
  if (P_FIXED !== null) {
    Utarget = Ucur = P_FIXED * UNITS;
    if (!SHOT) window.scrollTo(0, Utarget * unit);
  } else {
    Utarget = Ucur = readScroll();
  }
  if (SHOT) loader.style.display = 'none';
  render(Ucur);

  const beat0 = $$('img', scenes[0].el);
  const visibleNow = () => $$('.scene.is-on img, .wipe.is-on img, .curtains.is-on img');

  // QA: tight text-range boxes (capsule corners and box padding are not "background"); display-size
  // type gets a little surround so contrast is judged against what is actually around the glyphs.
  function qaTextBoxes() {
    const effOpacity = (el) => {
      let op = 1;
      for (let c = el; c && c.nodeType === 1; c = c.parentElement) {
        const cs = getComputedStyle(c);
        if (cs.display === 'none' || cs.visibility === 'hidden') return 0;
        op *= parseFloat(cs.opacity || '1');
      }
      return op;
    };
    const boxes = [];
    for (const el of $$('h1, h2, h3, p, a, button, li, [data-qa-text]')) {
      if (el.closest('dialog:not([open])') || el.querySelector('[data-qa-text]')) continue;
      const text = (el.innerText || '').trim();
      if (!text) continue;
      const op = effOpacity(el);
      if (op < 0.25) continue;
      const range = document.createRange();
      range.selectNodeContents(el);
      const r = range.getBoundingClientRect();
      const cs = getComputedStyle(el);
      const fs = parseFloat(cs.fontSize);
      // Labels on a solid fill (bone/volt buttons) are judged against that fill, inside the capsule.
      const fill = cs.backgroundColor.match(/[\d.]+/g);
      const solid = fill && (fill.length < 4 || parseFloat(fill[3]) > 0.5);
      const padX = solid ? fs * 0.6 : fs >= 40 ? fs * 0.2 : 0;
      const padY = solid ? fs * 0.45 : padX;
      const x0 = Math.max(0, Math.round(r.left - padX));
      const y0 = Math.max(0, Math.round(r.top - padY));
      const x1 = Math.min(vw, Math.round(r.right + padX));
      const y1 = Math.min(vh, Math.round(r.bottom + padY));
      if (x1 - x0 < 4 || y1 - y0 < 4) continue;
      boxes.push({
        label: el.dataset.qaLabel || `${el.tagName.toLowerCase()}: ${text.replace(/\s+/g, ' ').slice(0, 36)}`,
        color: cs.color, opacity: op, fontSize: fs, fontWeight: parseInt(cs.fontWeight, 10) || 400,
        x0, y0, x1, y1, allowBusyBg: el.classList.contains('cover-title'),
      });
    }
    return boxes;
  }

  if (SHOT) {
    Promise.all([waitFor(visibleNow(), 20000), document.fonts.ready]).then(() => {
      render(Ucur);
      requestAnimationFrame(() => requestAnimationFrame(() => {
        window.__QA_TEXT_BOXES__ = qaTextBoxes();
        document.body.id = 'screenshot-ready';
      }));
    });
  } else {
    Promise.all([waitFor(beat0, 8000), document.fonts.ready]).then(() => {
      loader.classList.add('is-done');
      // Warm-decode the remaining 4K layers so later scenes never flash in blank.
      const rest = $$('img').filter((i) => !beat0.includes(i));
      rest.reduce((p, img) => p.then(() => (img.decode ? img.decode().catch(() => {}) : null)), Promise.resolve());
    });
  }
})();

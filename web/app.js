"use strict";
const $ = (s) => document.querySelector(s), $$ = (s) => [...document.querySelectorAll(s)];
const app = $("#app"), pad = $("#pad"), text = $("#text");
const android = /Android/.test(navigator.userAgent);
let settings = { tracking: 1, scrolling: 1, natural: true, tap: true, autocorrect: true, awake: true };
const buzz = (ms = 8) => { if (navigator.vibrate) navigator.vibrate(ms); };

// MARK: Connection. The key sits after the # in the link, which browsers never send over the network.

const Link = (() => {
  const enc = new TextEncoder(), dec = new TextDecoder();
  let ws, sendKey, readKey, sent = 0, read = 0, live = false, timer, wait = 300, heard = 0, tries = 0, pinged = 0, rtt = 0, freeze = 0, frameAt = 0, touching = false;

  function secret() {
    let k = location.hash.slice(1);
    try { if (k) localStorage.setItem("key", k); else k = localStorage.getItem("key") || ""; } catch {}
    if (k && !location.hash) history.replaceState(null, "", "#" + k);       // so a Home Screen icon keeps it
    try { return Uint8Array.from(atob(k.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0)); } catch { return new Uint8Array(0); }
  }
  const join = (...p) => { const o = new Uint8Array(p.reduce((n, a) => n + a.length, 0)); let i = 0; for (const a of p) { o.set(a, i); i += a.length; } return o; };
  const device = () => /iPad/.test(navigator.userAgent) || (/Mac/.test(navigator.userAgent) && navigator.maxTouchPoints > 1) ? "iPad" : /iPhone/.test(navigator.userAgent) ? "iPhone" : android ? "Android phone" : "Browser";

  function show(why, canRetry) {
    app.classList.toggle("off", !!why); app.classList.toggle("live", !why); app.classList.toggle("wait", !canRetry);
    if (why) { $("#why").textContent = why; letGo(); }
  }

  function open() {
    clearTimeout(timer);
    if (ws) { ws.onclose = ws.onmessage = null; ws.close(); }
    const key = secret();
    live = false; sent = read = 0; sendKey = readKey = null;
    if (key.length !== 16) return show("Scan the code on your Mac", false);
    const sock = ws = new WebSocket(`ws://${location.host}/ws`);
    sock.binaryType = "arraybuffer";
    const slow = setTimeout(() => { if (!live && ws === sock) { sock.onclose = null; sock.close(); lost(); } }, 5000);
    sock.onmessage = (e) => {
      const data = new Uint8Array(e.data);
      if (!sendKey) {
        const mine = crypto.getRandomValues(new Uint8Array(16)), seed = join(key, data, mine);
        sendKey = Secure.sha256(join(seed, enc.encode("phone")));
        readKey = Secure.sha256(join(seed, enc.encode("mac")));
        sock.send(join(mine, Secure.seal(sendKey, sent++, enc.encode(JSON.stringify(["hello", device()])))));
        return;
      }
      const plain = Secure.open(readKey, read++, data);
      if (!plain) return sock.close();
      heard = Date.now();
      const m = JSON.parse(dec.decode(plain));
      if (m.t === "pong" && pinged) { rtt = Math.max(rtt, Date.now() - pinged); pinged = 0; }
      if (m.t === "hello") {
        pinged = 0; clearTimeout(slow); live = true; wait = 300; tries = 0; $("#mac").textContent = m.mac; show(""); }
      if (m.settings) apply(m.settings);
    };
    sock.onclose = (e) => {
      clearTimeout(slow); live = false;
      if (e.code === 4001) return show("Scan the code on your Mac", false);
      if (e.code === 4002) return show("Disconnected", true);
      lost();
    };
  }
  function lost() {
    live = false;
    show(++tries > 3 ? "Can’t find your Mac" : "Connecting", tries > 3);
    clearTimeout(timer); timer = setTimeout(open, wait); wait = Math.min(wait * 1.7, 4000);
  }
  setInterval(() => {
    if (!live || document.hidden) return;
    if (Date.now() - heard > 6500) { ws.onclose = null; ws.close(); return lost(); }
    ping();
  }, 2000);
  document.addEventListener("visibilitychange", () => {
    if (document.hidden) letGo(); else if (!live) { wait = 300; open(); } else { heard = Date.now() - 4500; pinged = 0; ping(); }
  });
  addEventListener("pageshow", (e) => { if (e.persisted) open(); });
  addEventListener("hashchange", open);

  // While a finger is down, time the round trip and the page itself. A slow second is reported to the Mac's log.
  const frame = (t) => { if (!touching) { frameAt = 0; return; } if (frameAt) freeze = Math.max(freeze, t - frameAt); frameAt = t; requestAnimationFrame(frame); };
  document.addEventListener("touchstart", () => { if (!touching) { touching = true; requestAnimationFrame(frame); } }, { capture: true, passive: true });
  for (const k of ["touchend", "touchcancel"]) document.addEventListener(k, (e) => { if (!e.touches.length) touching = false; }, { capture: true, passive: true });
  const ping = () => { if (!pinged) pinged = Date.now(); api.send("ping"); };
  setInterval(() => { if (live && touching && !pinged) ping(); }, 200);
  setInterval(() => { if (live && (rtt > 60 || freeze > 50)) api.send("lag", Math.round(rtt), Math.round(freeze)); rtt = freeze = 0; }, 1000);

  const api = { open, send(...m) { if (live && ws.readyState === 1) ws.send(Secure.seal(sendKey, sent++, enc.encode(JSON.stringify(m)))); } };
  return api;
})();
const send = Link.send;

// MARK: Modifiers. Tap for the next key or click, tap twice to keep, tap again to let go.

const mods = {};
let modTime = 0, modLast = "";
function drawMods() { $$("[data-mod]").forEach((b) => { const s = mods[b.dataset.mod]; b.classList.toggle("held", !!s); b.classList.toggle("locked", s === 2); }); }
function tapMod(m) {
  const now = Date.now(), twice = modLast === m && now - modTime < 350;
  mods[m] = twice && mods[m] === 1 ? 2 : mods[m] ? 0 : 1;
  modTime = now; modLast = m; drawMods();
}
function useMods() {
  const on = Object.keys(mods).filter((m) => mods[m]).join("");
  if (on) { for (const m in mods) if (mods[m] === 1) mods[m] = 0; drawMods(); }
  return on;
}

// MARK: Trackpad

const r1 = (n) => Math.round(n * 10) / 10;
/// Collects movement and sends it once a frame.
function mover(kind) {
  let x = 0, y = 0, asked = false, last = 0;
  const flush = () => {
    asked = false;
    if (!x && !y) return;
    const now = performance.now();
    send(kind, r1(x), r1(y), Math.round(Math.min(60, Math.max(4, now - last)))); last = now; x = y = 0;
  };
  return { flush, add(dx, dy) { x += dx; y += dy; if (!asked) { asked = true; requestAnimationFrame(flush); } } };
}
const pointer = mover("m"), spot = mover("lm");

const g = { fingers: new Map(), most: 0, mode: "", t0: 0, x: 0, y: 0, spread0: 0, drag: false, lastTap: 0, trail: [] };
const held = new Set();
function press(b, single) { pointer.flush(); if (held.has(b)) return; held.add(b); resetText(); send("d", b, single ? 1 : 0, useMods()); }
function lift(b) { if (!held.delete(b)) return; pointer.flush(); send("u", b); }
function letGo() { [...held].forEach(lift); g.drag = false; g.fingers.clear(); g.mode = ""; g.most = 0; $$("button.on").forEach((b) => b.classList.remove("on")); stopRepeat(); laserOff(); }

const spread = (l) => l.length < 2 ? 0 : Math.hypot(l[0].clientX - l[1].clientX, l[0].clientY - l[1].clientY);

pad.addEventListener("touchstart", (e) => {
  e.preventDefault(); stayAwake();
  if (!g.fingers.size) { Object.assign(g, { most: 0, mode: "", t0: e.timeStamp, x: 0, y: 0, trail: [], again: e.timeStamp - g.lastTap < 260 }); }
  for (const t of e.changedTouches) g.fingers.set(t.identifier, [t.clientX, t.clientY]);
  if (g.fingers.size > g.most) { g.most = g.fingers.size; if (g.mode !== "move" && g.mode !== "scroll") { g.x = g.y = 0; } else if (g.most === 3 && g.mode === "scroll") endScroll(false); }
  if (g.fingers.size === 2) g.spread0 = spread(e.targetTouches);
}, { passive: false });

pad.addEventListener("touchmove", (e) => {
  e.preventDefault();
  let dx = 0, dy = 0;
  for (const t of e.changedTouches) {
    const was = g.fingers.get(t.identifier); if (!was) continue;
    dx += t.clientX - was[0]; dy += t.clientY - was[1]; g.fingers.set(t.identifier, [t.clientX, t.clientY]);
  }
  const n = g.fingers.size; if (!n) return;
  dx /= n; dy /= n; g.x += dx; g.y += dy;
  const far = Math.hypot(g.x, g.y);

  if (g.mode === "move") { if (n === 1) pointer.add(dx, dy); return; }
  if (g.mode === "scroll") { if (n === 2) scrollBy(dx, dy, e.timeStamp); return; }
  if (g.mode === "pinch") {
    const s = spread(e.targetTouches);
    if (n === 2 && Math.abs(s - g.spread0) > 45) { send("g", s > g.spread0 ? "in" : "out"); g.spread0 = s; }
    return;
  }
  if (g.mode) return;
  if (g.most === 1 && far > 4) {
    g.mode = "move";
    if (g.again && settings.tap) { g.drag = true; buzz(); press(0, true); }      // tap, then touch and slide: drag
    pointer.add(g.x, g.y);
  } else if (g.most === 2 && n === 2) {
    const s = Math.abs(spread(e.targetTouches) - g.spread0);
    if (s > 26 && s > far * 1.6) { g.mode = "pinch"; g.spread0 = spread(e.targetTouches) - Math.sign(spread(e.targetTouches) - g.spread0) * 46; }
    else if (far > 6 && far > s * 0.6) { g.mode = "scroll"; g.began = false; scrollBy(g.x, g.y, e.timeStamp); }
  } else if (g.most >= 3 && far > 45) {
    g.mode = "swipe"; buzz();
    send("g", Math.abs(g.x) > Math.abs(g.y) ? (g.x < 0 ? "left" : "right") : (g.y < 0 ? "up" : "down"));
  }
}, { passive: false });

function padEnd(e) {
  e.preventDefault();
  for (const t of e.changedTouches) g.fingers.delete(t.identifier);
  if (g.mode === "scroll" && g.fingers.size < 2) endScroll(true, e.timeStamp);
  if (g.fingers.size) return;
  pointer.flush();
  if (g.drag) { g.drag = false; lift(0); }
  else if (!g.mode && e.type === "touchend" && settings.tap && e.timeStamp - g.t0 < 280 && g.most && g.most < 3) {
    const b = g.most - 1; buzz(); press(b); lift(b);
    if (!b) g.lastTap = e.timeStamp;
  }
  g.mode = ""; g.most = 0;
}
pad.addEventListener("touchend", padEnd, { passive: false });
pad.addEventListener("touchcancel", padEnd, { passive: false });

let sx = 0, sy = 0, sAsked = false;
function scrollFlush() { sAsked = false; if (!sx && !sy) return; send("s", r1(sx), r1(sy), g.began ? "c" : "b"); g.began = true; sx = sy = 0; }
function scrollBy(dx, dy, t) {
  // Mostly vertical or mostly sideways stays on that line.
  if (Math.abs(g.y) > Math.abs(g.x) * 2) dx = 0; else if (Math.abs(g.x) > Math.abs(g.y) * 2) dy = 0;
  sx += dx; sy += dy; g.trail.push([t, dx, dy]);
  if (!sAsked) { sAsked = true; requestAnimationFrame(scrollFlush); }
}
function endScroll(coast, now = 0) {
  scrollFlush(); g.mode = "done";
  const r = g.trail.filter((p) => now - p[0] < 90); let vx = 0, vy = 0;
  if (coast && r.length > 1) { const ms = Math.max(16, now - r[0][0]); for (const p of r.slice(1)) { vx += p[1] / ms; vy += p[2] / ms; } }
  if (g.began) send("s", 0, 0, "e", Math.round(vx * 1000) / 1000, Math.round(vy * 1000) / 1000);
}

// MARK: Buttons. They act on touch, not release, and never take focus from the keyboard.

let repeat, repeatWait;
function stopRepeat() { clearTimeout(repeatWait); clearInterval(repeat); }
function hold(el, down, up) {
  let id = null;
  el.addEventListener("pointerdown", (e) => { e.preventDefault(); stayAwake(); if (id !== null) return; id = e.pointerId; el.classList.add("on"); down(e); });
  const end = (e) => { if (e.pointerId !== id) return; id = null; el.classList.remove("on"); if (up) up(e); };
  el.addEventListener("pointerup", end); el.addEventListener("pointercancel", end);
  el.addEventListener("touchstart", (e) => e.preventDefault(), { passive: false });
  el.addEventListener("mousedown", (e) => e.preventDefault());
  el.addEventListener("click", (e) => { if (e.detail === 0 && id === null) { down(e); if (up) up(e); } });    // VoiceOver, TalkBack
}
$$("[data-mouse]").forEach((b) => hold(b, () => { buzz(); press(+b.dataset.mouse); }, () => lift(+b.dataset.mouse)));
$$("[data-mod]").forEach((b) => hold(b, () => { buzz(); tapMod(b.dataset.mod); }));
$$("[data-key],[data-media],[data-slide]").forEach((b) => {
  const d = b.dataset, act = () => {
    if (d.key) { const m = useMods(); send("k", d.key, m); }
    if (d.media) send("a", d.media);
    if (d.slide) { send("p", d.slide); if (d.slide === "play" && !clock.on) clock.toggle(); if (d.slide === "end" && clock.on) clock.toggle(); }
  };
  hold(b, () => {
    buzz(d.slide ? 15 : 8); if (d.key) resetText(); act();
    if ("repeat" in d) { stopRepeat(); repeatWait = setTimeout(() => { repeat = setInterval(act, 80); }, 400); }
  }, stopRepeat);
});
$$("nav button").forEach((b) => b.addEventListener("click", () => { app.dataset.tab = b.dataset.tab; text.blur(); try { localStorage.setItem("tab", b.dataset.tab); } catch {} }));

// MARK: Slides

const clock = {
  on: false, from: 0, past: 0,
  ms() { return this.past + (this.on ? Date.now() - this.from : 0); },
  toggle() { if (this.on) this.past = this.ms(); this.on = !this.on; this.from = Date.now(); this.draw(); },
  reset() { this.past = 0; this.from = Date.now(); this.draw(); },
  draw() {
    const s = Math.floor(this.ms() / 1000), h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60;
    $("#time").textContent = (h ? h + ":" + String(m).padStart(2, "0") : m) + ":" + String(s % 60).padStart(2, "0");
    $("#time").classList.toggle("idle", !this.on);
  },
};
clock.draw(); setInterval(() => { if (clock.on) clock.draw(); }, 250);
$("#time").addEventListener("click", () => clock.toggle());
$("#reset").addEventListener("click", () => clock.reset());

const laser = $("#laser"); let beam = null;
function laserOff() { if (!beam) return; beam = null; laser.classList.remove("on"); send("l", 0); }
laser.addEventListener("touchstart", (e) => {
  e.preventDefault(); stayAwake(); if (beam) return;
  const t = e.changedTouches[0]; beam = [t.identifier, t.clientX, t.clientY]; laser.classList.add("on"); buzz(); send("l", 1);
}, { passive: false });
laser.addEventListener("touchmove", (e) => {
  e.preventDefault();
  for (const t of e.changedTouches) if (beam && t.identifier === beam[0]) { spot.add(t.clientX - beam[1], t.clientY - beam[2]); beam[1] = t.clientX; beam[2] = t.clientY; }
}, { passive: false });
for (const k of ["touchend", "touchcancel"]) laser.addEventListener(k, (e) => { for (const t of e.changedTouches) if (beam && t.identifier === beam[0]) laserOff(); });

// MARK: Typing. The phone keyboard writes into a hidden box and the difference goes to the Mac,
// so autocorrect, swipe typing, dictation, paste and Chinese input all work.

const FILL = "\u200b".repeat(24);          // something for the delete key to eat
let sentText = FILL, composing = false;
function resetText() { if (composing) return; sentText = FILL; if (text.value !== FILL) { text.value = FILL; } if (document.activeElement === text) text.setSelectionRange(FILL.length, FILL.length); }
function typed() {
  const now = [...text.value], was = [...sentText];
  let i = 0; while (i < now.length && i < was.length && now[i] === was[i]) i++;
  const gone = was.length - i, added = now.slice(i).filter((c) => c !== "\u200b").join("");
  if (gone) send("x", gone);
  if (added) {
    const m = Object.values(mods).some(Boolean) && [...added].length === 1 ? useMods() : "";
    if (m) send("k", added, m); else for (let o = 0; o < added.length; ) { let end = Math.min(added.length, o + 4000); if (/[\ud800-\udbff]/.test(added[end - 1])) end--; send("t", added.slice(o, end)); o = end; }
    if (m || added.includes("\n")) { sentText = text.value; return resetText(); }
  }
  sentText = text.value;
  if (!composing && (now.length < 6 || now.length > 600)) resetText();
}
text.addEventListener("compositionstart", () => { composing = true; });
text.addEventListener("compositionend", () => { composing = false; typed(); });
text.addEventListener("input", (e) => { if (composing && !android) return; typed(); });
text.addEventListener("keydown", (e) => {        // a Bluetooth keyboard on the phone
  const k = { Escape: "escape", Tab: "tab", ArrowLeft: "left", ArrowRight: "right", ArrowUp: "up", ArrowDown: "down" }[e.key];
  if (k && !composing) { e.preventDefault(); resetText(); send("k", k, useMods() + (e.shiftKey ? "s" : "") + (e.ctrlKey ? "c" : "") + (e.altKey ? "o" : "") + (e.metaKey ? "m" : "")); }
});
text.addEventListener("focus", () => { app.classList.add("typing"); resetText(); fit(); });
text.addEventListener("blur", () => { app.classList.remove("typing"); composing = false; for (const m in mods) mods[m] = 0; drawMods(); stopRepeat(); });
const kb = $("#kb");
kb.addEventListener("touchstart", (e) => { if (document.activeElement === text) e.preventDefault(); }, { passive: false });
kb.addEventListener("mousedown", (e) => e.preventDefault());
kb.addEventListener("touchend", (e) => { e.preventDefault(); document.activeElement === text ? text.blur() : text.focus({ preventScroll: true }); });
kb.addEventListener("click", () => { document.activeElement === text ? text.blur() : text.focus({ preventScroll: true }); });

// Keeps the page above the phone keyboard.
const vv = window.visualViewport;
function fit() {
  if (!vv) return;
  const up = app.classList.contains("typing") && innerHeight - vv.height > 80;
  app.style.height = up ? vv.height + "px" : ""; app.style.top = up ? vv.offsetTop + "px" : "";
}
if (vv) { vv.addEventListener("resize", fit); vv.addEventListener("scroll", fit); }
document.addEventListener("gesturestart", (e) => e.preventDefault());
document.addEventListener("contextmenu", (e) => e.preventDefault());

// MARK: Keep the screen on. The proper way needs https, so a tiny silent video plays instead.

let film;
function stayAwake() {
  if (!settings.awake) return;
  if (!film) {
    film = document.createElement("video");
    film.setAttribute("playsinline", ""); film.title = "Handset"; film.src = AWAKE;
    film.loop = true;
  }
  if (film.paused) film.play().catch(() => {});
}
document.addEventListener("touchend", stayAwake); document.addEventListener("click", stayAwake);

// MARK: Settings, kept on the Mac

function apply(s) {
  settings = s;
  $$("[data-set]").forEach((i) => { const v = s[i.dataset.set]; if (i.type === "checkbox") i.checked = v; else i.value = v; });
  text.setAttribute("autocorrect", s.autocorrect ? "on" : "off");
  if (!s.awake && film) film.pause();
}
$$("[data-set]").forEach((i) => i.addEventListener("input", () => {
  const v = i.type === "checkbox" ? i.checked : +i.value;
  send("set", i.dataset.set, v); apply({ ...settings, [i.dataset.set]: v });
}));
$("#gear").addEventListener("click", () => { text.blur(); $("#sheet").hidden = false; });
$("#done").addEventListener("click", () => { $("#sheet").hidden = true; });
$("#sheet").addEventListener("click", (e) => { if (e.target.id === "sheet") e.target.hidden = true; });
$("#again").addEventListener("click", () => Link.open());

try { const t = localStorage.getItem("tab"); if (["pad", "slides", "media"].includes(t)) app.dataset.tab = t; } catch {}
app.classList.add("off", "wait");
Link.open();

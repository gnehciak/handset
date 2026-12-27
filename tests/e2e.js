// Runs the built app in dry mode and drives the page with real touch events.
// PLAYWRIGHT=<path to playwright-core> SHOTS=<folder> node tests/e2e.js pad|keys|rest
// The parts are independent, each with its own app and port, so run them side by side.
const { chromium } = require(process.env.PLAYWRIGHT), { spawn } = require("child_process"), path = require("path"), fs = require("fs"), net = require("net");
const part = process.argv[2], port = 47850 + ["pad", "keys", "rest"].indexOf(part);
if (port < 47850) { console.log("pad, keys or rest?"); process.exit(2); }
const shots = process.env.SHOTS, bin = path.join(__dirname, "../build/Handset.app/Contents/MacOS/Handset");
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
(async () => {
  const p = spawn(bin, [], { env: { ...process.env, HANDSET_DRY: "1", HANDSET_PORT: String(port), HANDSET_KEYFILE: `${shots}/key-${part}`, ...(part === "rest" && { HANDSET_WINDOWSHOT: shots + "/window.png" }) } });
  let log = []; p.stdout.on("data", (d) => log.push(...d.toString().split("\n").filter(Boolean)));
  let fail = 0;
  const check = (name, ok, got) => { if (!ok) fail++; console.log(ok ? "ok  " : "FAIL", name, ok ? "" : JSON.stringify(got)); };
  const take = async (ms = 180) => { await sleep(ms); const l = log; log = []; return l; };
  let browser;
  try {
    for (let i = 0; i < 50 && !log.some((l) => l.startsWith("link http")); i++) await sleep(100);
    const link = log.find((l) => l.startsWith("link http")).slice(5).replace(/\/\/[^:]+/, "//127.0.0.1"); log = [];
    browser = await chromium.launch({ executablePath: "/Users/lkc-mini/.local/bin/chrome-noclone" });
    const open = async (url, o = {}) => {
      const ctx = await browser.newContext({ viewport: { width: 390, height: 760 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true, ...o });
      const pg = await ctx.newPage(); pg.on("pageerror", (e) => { fail++; console.log("PAGE ERROR", e.message); });
      await pg.goto(url); await sleep(500); return pg;
    };
    const pg = await open(link), cdp = await pg.context().newCDPSession(pg);
    check("connects", await pg.evaluate(() => document.querySelector("#app").classList.contains("live")), await pg.textContent("#why"));
    const T = (type, ...pts) => cdp.send("Input.dispatchTouchEvent", { type, touchPoints: pts.map(([x, y], id) => ({ x, y, id })) });
    const drag = async (from, d, n = 10) => { await T("touchStart", ...from); for (let i = 1; i <= n; i++) { await T("touchMove", ...from.map(([x, y], j) => [x + (d[j] || d[0])[0] * i / n, y + (d[j] || d[0])[1] * i / n])); await sleep(12); } };
    const sum = (l, k) => l.filter((x) => x.startsWith(k)).reduce((a, x) => { const q = x.split(" "); return [a[0] + +q[1], a[1] + +q[2]]; }, [0, 0]);
    let l;

    if (part === "pad") {
    await drag([[150, 300]], [[80, 40]]); await T("touchEnd"); l = await take();
    check("move", sum(l, "move")[0] > 60 && sum(l, "move")[1] > 25 && !l.some((x) => /down/.test(x)), l);
    await T("touchStart", [200, 300]); await T("touchEnd"); l = await take(); check("tap", l.join() === "down 0 x1 0,up 0 x1 0", l);
    await sleep(600);
    for (let i = 0; i < 2; i++) { await T("touchStart", [200, 300]); await T("touchEnd"); await sleep(60); }
    l = await take(); check("double tap", l.includes("down 0 x2 0"), l);
    await sleep(600);
    await T("touchStart", [200, 300]); await T("touchEnd"); await sleep(50); await drag([[200, 300]], [[60, 0]]); await T("touchEnd");
    l = await take(); check("tap and drag", l.filter((x) => x === "down 0 x1 0").length === 2 && l.some((x) => x.startsWith("drag")) && l.at(-1).startsWith("up 0"), l);
    await T("touchStart", [150, 300], [220, 300]); await T("touchEnd"); l = await take(); check("two finger tap", l[0]?.startsWith("down 1"), l);
    // Stamped 12 ms apart, so a busy Mac can't turn the flick into a slow drag.
    const t0 = Date.now() / 1000, S = (type, i, ys) => cdp.send("Input.dispatchTouchEvent", { type, timestamp: t0 + i * 0.012, touchPoints: ys.map((y, id) => ({ x: 150 + id * 70, y, id })) });
    await S("touchStart", 0, [450, 450]); for (let i = 1; i <= 14; i++) await S("touchMove", i, [450 - i * 11, 450 - i * 11]); await S("touchEnd", 15, []);
    l = await take(2200);
    check("scroll", sum(l, "scroll")[1] < -150 && l[0].includes("phase 1") && l.some((x) => x.includes("phase 4")) && l.some((x) => x.includes("momentum 1")) && l.at(-1).includes("momentum 3"), l.slice(-3));
    await drag([[120, 300], [200, 300], [280, 300]], [[-100, 0]]); await T("touchEnd"); l = await take(); check("three finger swipe", l.includes("key c+right") && l.filter((x) => x.startsWith("key ")).length === 1, l);
    await drag([[180, 300], [210, 300]], [[-60, 0], [60, 0]], 20); await T("touchEnd"); l = await take(); check("pinch", l.includes("key m+=") && !l.some((x) => x.startsWith("scroll")), l);
    }
    const at = async (s) => { const b = await pg.locator(s).boundingBox(); return [b.x + b.width / 2, b.y + b.height / 2]; };
    const lb = await at('[data-mouse="0"]');
    if (part === "pad") {
    await T("touchStart", lb); await sleep(40); await T("touchStart", lb, [200, 300]); for (let i = 1; i < 8; i++) { await T("touchMove", lb, [200 + i * 10, 300]); await sleep(12); } await T("touchEnd");
    l = await take(); check("button held, other finger drags", l[0] === "down 0 x1 0" && l.some((x) => x.startsWith("drag")) && l.at(-1).startsWith("up"), l);
    await pg.screenshot({ path: shots + "/pad.png" });

    }
    if (part === "keys") {
    await pg.locator("#kb").tap(); await sleep(150); log = [];
    check("keyboard opens", await pg.evaluate(() => document.activeElement.id === "text"));
    await pg.keyboard.type("Hi, ok?"); l = await take(); check("typing", l.filter((x) => x.startsWith("type")).map((x) => x.slice(5)).join("") === "Hi, ok?", l);
    await pg.keyboard.press("Backspace"); l = await take(); check("delete", l.filter((x) => x === "key delete").length === 1, l);
    for (let i = 0; i < 40; i++) await pg.keyboard.press("Backspace"); l = await take(); check("delete past the start", l.filter((x) => x === "key delete").length === 40, l.length);
    await pg.keyboard.press("Enter"); l = await take(); check("return", l.join() === "key return,keyup", l);
    await pg.evaluate(() => { const t = document.querySelector("#text"); t.value += "teh"; t.dispatchEvent(new Event("input")); }); await take();
    await pg.evaluate(() => { const t = document.querySelector("#text"); t.value = t.value.slice(0, -3) + "the "; t.dispatchEvent(new Event("input")); });
    l = await take(); check("autocorrect", l.filter((x) => x === "key delete").length === 2 && l.filter((x) => x.startsWith("type")).join() === "type h,type e,type  ", l);
    await cdp.send("Input.insertText", { text: "你好 👋🏽" }); l = await take(); check("Chinese and emoji", l.filter((x) => x.startsWith("type")).map((x) => x.slice(5)).join("") === "你好 👋🏽", l);
    await pg.locator('[data-mod="m"]').tap(); await pg.keyboard.type("c"); l = await take(); check("command c", l.join() === "mod 55 down,key m+c,keyup,mod 55 up", l);
    check("still focused", await pg.evaluate(() => document.activeElement.id === "text"));
    await pg.keyboard.type("c"); l = await take(); check("modifier lets go", l[0] === "type c", l);
    await pg.locator('[data-mod="s"]').tap(); await pg.locator('#keys [data-key="left"]').tap(); l = await take(); check("shift left", l.includes("key s+left"), l);
    await pg.locator('[data-mod="m"]').tap(); await pg.setViewportSize({ width: 390, height: 430 }); await sleep(100); await pg.screenshot({ path: shots + "/typing.png" });
    await pg.setViewportSize({ width: 390, height: 760 }); await pg.locator("#kb").tap(); await sleep(100); log = [];

    }
    if (part === "rest") {
    await pg.locator('nav [data-tab="slides"]').tap();
    await pg.locator('[data-slide="next"]').tap(); l = await take(); check("next slide", l.join() === "key right,keyup", l);
    await pg.locator('[data-slide="play"]').tap(); l = await take(1200); check("play", l.some((x) => x.startsWith("key ")), l);
    const la = await at("#laser"); await drag([la], [[50, 20]]); await pg.screenshot({ path: shots + "/slides.png" }); await T("touchEnd"); l = await take(); check("laser", l[0] === "laser on" && l.includes("laser move") && l.at(-1) === "laser off", l);
    await pg.locator('nav [data-tab="media"]').tap(); await pg.locator('[data-media="volup"]').tap(); l = await take(); check("volume", l.join() === "media volup", l);
    await pg.screenshot({ path: shots + "/media.png" });
    await pg.locator("#gear").tap(); await sleep(100); await pg.screenshot({ path: shots + "/settings.png" }); await pg.locator("#done").tap();

    // Dropping out mid-drag lets the button go.
    await pg.locator('nav [data-tab="pad"]').tap(); log = [];
    await T("touchStart", lb); await sleep(80); await pg.context().close(); l = await take(400); check("drop releases button", l.join() === "down 0 x1 0,up 0 x1 0", l);

    const bad = await open(link.replace(/#.*/, "#AAAAAAAAAAAAAAAAAAAAAA")); check("wrong key refused", (await bad.textContent("#why")) === "Scan the code on your Mac" && await bad.evaluate(() => !document.querySelector("#app").classList.contains("live")));
    await bad.screenshot({ path: shots + "/refused.png" });
    for (const u of ["/../key", "/app.js/../../x", "/nope"]) { const r = await new Promise((ok) => { const s = net.connect(+new URL(link).port, "127.0.0.1", () => s.write(`GET ${u} HTTP/1.1\r\n\r\n`)); s.once("data", (d) => ok(d.toString().split("\r\n")[0])); }); check("404 " + u, r.includes("404"), r); }
    const dark = await open(link, { colorScheme: "dark", viewport: { width: 760, height: 360 } });
    for (const t of ["slides", "media", "pad"]) { await dark.locator(`nav [data-tab="${t}"]`).tap(); await dark.screenshot({ path: `${shots}/land-${t}.png` }); }
    p.kill(); await sleep(700); await dark.locator('#why').waitFor(); check("shows when the Mac goes", await dark.evaluate(() => document.querySelector("#app").classList.contains("off")));
    }
  } catch (e) { fail++; console.log("ERROR", e); } finally { if (browser) await browser.close(); p.kill("SIGKILL"); }
  console.log(fail ? fail + " failed" : "all passed"); process.exit(fail ? 1 : 0);
})();

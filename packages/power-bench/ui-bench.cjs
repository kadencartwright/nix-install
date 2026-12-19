// Chromium responsiveness proxy. All input is generated inside a disposable
// browser context; nothing from the user's profile or session is read.
// Usage: ui-bench [seconds=60] [display Hz=60]
// Env: HEADLESS=1 (harness check only, not a valid latency result),
//      CHROMIUM=<binary>, PLAYWRIGHT=<playwright-core dir>,
//      DUTY=<active s>:<idle s> alternates input bursts with idle reading (no
//      input, no rAF loop) for the same total time; latency comes from bursts.
//      BURST=1 adds a fixed JS + layout task (an app "action") on the first
//      input after each idle gap (cold: CPU has clocked down) and every 2 s
//      while active (warm). Reports task duration and input-to-frame time.
"use strict";
const { chromium } = require(process.env.PLAYWRIGHT || "playwright-core");
const { setTimeout: sleep } = require("node:timers/promises");

function summarize(samples) {
  samples.sort((a, b) => a - b);
  const q = p => (samples.length ? samples[Math.max(0, Math.ceil(samples.length * p) - 1)] : null);
  return { count: samples.length, p50: q(0.5), p95: q(0.95), p99: q(0.99), max: q(1) };
}

async function run() {
  const seconds = Number(process.argv[2] || 60);
  const hz = Number(process.argv[3] || 60);
  if (!Number.isInteger(seconds) || seconds < 1 || !(hz >= 30 && hz <= 360))
    throw Error("Usage: ui-bench [seconds] [display Hz]");
  const headless = process.env.HEADLESS === "1";
  const burst = process.env.BURST === "1";
  const duty = process.env.DUTY ? process.env.DUTY.split(":").map(Number) : null;
  if (duty && !(duty.length === 2 && duty.every(n => Number.isInteger(n) && n >= 0) && duty[0] > 0))
    throw Error("DUTY must be <active s>:<idle s>, e.g. 15:45");
  const browser = await chromium.launch({
    executablePath: process.env.CHROMIUM || undefined,
    headless,
    chromiumSandbox: !headless,
    // Default GPU selection: never force a render node or DRI_PRIME.
    args: headless ? [] : ["--ozone-platform=wayland"],
  });
  try {
    const page = await browser.newPage({ viewport: { width: 1120, height: 720 } });
    await page.setContent(`
      <style>
        body { margin:0; font:18px system-ui; color:#d5dce9; background:#171b25 }
        input { position:fixed; top:12px; left:3%; width:94%; font:24px monospace }
        article { margin:12px 5%; padding:18px; background:#252d3d; border-radius:8px }
        b { color:#a5c9ff }
      </style>
      <input aria-label="Generated test input"><main></main>`);
    await page.evaluate(() => {
      document.querySelector("main").innerHTML = Array.from({ length: 1200 }, (_, i) =>
        `<article><b>Revision ${i}</b><p>Render a scrollable document while editing.
        Check the timing of the next animation frame after each input.</p></article>`).join("");
      const field = document.querySelector("input");
      field.focus();
      let last, previousY = scrollY;
      const keys = [], wheels = [], bursts = [];
      window.begin = () => {
        last = undefined;
        keys.length = wheels.length = bursts.length = 0;
        window.stats = { frames: [], key: [], wheel: [], burst: [], interrupted: !document.hasFocus() };
      };
      // Fixed CPU + style/layout work, standing in for an app action.
      const articles = document.querySelector("main").children;
      function work(seed) {
        let a = seed;
        for (let i = 1; i < 2500000; i++) a += Math.sqrt(i) * Math.sin(i);
        for (let k = 0; k < 300; k++) articles[k].lastChild.textContent = `Edited ${k} ${a.toFixed(3)}`;
        void document.body.offsetHeight;
        return a;
      }
      window.addEventListener("blur", () => { if (window.stats) stats.interrupted = true; });
      document.addEventListener("visibilitychange", () => {
        if (window.stats && document.hidden) stats.interrupted = true;
      });
      field.onkeydown = event => {
        if (event.key === "b" || event.key === "c") {
          event.preventDefault();
          const start = performance.now();
          work(start);
          bursts.push({ t: event.timeStamp, work: performance.now() - start, cold: event.key === "c" });
          return;
        }
        if (field.value.length >= 64) field.value = "";
        keys.push(event.timeStamp);
      };
      window.addEventListener("wheel", event => wheels.push(event.timeStamp), { passive: true });
      let paused = false;
      window.pause = () => { paused = true; };
      window.resume = () => {
        paused = false;
        last = undefined; // never count the idle gap as a frame interval
        previousY = scrollY;
        requestAnimationFrame(frame);
      };
      function frame(stamp) {
        if (paused) return;
        if (window.stats) {
          const now = performance.now();
          if (last !== undefined) stats.frames.push(stamp - last);
          last = stamp;
          for (const t of keys.splice(0)) stats.key.push(now - t);
          for (const b of bursts.splice(0)) stats.burst.push({ raf: now - b.t, work: b.work, cold: b.cold });
          if (scrollY !== previousY) for (const t of wheels.splice(0)) stats.wheel.push(now - t);
        }
        previousY = scrollY;
        requestAnimationFrame(frame);
      }
      requestAnimationFrame(frame);
    });
    await page.mouse.move(540, 420);
    // Fixed 8 Hz cadence; overruns are reported, never silently shortened.
    // Returns elapsed ms and the number of burst keys sent (they replace "x").
    async function drive(n, cold = false) {
      const start = performance.now();
      let sent = 0;
      for (let i = 0; i < n; i++) {
        const key = burst && cold && i === 0 ? "c" : burst && i % 16 === 8 ? "b" : "x";
        if (key !== "x") sent++;
        await page.keyboard.press(key);
        await page.mouse.wheel(0, Math.floor(i / 80) % 2 ? -96 : 96);
        await sleep(Math.max(0, start + (i + 1) * 125 - performance.now()));
      }
      return { took: performance.now() - start, sent };
    }
    await drive(40); // 5 s warm-up
    await page.evaluate(() => window.begin());
    const started = Date.now();
    let count = 0, elapsed = 0, bursts = 0;
    if (!duty) {
      count = seconds * 8;
      const r = await drive(count);
      elapsed = r.took;
      bursts = r.sent;
    } else {
      const [active, idle] = duty;
      let left = seconds, slip = 0, first = true;
      while (left > 0) {
        const span = Math.min(active, left);
        const r = await drive(span * 8, !first); // cold burst only after an idle gap
        first = false;
        count += span * 8;
        bursts += r.sent;
        slip += r.took - span * 1000;
        left -= span;
        const rest = Math.min(idle, left);
        if (rest > 0) {
          await page.evaluate(() => window.pause());
          await sleep(rest * 1000);
          await page.evaluate(() => window.resume());
          left -= rest;
        }
      }
      elapsed = seconds * 1000 + slip;
    }
    const { frames, key, wheel, burst: done, interrupted } = await page.evaluate(() => window.stats);
    const missed = frames.reduce((sum, dt) => sum + Math.max(0, Math.round((dt * hz) / 1000) - 1), 0);
    const valid = !headless && !interrupted && frames.length > 0 && key.length === count - bursts && done.length === bursts &&
      wheel.length === count && elapsed < seconds * 1050;
    console.log(JSON.stringify({
      kind: "ui-bench-proxy",
      started, elapsed_ms: Math.round(elapsed), browser: browser.version(), headless, hz,
      duty: duty ? { active_s: duty[0], idle_s: duty[1] } : null,
      valid, interrupted, expected_inputs_each: count,
      frame_ms: summarize(frames), key_to_raf_ms: summarize(key),
      wheel_to_scroll_raf_ms: summarize(wheel), estimated_dropped: missed,
      ...(burst ? {
        burst_work_ms: summarize(done.map(b => b.work)),
        burst_to_raf_ms: summarize(done.map(b => b.raf)),
        cold_burst_to_raf_ms: summarize(done.filter(b => b.cold).map(b => b.raf)),
        warm_burst_to_raf_ms: summarize(done.filter(b => !b.cold).map(b => b.raf)),
      } : {}),
      estimated_drop_pct: frames.length ? (100 * missed) / (frames.length + missed) : null,
    }));
    if (!valid && !headless) process.exitCode = 1;
  } finally {
    await browser.close();
  }
}
run().catch(error => { console.error(error); process.exitCode = 1; });

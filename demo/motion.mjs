// Motion graphics for the demo video, written as code: each animated card is an HTML page with
// CSS animations, rendered frame by frame in Chromium (Playwright) and encoded with ffmpeg. The
// app takes are composited onto an animated stage, window on the left and the scene's title,
// caption and callout on the right, and the assembler cross-fades between clips.
//
// Rendering is deterministic: every animation on the page is paused and seeked to each frame's
// time before the screenshot, and pages can define window.seek(t) for anything CSS can't do
// (the typed command). No timers run, so slow machines produce the same frames.

import { spawn } from 'node:child_process';
import { join } from 'node:path';
import { writeEvents } from './audio.mjs';
import { run } from './lib.mjs';

export const W = 1920;
export const H = 1080;
export const FPS = 30;

/** Where the app window sits on the stage. Its aspect matches the recorder's 500×860 window. */
export const BOX = { x: 250, y: 40, w: 582, h: 1000, radius: 14 };
/** The text column to the right of the window. */
const SIDE = { x: BOX.x + BOX.w + 110, w: W - (BOX.x + BOX.w + 110) - 150 };

const SANS = `-apple-system, BlinkMacSystemFont, 'Segoe UI', Inter, Roboto, 'Helvetica Neue', Arial, sans-serif`;
const MONO = `ui-monospace, SFMono-Regular, Menlo, Consolas, 'DejaVu Sans Mono', monospace`;
// The app's own sky blue (Palette.sky) leads; a deeper blue is the second glow.
const C = {
  bg: '#0b1220',
  text: '#f4f4f5',
  dim: '#a1a1aa',
  faint: '#71717a',
  accent: '#4fb3e8',
  accent2: '#818cf8',
  ok: '#4ade80',
};

const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');

/** The app icon's power symbol, as SVG. */
const POWER = (size, stroke = '#fff') => `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none"
  stroke="${stroke}" stroke-width="2.4" stroke-linecap="round"><path d="M12 3v8"/><path d="M6.3 6.6a8 8 0 1 0 11.4 0"/></svg>`;

/** The shared backdrop: dark, two slow-drifting colour glows and a faint dot grid. 10s loop. */
const BACKDROP_CSS = `
  * { box-sizing: border-box; }
  html, body { margin: 0; width: ${W}px; height: ${H}px; overflow: hidden; background: ${C.bg};
    color: ${C.text}; font-family: ${SANS}; -webkit-font-smoothing: antialiased; }
  .backdrop { position: absolute; inset: 0; overflow: hidden; }
  .glow { position: absolute; border-radius: 50%; filter: blur(120px); opacity: .5; }
  .g1 { width: 900px; height: 900px; left: -200px; top: -300px; background: #0369a1;
    animation: drift1 10s ease-in-out infinite; }
  .g2 { width: 800px; height: 800px; right: -250px; bottom: -350px; background: #4338ca;
    animation: drift2 10s ease-in-out infinite; }
  .grid { position: absolute; inset: 0; opacity: .22;
    background-image: radial-gradient(#ffffff22 1.2px, transparent 1.2px); background-size: 36px 36px; }
  @keyframes drift1 { 0%,100% { transform: translate(0,0) scale(1); } 50% { transform: translate(260px,140px) scale(1.15); } }
  @keyframes drift2 { 0%,100% { transform: translate(0,0) scale(1.1); } 50% { transform: translate(-240px,-120px) scale(.95); } }
  @keyframes up { from { opacity: 0; transform: translateY(40px); } to { opacity: 1; transform: none; } }
  @keyframes fade { from { opacity: 0; } to { opacity: 1; } }
  @keyframes pop { 0% { opacity: 0; transform: scale(.85); } 70% { opacity: 1; transform: scale(1.04); } 100% { opacity: 1; transform: none; } }
  @keyframes slideIn { from { opacity: 0; transform: translateX(-80px); } to { opacity: 1; transform: none; } }
  @keyframes reveal { from { clip-path: inset(0 0 100% 0); transform: translateY(30px); } to { clip-path: inset(0 0 0 0); transform: none; } }
  @keyframes grow { from { transform: scaleX(0); } to { transform: scaleX(1); } }
  @keyframes blink { 0%,49% { opacity: 1; } 50%,100% { opacity: 0; } }
`;

const page = (body, { css = '', script = '' } = {}) => `<!doctype html><html><head><meta charset="utf-8"><style>${BACKDROP_CSS}${css}</style></head>
<body><div class="backdrop"><div class="glow g1"></div><div class="glow g2"></div><div class="grid"></div></div>${body}
<script>${script}</script></body></html>`;

const anim = (name, delay, dur = 0.6, ease = 'cubic-bezier(.2,.8,.2,1)') =>
  `animation: ${name} ${dur}s ${ease} ${delay}s both;`;

/**
 * Render an HTML page to an MP4, frame by frame. Pauses every animation, then for each frame sets
 * its currentTime (and calls window.seek(t) if the page has one) before taking the screenshot.
 */
export async function renderHtml(browser, html, seconds, out) {
  const p = await browser.newPage({ viewport: { width: W, height: H } });
  try {
    await p.setContent(html, { waitUntil: 'load' });
    await p.evaluate(() => document.fonts.ready);
    const ff = spawn(
      'ffmpeg',
      ['-y', '-loglevel', 'error', '-f', 'image2pipe', '-framerate', String(FPS), '-c:v', 'png', '-i', '-',
        '-c:v', 'libx264', '-preset', 'medium', '-crf', '18', '-pix_fmt', 'yuv420p', '-an', out],
      { stdio: ['pipe', 'ignore', 'inherit'] },
    );
    const done = new Promise((resolve, reject) => {
      ff.on('error', reject);
      ff.on('close', (code) => (code === 0 ? resolve() : reject(new Error(`ffmpeg exited with ${code} rendering ${out}`))));
    });
    const frames = Math.round(seconds * FPS);
    for (let f = 0; f < frames; f++) {
      await p.evaluate((t) => {
        for (const a of document.getAnimations()) {
          a.pause();
          a.currentTime = t * 1000;
        }
        if (typeof window.seek === 'function') window.seek(t);
      }, f / FPS);
      const png = await p.screenshot({ type: 'png' });
      if (!ff.stdin.write(png)) await new Promise((r) => ff.stdin.once('drain', r));
    }
    ff.stdin.end();
    await done;
    return out;
  } finally {
    await p.close();
  }
}

/** Screenshot a static page (transparent where the page has no background). */
async function renderStill(browser, html, out, { width = W, height = H, transparent = true } = {}) {
  const p = await browser.newPage({ viewport: { width, height } });
  try {
    await p.setContent(html, { waitUntil: 'load' });
    await p.evaluate(() => document.fonts.ready);
    await p.screenshot({ path: out, omitBackground: transparent });
    return out;
  } finally {
    await p.close();
  }
}

const overlayPage = (body, css = '') => `<!doctype html><html><head><meta charset="utf-8"><style>
  * { box-sizing: border-box; }
  html, body { margin: 0; width: ${W}px; height: ${H}px; background: transparent; font-family: ${SANS};
    color: ${C.text}; -webkit-font-smoothing: antialiased; }
  .side { position: absolute; left: ${SIDE.x}px; width: ${SIDE.w}px; }
  ${css}
</style></head><body>${body}</body></html>`;

// ── stage assets (rendered once per build) ────────────────────────────────────────────────

/** 10-second seamless loop of the backdrop, with a soft shadow where the window will sit. */
export function backdropLoop(browser, out) {
  const shadow = `<div style="position:absolute;left:${BOX.x}px;top:${BOX.y}px;width:${BOX.w}px;height:${BOX.h}px;
    border-radius:${BOX.radius}px;box-shadow:0 30px 90px #000c, 0 0 0 1px #ffffff1a, 0 0 60px #4fb3e833"></div>`;
  return renderHtml(browser, page(shadow), 10, out);
}

/** White rounded rectangle on black, the size of the window: the alpha mask for its corners. */
export function boxMask(browser, out) {
  return renderStill(
    browser,
    `<!doctype html><html><body style="margin:0;background:#000"><div style="width:${BOX.w}px;height:${BOX.h}px;
      border-radius:${BOX.radius}px;background:#fff"></div></body></html>`,
    out,
    { width: BOX.w, height: BOX.h, transparent: false },
  );
}

/** The scene's text beside the window: number, title, one line of what it shows, and a note that the state is scripted. */
export function captionStill(browser, { index, total, title, caption }, out) {
  return renderStill(
    browser,
    overlayPage(
      `<div class="side" style="top:250px;display:flex;flex-direction:column;gap:26px">
        <div style="font-family:${MONO};font-size:26px;color:${C.accent};letter-spacing:.08em">${String(index).padStart(2, '0')} / ${String(total).padStart(2, '0')}</div>
        <div style="font-size:84px;font-weight:800;letter-spacing:-.02em;line-height:1.02">${esc(title)}</div>
        <div style="font-size:38px;line-height:1.35;color:${C.dim}">${esc(caption)}</div>
      </div>
      <div class="side" style="bottom:60px;font-size:22px;color:${C.faint}">The real app's interface, driven by a script; nothing was installed or downloaded for this video.</div>`,
    ),
    out,
  );
}

/** Callout under the caption once the payoff is on screen: what the app did. */
export function calloutStill(browser, text, out) {
  return renderStill(
    browser,
    overlayPage(
      `<div class="side" style="top:640px"><div style="display:inline-flex;align-items:center;gap:20px;padding:20px 30px;
        border-radius:22px;background:#0f2a1cf2;border:1px solid #4ade8066;box-shadow:0 10px 40px #0009;font-size:34px;line-height:1.3">
        <span style="display:inline-flex;width:44px;height:44px;border-radius:50%;background:${C.ok};color:#052e16;
          align-items:center;justify-content:center;font-weight:800;font-size:28px;flex:none">✓</span>
        <span style="font-weight:600">${esc(text)}</span>
      </div></div>`,
    ),
    out,
  );
}

/**
 * Put an app take on the stage: animated backdrop, rounded corners, the caption sliding in at the
 * start and the callout landing at `calloutAt` seconds. `clicks` are take times of pointer clicks.
 */
export async function compositeTake({ take, out, backdrop, mask, caption, callout, calloutAt, clicks = [] }) {
  const D = await duration(take);
  const T = Math.min(calloutAt ?? D - 2.5, D - 1.5);
  const inputs = ['-stream_loop', '-1', '-i', backdrop, '-i', take, '-loop', '1', '-i', mask, '-loop', '1', '-i', caption];
  if (callout) inputs.push('-loop', '1', '-i', callout);
  // Slide up by 24px while fading in over `d` seconds starting at `st`.
  const slide = (st, d) => `'if(lt(t,${st}),24,if(lt(t,${st + d}),24*(1-(t-${st})/${d}),0))'`;
  const f = (n) => Number(n).toFixed(3);
  const graph = [
    `[1:v]scale=${BOX.w}:${BOX.h}:force_original_aspect_ratio=decrease:flags=lanczos,pad=${BOX.w}:${BOX.h}:(ow-iw)/2:(oh-ih)/2:color=#ececec,fps=${FPS},format=rgba[take]`,
    `[2:v]format=gray,scale=${BOX.w}:${BOX.h}[mask]`,
    `[take][mask]alphamerge[rounded]`,
    `[0:v][rounded]overlay=${BOX.x}:${BOX.y}[s0]`,
    `[3:v]format=rgba,fade=t=in:st=0.2:d=0.5:alpha=1[cap]`,
    `[s0][cap]overlay=0:${slide(0.2, 0.5)}[s1]`,
  ];
  if (callout) {
    graph.push(
      `[4:v]format=rgba,fade=t=in:st=${f(T)}:d=0.4:alpha=1[co]`,
      `[s1][co]overlay=0:${slide(Number(f(T)), 0.4)},format=yuv420p[v]`,
    );
  } else {
    graph.push(`[s1]format=yuv420p[v]`);
  }
  await run('ffmpeg', [
    '-y', '-loglevel', 'error', ...inputs, '-filter_complex', graph.join(';'), '-map', '[v]',
    '-t', D.toFixed(2), '-r', String(FPS), '-c:v', 'libx264', '-preset', 'medium', '-crf', '18', '-an', out,
  ]);
  writeEvents(out, [...clicks.map((t) => ({ t, type: 'tick' })), ...(callout ? [{ t: T, type: 'chime' }] : [])]);
  return { out, duration: D, calloutAt: T };
}

/**
 * Cold open: a quick montage of each scene's payoff (a still of the window, pushing in) with one
 * punchy word, before the intro. shots = [{ image, word }].
 */
export function hookCard(browser, shots, out, per = 1.3) {
  const shot = (s, i) => `<div class="shot" style="animation:show ${per}s linear ${i * per}s;">
      <div class="stage" style="animation:push ${per}s cubic-bezier(.2,.7,.3,1) ${i * per}s;">
        <img src="data:image/png;base64,${s.image}" style="width:100%;height:100%;object-fit:cover;background:#ececec">
      </div>
      <div class="shade"></div>
      <div class="word" style="animation:wordIn .45s cubic-bezier(.2,.8,.2,1) ${i * per + 0.12}s both">${esc(s.word)}</div>
    </div>`;
  writeEvents(out, shots.map((_, i) => ({ t: i * per + 0.1, type: 'impact' })));
  return renderHtml(
    browser,
    page(shots.map(shot).join(''), {
      css: `
      .shot { position: absolute; inset: 0; opacity: 0; }
      @keyframes show { from, to { opacity: 1; } }
      .stage { position: absolute; left: ${BOX.x}px; top: ${BOX.y}px; width: ${BOX.w}px; height: ${BOX.h}px;
        border-radius: ${BOX.radius}px; overflow: hidden; box-shadow: 0 30px 90px #000c; transform-origin: 50% 30%; }
      @keyframes push { from { transform: scale(1.02); } to { transform: scale(1.12); } }
      .shade { position: absolute; inset: 0; background: linear-gradient(90deg, transparent 40%, #0b1220ee 62%); }
      .word { position: absolute; left: ${SIDE.x}px; top: 50%; transform: translateY(-50%); font-size: 170px; font-weight: 800;
        letter-spacing: -.03em; line-height: 1; color: #fff; text-shadow: 0 10px 40px #000; }
      @keyframes wordIn { from { opacity: 0; transform: translateY(calc(-50% + 50px)) scale(.96); } to { opacity: 1; transform: translateY(-50%); } }
    `,
    }),
    shots.length * per,
    out,
  );
}

// ── animated cards ────────────────────────────────────────────────────────────────────────

export function introCard(browser, { title, tagline, chips }, out, seconds = 4.5) {
  writeEvents(out, [{ t: 0.05, type: 'pop' }, ...chips.map((_, i) => ({ t: 1.5 + i * 0.18, type: 'pop' }))]);
  const letters = [...title]
    .map((ch, i) => `<span style="display:inline-block;white-space:pre;${anim('up', 0.15 + i * 0.035, 0.6)}">${esc(ch)}</span>`)
    .join('');
  const chipsHtml = chips
    .map(
      (c, i) => `<span style="${anim('pop', 1.5 + i * 0.18, 0.5)}display:inline-block;padding:14px 26px;border-radius:999px;
        background:#ffffff10;border:1px solid #ffffff24;font-size:30px;color:${C.text}">${esc(c)}</span>`,
    )
    .join('');
  return renderHtml(
    browser,
    page(`<div style="position:absolute;inset:0;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:34px">
      <div style="${anim('pop', 0, 0.6)}width:128px;height:128px;border-radius:30px;display:flex;align-items:center;justify-content:center;
        background:linear-gradient(160deg,#1e3a5f,#0b1a30);box-shadow:0 20px 60px #4fb3e855, inset 0 0 0 1px #ffffff1f">${POWER(76, C.accent)}</div>
      <div style="font-size:132px;font-weight:800;letter-spacing:-.03em;line-height:1">${letters}</div>
      <div style="${anim('up', 0.9, 0.7)}font-size:44px;color:${C.dim}">${esc(tagline)}</div>
      <div style="display:flex;gap:18px;margin-top:18px">${chipsHtml}</div>
    </div>`),
    seconds,
    out,
  );
}

export function sceneCard(browser, { index, total, title, caption }, out, seconds = 2.6) {
  const segs = Array.from({ length: total }, (_, i) => {
    const fill =
      i + 1 < index
        ? `<div style="position:absolute;inset:0;background:${C.accent}"></div>`
        : i + 1 === index
          ? `<div style="position:absolute;inset:0;background:${C.accent};transform-origin:left;${anim('grow', 0.3, 1.2, 'ease-out')}"></div>`
          : '';
    return `<div style="position:relative;width:120px;height:6px;border-radius:3px;background:#ffffff1c;overflow:hidden">${fill}</div>`;
  }).join('');
  return renderHtml(
    browser,
    page(`<div style="position:absolute;left:220px;right:200px;top:0;bottom:0;display:flex;align-items:center;gap:80px">
      <div style="${anim('slideIn', 0, 0.7)}font-size:300px;font-weight:800;line-height:1;letter-spacing:-.05em;
        background:linear-gradient(160deg,${C.accent},${C.accent2});-webkit-background-clip:text;color:transparent">${String(index).padStart(2, '0')}</div>
      <div style="display:flex;flex-direction:column;gap:26px">
        <div style="${anim('fade', 0.1, 0.5)}font-size:28px;letter-spacing:.16em;text-transform:uppercase;color:${C.accent}">Step ${index} of ${total}</div>
        <div style="${anim('reveal', 0.15, 0.7)}font-size:104px;font-weight:800;letter-spacing:-.02em;line-height:1.02">${esc(title)}</div>
        <div style="${anim('up', 0.4, 0.6)}font-size:40px;color:${C.dim};line-height:1.35;max-width:1300px">${esc(caption)}</div>
      </div>
    </div>
    <div style="position:absolute;left:0;right:0;bottom:90px;display:flex;justify-content:center;gap:14px">${segs}</div>`),
    seconds,
    out,
  );
}

export function outroCard(browser, { heading, command, url, chips }, out, seconds = 6) {
  const typeStart = 0.6;
  const typeEnd = 2.4;
  writeEvents(out, [{ t: typeStart, type: 'typing', until: typeEnd }, ...chips.map((_, i) => ({ t: 2.8 + i * 0.12, type: 'pop' }))]);
  const chipsHtml = chips
    .map(
      (c, i) => `<span style="${anim('pop', 2.8 + i * 0.12, 0.45)}display:inline-block;padding:10px 22px;border-radius:999px;
        background:#ffffff10;border:1px solid #ffffff24;font-size:26px;color:${C.dim}">${esc(c)}</span>`,
    )
    .join('');
  return renderHtml(
    browser,
    page(
      `<div style="position:absolute;inset:0;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:40px">
      <div style="${anim('up', 0, 0.6)}font-size:30px;letter-spacing:.16em;text-transform:uppercase;color:${C.accent}">${esc(heading)}</div>
      <div style="${anim('pop', 0.15, 0.5)}font-family:${MONO};font-size:40px;padding:34px 46px;border-radius:18px;background:#0f172aee;
        border:1px solid #ffffff1f;box-shadow:0 30px 90px #000c;min-width:1400px">
        <span style="color:${C.ok}">$ </span><span id="cmd"></span><span style="color:${C.accent};animation:blink 1s step-end infinite">▍</span>
      </div>
      <div style="${anim('up', 2.5, 0.6)}font-size:48px;font-weight:700">${esc(url)}</div>
      <div style="display:flex;flex-wrap:wrap;justify-content:center;gap:14px;max-width:${W - 80}px">${chipsHtml}</div>
    </div>`,
      {
        script: `const full = ${JSON.stringify(command)};
        window.seek = (t) => {
          const k = Math.max(0, Math.min(1, (t - ${typeStart}) / ${typeEnd - typeStart}));
          document.getElementById('cmd').textContent = full.slice(0, Math.round(k * full.length));
        };`,
      },
    ),
    seconds,
    out,
  );
}

// ── assembly ──────────────────────────────────────────────────────────────────────────────

export const duration = async (file) =>
  Number(await run('ffprobe', ['-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', file]));

/**
 * Join clips with cross-fades. `clips` is [{ file, transition }] where transition is the xfade
 * type used to enter that clip. Offsets come from each clip's measured duration.
 */
export async function crossfade(clips, out, { fade = 0.5 } = {}) {
  const durs = [];
  for (const c of clips) durs.push(await duration(c.file));
  const inputs = clips.flatMap((c) => ['-i', c.file]);
  const graph = [];
  let prev = '[0:v]';
  let offset = 0;
  for (let i = 1; i < clips.length; i++) {
    offset += durs[i - 1] - fade;
    const label = i === clips.length - 1 ? '[v]' : `[x${i}]`;
    graph.push(`${prev}[${i}:v]xfade=transition=${clips[i].transition ?? 'fade'}:duration=${fade}:offset=${offset.toFixed(3)}${label}`);
    prev = label;
  }
  if (clips.length === 1) graph.push('[0:v]null[v]');
  const starts = durs.map((_, i) => durs.slice(0, i).reduce((a, d) => a + d - fade, 0));
  await run('ffmpeg', [
    '-y', '-loglevel', 'error', ...inputs, '-filter_complex', graph.join(';'), '-map', '[v]',
    '-c:v', 'libx264', '-preset', 'medium', '-crf', '20', '-pix_fmt', 'yuv420p', '-movflags', '+faststart', '-an', out,
  ]);
  return { duration: await duration(out), starts };
}

export const stagePaths = (workDir) => ({
  backdrop: join(workDir, 'stage-backdrop.mp4'),
  mask: join(workDir, 'stage-mask.png'),
});

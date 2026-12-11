// Records the demo video: demo/.out/local-llm-switch-demo.mp4.
//
// 1. `swift run switch-demo` renders the real app views with scripted state and captures frames
//    (see macos/Sources/SwitchDemo/main.swift). Each scene's frames become a take.
// 2. Each take goes on the animated stage with its title, caption and callout (motion.mjs).
// 3. Cold open, intro, scene cards and outro are rendered in Chromium; everything is cross-faded
//    and the synthesized soundtrack (audio.mjs) goes underneath.
//
// Flags: --only setup,power   re-record those scenes, then re-assemble from all clips
//        --rebuild            redo graphics and composites from existing frames (no Swift run)
//        --assemble           only re-assemble the existing clips

import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { chromium } from 'playwright';
import { readEvents, soundtrack } from './audio.mjs';
import { ensureDir, onPath, outDir, parseArgs, repo, run } from './lib.mjs';
import {
  backdropLoop, boxMask, calloutStill, captionStill, compositeTake, crossfade, hookCard, introCard,
  outroCard, sceneCard, stagePaths,
} from './motion.mjs';
import { INTRO, OUTRO, SCENES } from './scenes.mjs';

const opts = parseArgs(process.argv.slice(2));
const only = typeof opts.only === 'string' ? opts.only.split(',') : null;
const workDir = ensureDir(join(outDir, 'work'));
const framesDir = ensureDir(join(workDir, 'frames'));
const clipsDir = ensureDir(join(outDir, 'clips'));

const numbered = SCENES.map((s, i) => ({ ...s, index: i + 1, order: String((i + 1) * 10).padStart(2, '0') }));
const total = numbered.length;
const takePath = (s) => join(workDir, `${s.id}-take.mp4`);
const metaPath = (s) => join(framesDir, `${s.id}.json`);

/** Run the Swift recorder for these scenes, then turn each scene's frames into a 30 fps take. */
async function recordApp(scenes) {
  console.log(`● app takes: ${scenes.map((s) => s.id).join(', ')}…`);
  await run('swift', ['build', '-c', 'release', '--product', 'switch-demo'], { cwd: join(repo, 'macos'), stdio: ['ignore', 'ignore', 'inherit'] });
  await run('swift', ['run', '-c', 'release', 'switch-demo', framesDir, ...scenes.map((s) => s.id)], {
    cwd: join(repo, 'macos'), stdio: ['ignore', 'inherit', 'inherit'],
  });
  for (const s of scenes) await encodeTake(s);
}

/** The recorder's frames carry their real durations (frames.txt); resample them to a steady 30 fps. */
function encodeTake(s) {
  return run('ffmpeg', [
    '-y', '-loglevel', 'error', '-f', 'concat', '-safe', '0', '-i', join(framesDir, s.id, 'frames.txt'),
    '-vf', 'fps=30,format=yuv420p', '-c:v', 'libx264', '-preset', 'medium', '-crf', '16', takePath(s),
  ]);
}

async function stage(browser) {
  const paths = stagePaths(workDir);
  if (!existsSync(paths.backdrop) || opts.restage) await backdropLoop(browser, paths.backdrop);
  if (!existsSync(paths.mask) || opts.restage) await boxMask(browser, paths.mask);
  return paths;
}

async function composeScene(s, browser, paths) {
  const meta = JSON.parse(readFileSync(metaPath(s), 'utf8'));
  const caption = await captionStill(browser, { ...s, total }, join(workDir, `${s.id}-caption.png`));
  const callout = await calloutStill(browser, s.callout, join(workDir, `${s.id}-callout.png`));
  await compositeTake({
    take: takePath(s), out: join(clipsDir, `${s.order}-${s.id}-1take.mp4`), ...paths, caption, callout,
    calloutAt: meta.payoffAt + 0.3, clicks: meta.clicks,
  });
}

/** Cold open: the payoff frame of every scene with a hook word. */
async function hook(browser) {
  const shots = [];
  for (const s of numbered.filter((x) => x.hook)) {
    const { payoffAt } = JSON.parse(readFileSync(metaPath(s), 'utf8'));
    const png = join(workDir, `${s.id}-hook.png`);
    await run('ffmpeg', ['-y', '-loglevel', 'error', '-ss', String(payoffAt + 0.8), '-i', takePath(s), '-frames:v', '1', png]);
    shots.push({ image: readFileSync(png).toString('base64'), word: s.hook });
  }
  return hookCard(browser, shots, join(clipsDir, '00-0hook.mp4'));
}

/** Cross-fade every clip in name order and lay the soundtrack under it. */
async function assemble() {
  const files = readdirSync(clipsDir).filter((f) => f.endsWith('.mp4')).sort();
  if (files.length === 0) throw new Error('No clips to assemble');
  const clips = files.map((f) => ({
    file: join(clipsDir, f),
    // A new scene's card slides in; inside a scene, card and take dissolve.
    transition: /-0card\.mp4$|^99-/.test(f) ? 'smoothleft' : f === '00-intro.mp4' ? 'fadewhite' : 'fade',
  }));
  const silent = join(workDir, 'silent.mp4');
  const { duration, starts } = await crossfade(clips, silent);
  const events = clips.flatMap((c, i) => [
    ...readEvents(c.file).map((e) => ({ ...e, t: e.t + starts[i], until: e.until != null ? e.until + starts[i] : undefined })),
    ...(i > 0 && c.transition !== 'fade' ? [{ t: starts[i] - 0.1, type: 'whoosh' }] : []),
  ]);
  const out = join(outDir, 'local-llm-switch-demo.mp4');
  // The beat drops when the intro starts, after the cold open.
  await soundtrack({
    video: silent, out, duration, events, wav: join(workDir, 'soundtrack.wav'),
    drumsAt: starts[Math.max(0, files.indexOf('00-intro.mp4'))],
  });
  console.log(`\n✔ ${out}  (${clips.length} clips, ${duration.toFixed(0)}s)`);
}

async function main() {
  for (const tool of ['swift', 'ffmpeg', 'ffprobe']) {
    if (!onPath(tool)) throw new Error(`${tool} not found on PATH (ffmpeg: brew install ffmpeg; swift: xcode-select --install)`);
  }
  if (process.platform !== 'darwin') throw new Error('The app takes render the real SwiftUI views, so recording needs macOS.');
  if (!opts.assemble) {
    const scenes = numbered.filter((s) => !only || only.includes(s.id));
    if (opts.rebuild) {
      for (const s of scenes) await encodeTake(s);
    } else {
      await recordApp(scenes);
    }
    const browser = await chromium.launch();
    try {
      const paths = await stage(browser);
      if (!only) {
        console.log('● intro and outro cards…');
        await introCard(browser, INTRO, join(clipsDir, '00-intro.mp4'), 4.2);
        await outroCard(browser, OUTRO, join(clipsDir, '99-outro.mp4'));
      }
      for (const s of scenes) {
        console.log(`● ${s.id}…`);
        await sceneCard(browser, { ...s, total }, join(clipsDir, `${s.order}-${s.id}-0card.mp4`));
        await composeScene(s, browser, paths);
      }
      console.log('● cold open…');
      await hook(browser);
    } finally {
      await browser.close();
    }
  }
  await assemble();
}

main().catch((e) => {
  console.error(e.message);
  process.exit(1);
});

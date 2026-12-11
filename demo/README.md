# Demo video

Records `demo/.out/local-llm-switch-demo.mp4`: a ~70 s, 1920×1080 video with a cold open, an
intro, five scenes (setup, the power switch, loading and unloading, downloading, shutting down)
and an outro, over a synthesized soundtrack.

```bash
cd demo
npm install
npx playwright install chromium   # once
npm run record                    # ~5 min on an M-series Mac
```

Needs macOS 14+ with the Xcode command line tools, Node 22+ and `ffmpeg` (`brew install ffmpeg`).

## How it works

- **App takes are the real app.** `swift run switch-demo` (`macos/Sources/SwitchDemo/`) puts the
  app's own `ContentView` in an offscreen window, switches `AppState` to demo mode and plays a
  script of state changes and pointer moves. Demo mode runs no shell command and makes no network
  call, so recording installs, downloads and starts nothing. The state is scripted, and the
  video says so under each scene's caption.
- SwiftUI animates in real time, so the recorder captures frames as fast as it can (15–20 fps on
  an M-series Mac) with their real timestamps, and ffmpeg resamples them to 30 fps.
- **Graphics are HTML.** Cards, captions and callouts are pages rendered frame by frame in
  Chromium (Playwright) and composited with ffmpeg (`motion.mjs`). The music and sound effects
  are synthesized in code (`audio.mjs`): no samples, no licensed music.
- The words (titles, captions, callouts, cold-open hooks, intro, outro) are in
  [`scenes.mjs`](scenes.mjs); what happens in the window is in `SwitchDemo/main.swift`, under
  the same scene ids.

## Flags

- `--only setup,power`: re-record those scenes, then re-assemble from all clips.
- `--rebuild`: redo the graphics and composites from the frames already recorded (no Swift run).
  `--restage` also re-renders the shared backdrop.
- `--assemble`: only re-join the existing clips.

When the app's interface changes, re-record: the takes are the app's current views.

## Publishing

The README embeds the video as a GitHub attachment (a `github.com/user-attachments/assets/...`
link on its own line, which GitHub renders as a player). To update it after re-recording, make
a copy under GitHub's 10 MB attachment limit:

```bash
ffmpeg -y -i demo/.out/local-llm-switch-demo.mp4 -c:v libx264 -preset slow -crf 26 -pix_fmt yuv420p \
  -c:a aac -b:a 128k -movflags +faststart /tmp/local-llm-switch-demo.mp4
```

then drag it into any comment or file editor on github.com and swap the new link into the README.

The Release workflow reads that README link and puts the video at the top of every minor and major
release's notes (`X.Y.0`), so updating the README is enough.

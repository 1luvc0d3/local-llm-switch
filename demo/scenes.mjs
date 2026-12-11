// The demo video's scenes, in order. `id` matches a scene in macos/Sources/SwitchDemo/main.swift,
// which scripts what happens in the app window; this file holds the words around it.

export const SCENES = [
  {
    id: 'setup',
    title: 'Sets itself up',
    caption: 'Missing a prerequisite? It checks, downloads and installs it for you.',
    callout: 'Ollama installed and running as a background service',
    hook: 'Install.',
  },
  {
    id: 'power',
    title: 'One switch',
    caption: 'Turn Ollama on with a click. It listens on 127.0.0.1 only.',
    callout: 'Ollama is on, ready for Claude Code and Open WebUI',
    hook: 'Switch.',
  },
  {
    id: 'models',
    title: 'Load and unload',
    caption: 'Put a model in memory when you need it, and take it out when you don’t.',
    callout: '17 GB in memory, then freed with one click',
    hook: 'Load.',
  },
  {
    id: 'download',
    title: 'Download models',
    caption: 'Recommended models for your Mac, with live progress.',
    callout: 'gemma4:26b downloaded and ready to load',
  },
  {
    id: 'shutdown',
    title: 'Switch it all off',
    caption: 'One click stops Ollama (and Open WebUI) and gives the memory back.',
    callout: 'Off. Memory is back for everything else',
    hook: 'Off.',
  },
];

export const INTRO = {
  title: 'Local LLM Switch',
  tagline: 'Run local LLMs on your Mac. Switch them off when you’re done.',
  chips: ['Ollama', 'Apple Silicon', 'macOS 14+', 'Free and open source'],
};

export const OUTRO = {
  heading: 'Get it',
  command: 'gh release download -R 1luvc0d3/local-llm-switch -p "*.zip"',
  url: 'github.com/1luvc0d3/local-llm-switch',
  chips: ['Native SwiftUI app', 'Everything on 127.0.0.1', 'No account', 'MIT licensed'],
};

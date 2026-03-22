<p align="center">
  <img src="Pulpy-Logo.png" alt="Pulpy Logo" width="200">
</p>

<h1 align="center">Pulpy</h1>

<p align="center">
  <strong>Turn your web apps into native desktop applications</strong>
</p>

<p align="center">
  <a href="#features">Features</a> •
  <a href="#quick-start">Quick Start</a> •
  <a href="#supported-frameworks">Frameworks</a> •
  <a href="#bridge-api">Bridge API</a> •
  <a href="#examples">Examples</a> •
  <a href="#contributing">Contributing</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-0.1.0--beta-orange" alt="Version">
  <img src="https://img.shields.io/badge/license-Apache%202.0-blue" alt="License">
  <img src="https://img.shields.io/badge/C%2B%2B-17-blue" alt="C++17">
  <img src="https://img.shields.io/badge/macOS-ready-green" alt="macOS">
  <img src="https://img.shields.io/badge/Windows-planned-lightgrey" alt="Windows">
  <img src="https://img.shields.io/badge/Linux-planned-lightgrey" alt="Linux">
</p>

<p align="center">
  English | <a href="README.tr.md">Turkce</a>
</p>

---

Pulpy is a lightweight, cross-platform desktop application packager for web apps. It wraps your web application (React, Vue, Angular, or vanilla HTML/CSS/JS) in a native WebView window and provides a JavaScript bridge for accessing OS-level features like file system, clipboard, notifications, and more.

Pulpy supports two packaging modes:
- **Static Mode** — for SPAs built with Vite, Webpack, etc.
- **Server Mode (SSR)** — for server-rendered apps like Next.js SSR and Nuxt SSR, with an embedded Node.js runtime.

> **Beta Notice:** Pulpy is currently in beta (v0.1.0). macOS is fully supported. Windows and Linux support is planned.

## Features

- **Interactive Wizard** — Step-by-step CLI wizard that guides you through packaging
- **Auto-Detection** — Automatically detects your framework, bundler, app name, version, and icon
- **Static & SSR Support** — Package both static SPAs and server-rendered apps
- **Native Bridge API** — Access file system, clipboard, notifications, window controls, and dialogs from JavaScript
- **Environment Variables** — `.env` file support with build-time injection (static) and runtime loading (SSR)
- **DevKit** — Built-in development console for debugging (Cmd+Shift+L)
- **CORS Proxy** — Built-in cross-origin request handling
- **DMG Installer** — Generates ready-to-distribute `.app` bundles and `.dmg` installers on macOS
- **Build History** — Tracks all your builds in `~/.pulpy/builds/`

## Quick Start

### Prerequisites

- macOS 12+ (for now)
- Xcode Command Line Tools
- CMake 3.16+

### Build from Source

```bash
git clone https://github.com/enesgkky/Pulpy.git
cd Pulpy
mkdir -p build && cd build
cmake ..
make
```

The `pulpy` binary will be in the `build/` directory.

### Package Your App

```bash
# Interactive wizard
./build/pulpy pack

# Or with flags
./build/pulpy pack \
  --input ./my-app/dist \
  --framework react \
  --bundler vite \
  --platform macos
```

### Dev Preview

```bash
./build/pulpy dev --input ./my-app/dist
```

## CLI Usage

```
pulpy                           Open Pulpy desktop UI
pulpy pack                      Interactive packaging wizard
pulpy pack [flags]              Package with explicit configuration
pulpy dev --input <path>        Preview app in dev mode
pulpy history                   View build history
pulpy --version                 Show version
pulpy --help                    Show help
```

### Pack Flags

| Flag | Description |
|------|-------------|
| `--input, -i <path>` | Build output directory |
| `--framework <name>` | `react`, `vue`, `angular`, `vanilla` |
| `--bundler <name>` | `vite`, `next-static`, `next-ssr`, `nuxt-static`, `nuxt-ssr`, `angular-cli`, `angular-universal`, `tanstack-start`, `webpack`, `none` |
| `--platform <name>` | `macos`, `windows`, `linux` (comma-separated) |
| `--output, -o <path>` | Output directory |
| `--icon <path>` | Path to app icon (PNG) |
| `--fullscreen` | Open app in fullscreen mode |
| `--devkit` | Enable Development Kit (Log Console) |

## Supported Frameworks

| Framework | Bundlers |
|-----------|----------|
| React | Vite, Next.js (Static/SSR), Webpack |
| Vue | Vite, Nuxt (Static/SSR), Webpack |
| Angular | Angular CLI, Angular Universal |
| Vanilla | Vite, Webpack, None |

## Bridge API

Pulpy injects a global `pulpy` object into your web app's JavaScript context, giving you access to native OS features.

### File System

```javascript
await pulpy.fs.readFile("/path/to/file")
await pulpy.fs.writeFile("/path/to/file", "content")
await pulpy.fs.exists("/path/to/file")
await pulpy.fs.readDir("/path/to/directory")
```

### Window

```javascript
await pulpy.window.setTitle("My App")
await pulpy.window.setSize(1024, 768)
await pulpy.window.minimize()
await pulpy.window.toggleFullscreen()
```

### Clipboard

```javascript
await pulpy.clipboard.read()
await pulpy.clipboard.write("Hello from Pulpy!")
```

### Notifications

```javascript
await pulpy.notification.send("Title", "Body text")
```

### System

```javascript
await pulpy.system.platform()   // "macos", "windows", "linux"
await pulpy.system.version()    // Pulpy version string
```

### Dialogs

```javascript
await pulpy.dialog.openFolder()
await pulpy.dialog.openFile()
```

## Examples

Check the [`examples/`](examples/) directory for sample applications.

### Hello World

A simple demo showcasing the Bridge API:

```bash
./build/pulpy dev --input ./examples/hello-world
```

## Project Structure

```
Pulpy/
├── CMakeLists.txt              # Build configuration
├── include/pulpy/              # Public headers
│   ├── app.h
│   ├── bridge.h
│   ├── config.h
│   ├── packager.h
│   ├── version.h.in
│   └── window.h
├── src/
│   ├── cli/                    # CLI entry point & wizard
│   ├── core/                   # App logic, config, detection
│   ├── bridge/                 # JS ↔ Native bridge
│   ├── platform/               # Platform-specific implementations
│   │   ├── macos/              # macOS (Cocoa + WebKit)
│   │   ├── windows/            # Windows (WebView2) — planned
│   │   └── linux/              # Linux (GTK3 + WebKit2) — planned
│   └── runtime/                # Embedded runtime binary
├── assets/                     # Default app icons
└── examples/                   # Example applications
```

## Platform Support

| Platform | Window | Bridge | Packaging | Status |
|----------|--------|--------|-----------|--------|
| macOS | Full | Full | .app, .dmg | **Ready** |
| Windows | Stub | — | — | Planned |
| Linux | Stub | — | — | Planned |

## Building

### macOS

```bash
mkdir -p build && cd build
cmake ..
make
```

### Windows (Planned)

Requires WebView2 SDK via NuGet or vcpkg.

### Linux (Planned)

Requires GTK3 and WebKit2GTK-4.0:

```bash
sudo apt install libgtk-3-dev libwebkit2gtk-4.0-dev
```

## For AI-Assisted Development

This project includes an [`llms.txt`](llms.txt) file — a comprehensive reference designed for LLM-based coding assistants (Claude, Copilot, Cursor, etc.). It contains the full architecture map, class relationships, bridge module specs, file descriptions, design patterns, and important caveats needed to work effectively on this codebase.

If you're using an AI assistant to contribute, point it to `llms.txt` for context.

## Contributing

Contributions are welcome! Here's how you can help:

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/amazing-feature`)
3. Commit your changes (`git commit -m 'Add amazing feature'`)
4. Push to the branch (`git push origin feature/amazing-feature`)
5. Open a Pull Request

### Areas That Need Help

- Windows platform implementation (WebView2)
- Linux platform implementation (GTK3 + WebKit2)
- Additional framework/bundler support
- Tests and documentation

## License

This project is licensed under the Apache License 2.0 — see the [LICENSE](LICENSE) file for details.

```
Copyright 2026 Enes Gökkaya and Pulpy Contributors
```

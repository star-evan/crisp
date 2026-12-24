<p align="center">
  <img src="./docs/icon.png" width="96" height="96" alt="Crisp Liquid Glass App Icon" />
</p>

<h1 align="center">Crisp</h1>

<p align="center">
  <strong>English</strong> | <a href="./README.zh-CN.md">简体中文</a>
</p>

A keyboard-first macOS clipboard manager built with a **Rust storage & fuzzy search core** and a **pure native Swift AppKit UI** — designed for developers and designers who love Maccy's speed, but actually copy screenshots, media files, code snippets, and credentials all day.

![Crisp Dual-Pane Preview](./docs/preview.png)

---

## Why Crisp?

Maccy is fast for short single-line strings, but breaks down once your clipboard mixes screenshots, `file://` media paths, and multi-line notes:

- **Images aren't 30px blurry specks**: Crisp renders `126×70` Retina aspect-filled cards right in the list and pairs them with an instant high-resolution **Inspector Pane** (`⌘\` to toggle compact single-column mode anytime).
- **Search text *inside* screenshots (Offline ANE OCR)**: Every copied image is indexed in the background by macOS `Vision.framework` (`VNRecognizeTextRequest` on the Apple Neural Engine, Chinese + English, ~0% CPU). Search a phrase from a screenshot to find the image, or press `⇧⌘C` to copy just the extracted OCR text.
- **`file://` paths & media are first-class citizens**: Copying files in Finder or `file:///Users/.../Recording.MP4` strings automatically resolves into clean filenames, byte sizes, and live `QuickLookThumbnailing` previews.
- **Zero-bloat storage (`BLAKE3` CAS + Perceptual `dHash`)**: Uncompressed macOS TIFF screenshots are hardware-transcoded via `ImageIO` into compact PNGs + Retina JPEG thumbnails, content-addressed by `BLAKE3`, and deduplicated against rapid consecutive duplicate captures via 64-bit perceptual `dHash`.
- **Sub-millisecond search across 50,000 items**: Powered by a 64-bit Unicode character bloom filter + [`nucleo-matcher`](https://github.com/helix-editor/nucleo) (the fuzzy matcher behind the Helix editor) over an in-memory hot index backed by SQLite (`WAL` + `mmap`).
- **Three instant popup positioning modes**: Switch on the fly between **Screen Center** (Spotlight style), **At Mouse Cursor** (inline Maccy style with multi-monitor edge clamping), and **Top-Right Corner** (anchored cleanly beneath the macOS Menu Bar) right from the floating search capsule, Menu Bar, or `⌘,` Settings.
- **Built-in AI Agent Integration (`crisp` CLI + Agent Skill + `crisp mcp`)**: Bundled zero-daemon Rust binary inside `Crisp.app` lets Claude Code, Codex, Antigravity, or Claude Desktop query recent screenshots (exact PNG paths + Vision OCR text), search 50,000 items in `< 0.1ms`, and copy output — with **automatic secret redaction** and one-click setup in `⌘,` Settings.
- **One-click migration from Maccy**: Import your existing Maccy `Storage.sqlite` history (texts, links, pins, copy counts, and images) directly from Preferences (`⌘,`).

---

## Workflow Example: Leave Your Context in the Clipboard

When researching a topic or writing a spec, you usually collect scattered pieces across windows: a local PDF, a paper abstract, a few web excerpts, and key discussion notes or screenshots from chat.

Instead of switching tabs to paste them one by one into Codex, Claude, or Chat before typing your prompt, just keep copying as you read and tell your agent:

> "Pull the notes and files from my clipboard and draft a research summary."

Crisp's bundled `crisp` CLI and `SKILL.md` let local agents pull recent clipboard items, file paths, and screenshot OCR text in under 0.1 ms. Enable or revoke it anytime via **Enable AI Agent Access** in `⌘,` Settings (off by default; trades a bit of clipboard privacy for convenience while keeping API keys and passwords masked).

---

## Benchmarks (50,001 Mixed Items on Apple Silicon)

Reproduce locally anytime with `make bench` (`cargo run --release --example bench_search`):

| Workload (50,001 items in Hot Index) | Latency (µs) | Latency (ms) |
| :--- | ---: | ---: |
| Empty query wakeup (top 80 items) | **49.2 µs** | **0.049 ms** |
| CJK phrase search (`精准验证矩阵`) | **88.5 µs** | **0.088 ms** |
| Screenshot OCR search (`information-presentation`) | **91.3 µs** | **0.091 ms** |
| Multi-core fuzzy code search (`srchfzzyidx`, 8,334 matches) | **3,450.6 µs** | **3.451 ms** |

- **App bundle size**: **~4.3 MB** (`Crisp.app`, zero Electron/WebView/Tauri runtime)
- **UI Architecture**: Non-activating `NSPanel` + cell-recycled `NSTableView` (120Hz ProMotion scrolling, never steals active app focus)

---

## Architecture

```text
┌──────────────────────────────────────────────────────────────────────┐
│              Native macOS 26/27 Liquid Glass Frontend                │
│  • Borderless Non-Activating NSPanel + Multi-Island Liquid Glass     │
│  • Spotlight Capsule Header + Live Text OCR Stage (.glassEffect)     │
│  • ImageIO Hardware Downsampler + 64-bit Perceptual dHash            │
│  • Apple Neural Engine Vision.framework Offline OCR (zh-Hans/en-US)  │
└──────────────────────────────┬───────────────────────────────────────┘
                               │ Zero-dependency C-ABI (libcrisp_core.a)
┌──────────────────────────────▼───────────────────────────────────────┐
│                       Rust Core (crisp-core)                         │
│  • In-Memory Hot Index + 64-bit Unicode Bloom Mask + Nucleo Matcher  │
│  • SQLite WAL + 256MB mmap Metadata Store                            │
│  • BLAKE3 Content-Addressed Storage (CAS) & Orphan Garbage Collector │
│  • Rich Classifier (file://, #HEX/RGB, Code Lang, API Secret Masker) │
│  • Native Maccy CoreData/SwiftData SQLite Importer                   │
└──────────────────────────────────────────────────────────────────────┘
```

---

## Installation

### One-Line Install (Recommended)

Installs the latest Universal Binary (`Apple Silicon + Intel`) into `/Applications/Crisp.app` without browser Gatekeeper prompts:

```bash
curl -fsSL https://raw.githubusercontent.com/star-evan/crisp/main/install.sh | bash
```

### Manual Download (GitHub Releases)

Download `Crisp-macos-universal.zip` from [GitHub Releases](https://github.com/star-evan/crisp/releases/latest), drag `Crisp.app` into `/Applications`, and clear the browser quarantine attribute (Crisp is open-source and ad-hoc signed without a paid Apple Developer ID):

```bash
xattr -cr /Applications/Crisp.app
```

### Build from Source

Requires only **Rust (`cargo`)** and **Xcode / Swift 5.10+** on macOS 14.0+ (zero external codegen tools):

```bash
git clone https://github.com/star-evan/crisp.git
cd crisp

# Build dist/Crisp.app (~4.3 MB)
make app

# Launch Crisp
make run

# Or build a Universal Binary (Apple Silicon + Intel) release archive
make universal
```

> **Auto-Paste Note**: Crisp opens globally via `⇧⌘V` (configurable in `⌘,` Preferences) without requiring special permissions. To automatically dispatch `⌘V` into your active window on `Return`, grant **Accessibility** permission when prompted in `Preferences (⌘,)`.

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⇧⌘V` *(configurable)* | Toggle Crisp panel globally |
| `↑` / `↓` or `⌃P` / `⌃N` | Navigate clipboard history |
| `↩` | Paste selected item into active app |
| `⇧↩` | Paste as **Plain Text** (or paste **OCR text** for images) |
| `⌘1` … `⌘9` | Instant paste row `1…9` |
| `⇧⌘C` | Copy **OCR text** (images) or **File Path** (files) |
| `⌘D` | Pin / Unpin selected item |
| `⌘R` | Reveal file or cached image in Finder |
| `⌘E` | Reveal / Hide masked API secrets (`sk-...`, `ghp_...`, JWT, AWS) |
| `⇥` / `⇧⇥` | Cycle filter tabs (`All`, `Images`, `Text & Code`, `Files`, `Links & Colors`, `Pinned`) |
| `⌘\` | Toggle Dual-Pane Inspector vs. Compact Single-Column mode |
| `⌘⌫` / `⌥⌘⌫` | Delete item / Clear all unpinned items |
| `⌘,` | Open Preferences & **One-Click Maccy Importer** |
| `Esc` | Clear search query, or dismiss Crisp |

---

## Privacy & Security

- **100% Offline**: Zero network requests, zero telemetry, zero cloud sync. All data lives locally in `~/Library/Application Support/Crisp`.
- **Password Manager Guard**: Automatically ignores clipboard writes flagged with `org.nspasteboard.ConcealedType`, `org.nspasteboard.TransientType`, or originating from 1Password, Bitwarden, Keychain Access, and KeePassXC.
- **Credential Masking**: API tokens (`sk-...`, `ghp_...`, `AKIA...`, JWTs, PEM private keys) are automatically masked in list rows and previews (`sk-proj••••••••9K2m`) until explicitly revealed with `⌘E`.

---

## License

[MIT](./LICENSE) © [star-evan](https://github.com/star-evan)

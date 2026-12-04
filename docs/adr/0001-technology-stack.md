# ADR 0001 — Technology stack for StickerX

- Status: Accepted
- Date: 2026-12-04

## Context

StickerX ships two products — **StickerX Desktop** (macOS, Windows) and
**StickerX Mobile** (Android, iOS) — that must:

- run fully offline, with no account, telemetry, or cloud processing;
- share the image-processing engine and business rules (layers, outlines,
  text, export, pack validation) without forcing one UI on both form factors;
- integrate with WhatsApp through the official mechanisms (Android
  ContentProvider + intent, iOS pasteboard + URL scheme);
- render text and effects consistently across all four platforms.

## Options evaluated

### Desktop

| Criterion | Flutter Desktop | Tauri 2 | Qt 6 |
|---|---|---|---|
| macOS + Windows | Stable | Stable | Stable |
| Code shared with mobile | Same language and engine as mobile — core *and* UI widgets | Rust core shareable; mobile support is young; UI is web | Qt for mobile is possible but non-native-feeling, licence cost/LGPL constraints |
| Canvas/compositing | Skia/Impeller, GPU-accelerated, pixel-identical across platforms | WebView canvas — differs per OS (WebKit vs WebView2) | QPainter/RHI, excellent |
| Text consistency | Same text shaper (SkParagraph/HarfBuzz) everywhere | Differs per WebView engine | Good |
| Binary size | ~40–60 MB | ~10 MB | ~40+ MB |
| Licensing | BSD | MIT/Apache | LGPL/commercial |
| Team velocity | One language (Dart) end-to-end | Rust + TS | C++/QML |

### Mobile

| Criterion | Flutter | Kotlin Multiplatform (+ Compose MP) |
|---|---|---|
| Android + iOS | Stable | Stable logic; Compose for iOS is newer |
| Share with desktop | Full (same core and toolkit) | Shared logic possible; desktop UI via Compose Desktop (JVM) |
| Native integration | Platform channels (Kotlin/Swift) | Direct |
| Rendering consistency | Identical engine | Platform-native rendering on iOS diverges |

## Decision

**Flutter (Dart 3) for both editions, as two separate apps in one monorepo,
with a pure-Dart shared engine.**

```
packages/stickerx_core   pure Dart: models, imaging, composition, export, validation
packages/stickerx_ui     Flutter: brand theme, tokens, shared canvas widgets
apps/desktop             StickerX Desktop (macOS, Windows) — workspace UI
apps/mobile              StickerX Mobile (Android, iOS) — touch UI + native integrations
```

Rationale:

1. **Identical rendering** — sticker preview, text and effects come from one
   engine on every platform, which is the most important property for a
   sticker editor ("what you see is what WhatsApp gets").
2. **Maximum honest code sharing** — `stickerx_core` has no Flutter dependency,
   so it runs in isolates, in CLI tools, and in plain `dart test`.
3. **Separate UIs** — desktop and mobile are distinct apps with distinct
   navigation, layouts, and input models; they only share the core and the
   design system.
4. **Native seams stay native** — WhatsApp integration is written in Kotlin
   (ContentProvider) and Swift (pasteboard) behind a Dart interface.

## Consequences

- Desktop binaries are larger than Tauri. Accepted.
- Pixel processing in pure Dart is slower than C++. Mitigations: all heavy
  work runs in background isolates, preview operations run on downscaled
  proxies, and the engine is designed so hot paths (WebP encode, segmentation)
  can later be swapped for native FFI implementations behind the same
  interface.
- WebP **encoding** is not provided by `package:image`. StickerX Core ships its
  own pure-Dart lossless WebP (VP8L) encoder with palette quantisation to meet
  the 100 KB limit, so export works identically and offline on every
  platform (see ADR 0003).
- Automatic background removal uses optional ONNX models loaded at runtime
  (ADR 0002); the app is fully usable without them.

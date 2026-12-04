# StickerX brand system

**StickerX — Create. Customize. Stick.**

| Name | Use |
|---|---|
| StickerX | Product |
| StickerX Desktop | macOS + Windows edition |
| StickerX Mobile | Android + iOS edition |
| StickerX Core | Shared engine (internal) |

WhatsApp is an export destination, never part of the StickerX identity. Never
use WhatsApp's logo, green, or name in the StickerX icon or wordmark.

## Logo

- `mark.svg` — the mark: a die-cut **X** sticker with a white border and a
  peeling bottom-right tip showing the paper back. Reads as "sticker" and as
  the letter X at 16 px.
- `app-icon.svg` — the mark on the violet tile (full bleed; platforms apply
  their own masks).
- `wordmark-light.svg` / `wordmark-dark.svg` — mark + "Sticker**X**" with the
  X in coral, plus tagline.
- `generated/` — raster icons for every platform, produced by
  `packages/stickerx_core/tool/generate_icons.dart` (the icon is rendered by
  StickerX Core's own outline + shadow engine, so geometry stays in one
  place).

Clear space: one bar-thickness (≈ 18 % of the mark) on all sides.
Minimum size: 16 px (icon), 96 px wide (wordmark).

## Colour

| Token | Light | Dark | Use |
|---|---|---|---|
| `brand.violet` | `#5B3DF5` | `#7C66FF` | Primary actions, selection, focus |
| `brand.violetDeep` | `#4127D9` | `#5B3DF5` | Pressed states, icon tile |
| `brand.coral` | `#FF5C7A` | `#FF6F8A` | The "X", destructive-adjacent highlights, badges |
| `brand.sun` | `#FFC53D` | `#FFD166` | Favourites, tips |
| `brand.mint` | `#1FB98A` | `#2BD9A0` | Success, "ready to export" |
| `bg` | `#F6F5FA` | `#0E0D13` | App background |
| `surface` | `#FFFFFF` | `#17161F` | Panels, cards |
| `surfaceAlt` | `#EFEDF6` | `#201E2A` | Inputs, toolbars, wells |
| `border` | `#E3E0EE` | `#2D2A3A` | Hairlines |
| `text` | `#15131D` | `#F4F2FA` | Primary text (AA on bg/surface) |
| `textMuted` | `#625F75` | `#A29FB5` | Secondary text (AA ≥ 4.5:1) |
| `danger` | `#D92D4B` | `#FF5C7A` | Errors |
| `warning` | `#B7791F` | `#FFC53D` | Warnings |
| `canvasCheckerA/B` | `#FFFFFF`/`#E9E7F0` | `#2A2833`/`#22202A` | Transparency checkerboard |

Gradients are reserved for the icon tile. The UI is flat: colour is used for
state and selection, never decoration over the canvas.

## Typography

StickerX uses each platform's native UI typeface — fully offline, no font
downloads, native rendering:

- macOS / iOS: SF Pro (system)
- Windows: Segoe UI Variable
- Android: Roboto / Google Sans (system)

Scale (logical px): Display 32/700 · Title 20/700 · Heading 16/650 ·
Body 14/400 · Label 13/600 · Caption 12/500 · Micro 11/600 (uppercase,
+0.6 letter-spacing for panel section headers). Numeric fields use tabular
figures.

Sticker **text layers** can use any installed system font plus fonts the user
imports (`.ttf`/`.otf`, stored in the library's `fonts/`).

## Spacing, radius, elevation

- Spacing scale: 2, 4, 8, 12, 16, 20, 24, 32, 48.
- Radius: 6 (inputs, small buttons), 10 (buttons, chips), 14 (cards,
  panels), 20 (sheets, dialogs), full (pills, swatches).
- Elevation: hairline borders first; shadows only for floating elements
  (menus, popovers, dialogs, bottom sheets).

## Components

- **Primary button** — violet fill, white label, radius 10, 36 px (desktop) /
  48 px (mobile) tall.
- **Secondary button** — surfaceAlt fill, text colour label.
- **Ghost/icon button** — transparent, 32 px (desktop) / 44 px (mobile) hit
  target, violet when active.
- **Panel** — surface, 1 px border, radius 14 on mobile cards / square-edged
  docked panels on desktop, section headers in Micro style.
- **Slider row** — label + value (tabular) + slider; double-click/long-press
  to reset to default.
- **Dialog** — surface, radius 20, 24 px padding, primary action trailing
  (Windows/Android) or rightmost (macOS/iOS).
- **Validation pill** — mint "Ready", sun "Warnings", coral "Fix N issues".

# WhatsApp integration

StickerX uses only the public, documented flows that WhatsApp publishes in
its official sample repository (`github.com/WhatsApp/stickers`, Android and
iOS READMEs). No private API, no reverse engineering, and no WhatsApp
branding in StickerX's own icon. StickerX is not affiliated with WhatsApp or
Meta.

## Rules enforced (`WhatsAppRules`, `WhatsAppExporter.validatePack`)

| Rule | Value |
|---|---|
| Sticker image | 512 × 512 WebP |
| Static sticker size | ≤ 100 KB |
| Animated sticker size | ≤ 500 KB (StickerX makes static stickers only) |
| Tray icon | 96 × 96 PNG, ≤ 50 KB |
| Stickers per pack | 3 – 30 |
| Emoji per sticker | ≤ 3 (StickerX falls back to 🙂 when none is set) |
| Pack name / publisher | ≤ 128 characters |
| Identifier | `[a-zA-Z0-9_\-. ]`, < 128 chars — StickerX uses `stickerx.<packId>` |
| Accessibility text | ≤ 125 (static) / 255 (animated) |
| Recommended outline | 8 px white stroke (the default “Classic” style) |
| Packs per Android app | 10 |

Every exported file is re-checked after encoding (`validateStickerFile`), and
the renderer warns when a sticker touches the canvas edge (an outline would
be clipped).

`image_data_version` is the pack's `contentVersion`, bumped on every
content change so WhatsApp refreshes its cache.

## Android (implemented, build not yet verified)

* `StickerContentProvider` (`apps/mobile/android/.../StickerContentProvider.kt`)
  * authority `${applicationId}.stickercontentprovider`
  * exported, `android:readPermission="com.whatsapp.sticker.READ"`
  * `content://<authority>/metadata` · `/metadata/<id>` · `/stickers/<id>` ·
    `/stickers_asset/<id>/<file>` with the column names of the official
    sample.
  * Serves folders under `filesDir/whatsapp_packs/<identifier>/`
    (`contents.json`, `tray.png`, `*.webp`). Only files declared in the
    pack's `contents.json` and inside the pack folder are served.
* `MainActivity` channel `app.stickerx/whatsapp`
  * `addPack` sends `com.whatsapp.intent.action.ENABLE_STICKER_PACK` with
    `sticker_pack_id`, `sticker_pack_authority`, `sticker_pack_name`; a
    chooser is shown when both WhatsApp and WhatsApp Business are installed.
    The activity result (and WhatsApp's `validation_error` extra) is
    reported back to the user.
  * `status` checks installation and asks WhatsApp's public
    `…provider.sticker_whitelist_check` providers whether the pack was added.
* Manifest `<queries>` lists `com.whatsapp` and `com.whatsapp.w4b`
  (package visibility on Android 11+).
* StickerX enforces the 10-pack limit and lets users unpublish packs
  (Settings › Packs shared with WhatsApp).

Not yet verified on a device with WhatsApp installed — see
`DEVELOPMENT_STATUS.md`.

## iOS (implemented, **not compiled** — no Xcode on the build machine)

`WhatsAppStickersPlugin` (in `apps/mobile/ios/Runner/AppDelegate.swift`) puts
the pack JSON (`identifier`, `name`, `publisher`, Base64 PNG `tray_image`,
`stickers[{image_data (Base64 WebP), emojis, accessibility_text}]`) on
`UIPasteboard.general` under the type `net.whatsapp.third-party.sticker-pack`
(local-only, 60-second expiry) and opens `whatsapp://stickerPack`.
`Info.plist` declares `LSApplicationQueriesSchemes = [whatsapp]`.

The pasteboard type string follows the official iOS sample code; it should
be re-checked against the current sample before release.

## Desktop (macOS / Windows)

WhatsApp Desktop has **no public API** for third-party sticker packs, so the
desktop edition does not claim to add packs to WhatsApp. It offers:

* **Export WhatsApp-ready folder** — the same validated files the mobile
  app publishes (`contents.json`, `tray.png`, 512 px WebP stickers).
* **Save .stickerx** — open it in StickerX Mobile and tap *Add to WhatsApp*.
* Save single stickers as WebP/PNG or copy them to the clipboard.

# Building and releasing StickerX

All commands run from the repository root unless noted. Requires Flutter
3.50+ (Dart 3.14+).

```bash
flutter pub get                     # resolves the whole workspace
```

## Continuous integration

`.github/workflows/ci.yml` runs on every push: analyzer + all tests, then
builds the Android debug APK, an unsigned iOS app, the macOS app and the
Windows app. The APK, macOS zip and Windows folder are uploaded as run
artifacts (kept 14 days) — the easiest way to try desktop builds without a
local Xcode or Windows toolchain.

## Tests

```bash
cd packages/stickerx_core && dart test
cd packages/stickerx_ui && flutter test
dart run packages/stickerx_core/tool/verify_with_sips.dart   # macOS only: decodes our WebP with Apple ImageIO
```

## Android (StickerX Mobile)

```bash
cd apps/mobile
flutter build apk --debug
flutter build appbundle --release   # Play Store bundle
```

Release signing: create a keystore (`keytool -genkey -v -keystore
~/stickerx-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias
upload`), add `android/key.properties` (never commit it) and replace the
`signingConfig = signingConfigs.getByName("debug")` line in
`android/app/build.gradle.kts` with a release signing config that reads it.
Before publishing, change `applicationId` if you want a different package
name — the WhatsApp provider authority follows it automatically.

## iOS (StickerX Mobile)

Needs a Mac with Xcode and CocoaPods.

```bash
cd apps/mobile
flutter build ios --release
```

Then archive in Xcode with your team and bundle id. The WhatsApp
pasteboard flow and `LSApplicationQueriesSchemes` are already configured.
iOS share-in (a Share Extension) is not implemented yet.

## macOS (StickerX Desktop)

Needs Xcode.

```bash
cd apps/desktop
flutter build macos --release
```

The app is sandboxed with `com.apple.security.files.user-selected.read-write`
only. For distribution outside the App Store, sign with a Developer ID and
notarize (`xcrun notarytool submit … --wait`, then `xcrun stapler staple`).

## Windows (StickerX Desktop)

Needs a Windows machine with Visual Studio 2022 (Desktop C++ workload).

```bash
cd apps\desktop
flutter build windows --release
```

Package `build\windows\x64\runner\Release` with MSIX (`msix` package) or an
installer of your choice, and sign it with your code-signing certificate.

## Icons

Icons are generated from code (no external design tools):

```bash
dart run packages/stickerx_core/tool/generate_icons.dart
```

Outputs go to `branding/generated/`; copy them into the platform folders as
described in `branding/BRAND.md` (already done for the current icons; iOS
icons are flattened to remove alpha as the App Store requires).

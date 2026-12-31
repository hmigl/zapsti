# Zapsti

Android sticker maker for WhatsApp, without ads. Share a link from X, Instagram, YouTube or another app and turn the
video into an animated sticker, with sound.

https://github.com/user-attachments/assets/81d350ec-5e85-464c-9f53-dfcb5e33a6ae

Zapsti is a modified version of [Stickers](https://github.com/lolocomotive/stickers) by lolocomotive, under the same
license (GPL-3.0). It has been changed since December 2026.

## Features

- Stickers from links: tap *Share* and choose *Zapsti*, or paste the link when adding a sticker. The video is
  downloaded on your phone with [yt-dlp](https://github.com/yt-dlp/yt-dlp), using
  [youtubedl-android](https://github.com/yausername/youtubedl-android), then opens on the trim screen
- Quick mode: sharing an image to the app automatically adds it to WhatsApp
- Editor
    - Crop your sticker to your heart's content
    - Cut out photos: remove the background automatically, on your phone, or draw around what to keep
    - Add texts with different sizes, fonts, colors and backgrounds
    - Draw with different colors and brush sizes, with undo/redo support
    - Every element has its own layer under the hood, so you can draw above and below texts
    - Open a sticker again later to change it
- Animated stickers from videos and GIFs (even the ones from your keyboard), with trimming, cropping
  and speed settings
- Stickers with sounds: record one, or use a part of an audio or video file
- Import/Export
    - Add a whole bunch of pictures at once
    - Export to `.zip` to share or back up your packs
    - Import from various formats (own `.zip` format, `.wastickers`, `.stickify`)
- Create, edit and delete multiple packs and their metadata (author, title, tray icon and more)

## Screenshots

| Home | Pack view | Editor | Video from a link |
|---|---|---|---|
| ![Home](screenshots/home.png) | ![Pack view](screenshots/pack.png) | ![Editor](screenshots/editor.png) | ![Trimming a video from a link](screenshots/link.png) |

The video is from [Big Buck Bunny](https://peach.blender.org), by the Blender Foundation, under CC BY 3.0.

## Install

Download `zapsti-arm64.apk`, which works on most phones, or `zapsti-arm32.apk` for old 32-bit ones, from the
[latest release](https://github.com/hmigl/zapsti/releases/latest).

GitHub also builds the app on each push. To try what isn't released yet, take the APK from a run of
[Actions > APK](https://github.com/hmigl/zapsti/actions/workflows/apk.yml), which needs a GitHub account.

Android doesn't update an app signed with another key. To replace an old build, signed with the public debug key, export
your packs, uninstall it, install the new one and import them.

## Building

`flutter run` should work just fine. Release builds need a signing key, so you'll need to either:

<details>
<summary>Use your own signing key</summary>

In `android/` create `key.properties` with

```properties
storeFile=/absolute/path/to/keystore.jks
keyAlias=your key alias
storePassword=your store password
keyPassword=your key password
```

More details: https://docs.flutter.dev/deployment/android#sign-the-app

</details>

or

<details>
<summary>Use the public debug key</summary>

Only use this for testing, as anyone can sign an update with this key:

```
flutter build apk --android-project-arg=debugSigning=true
```

</details>

Then run

```
flutter build apk
```

### Releasing

First set the new version in `pubspec.yaml`, like `version: 1.2.0+25`. The number after the `+` has to go up with each
release, as Android refuses to install a lower one over the app. Once that is on `main`, push a tag with the same
version, without the `+`, and GitHub publishes a release with both APKs once the build and the tests pass:

```
git tag zapsti-v1.2.0
git push origin zapsti-v1.2.0
```

The build fails if the tag and `pubspec.yaml` don't match.

### API keys

The Google Fonts API key is kept out of Git, so create `lib/src/api_keys.dart` before compiling:

```dart
String fontsKey = ""; // Or your real API key
```

### Signing on GitHub Actions

The workflow signs the APKs with a private key, taken from the secrets `RELEASE_KEYSTORE_BASE64` (the keystore, in
base64) and `RELEASE_KEYSTORE_PASSWORD`, with the alias `zapsti`. A fork needs its own. The key in
`android/app/debug.keystore` is public, and only meant for test builds.

## Fuzzing

There are two fuzzers:

- A monkey uses the app at random on an emulator, and gives it damaged images, videos, sounds and packs. It finds crashes,
  freezes and errors that nothing handles. To run it yourself, start an emulator, where **all data of the app is
  deleted**, then:
  ```
  dart run fuzz/run.dart --minutes=10
  ```
  The report is in `build/fuzz`. Warnings, like assertions that only exist in debug builds, are listed but only count
  as failures with `--strict`. `--seed` repeats the choices of a previous run, which often leads to the same problem, but
  not always, as it also depends on how fast the emulator is.
- [libFuzzer](https://llvm.org/docs/LibFuzzer.html) tests the code in C++ that reads GIFs and stickers. See
  `fuzz/native/CMakeLists.txt`.

## Contributing

Pull requests, feature requests and bug reports are welcome. The line width is 120 instead of 80, so be careful before
reformatting entire files. If you're using VS Code, the settings in the repo already take care of it.

## iOS Support

iOS is neither built nor tested. It's a Flutter app, but by now a good part of it is Android-only
native code, so it won't work as is. If you want to add iOS support, here are some things to look out for:

- The Kotlin code in `android/app/src/main/kotlin` (videos, sounds) would need an iOS equivalent, and
  the C++ code in `android/app/src/main/cpp` (WEBP and GIF) would have to be built for iOS
- `image_editor` would have to be modified to support WEBP on iOS (WEBP is only supported on
  Android)
- `whatsapp_stickers_plus` package might not work (it didn't on Android).
- Many widgets would have to be replaced with their `.adaptive` equivalent if you want it to look
  like an iOS app

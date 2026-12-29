# Zapsti

Versão modificada do [Stickers](https://github.com/lolocomotive/stickers), de lolocomotive, sob a mesma licença
(GPL-3.0). Alterada em dezembro de 2026 para criar figurinhas a partir de links.

**O que muda:** no X, Instagram, YouTube ou outro app, toque em *Compartilhar* e escolha *Zapsti*. O vídeo é baixado
no próprio celular com [yt-dlp](https://github.com/yt-dlp/yt-dlp), usando
[youtubedl-android](https://github.com/yausername/youtubedl-android), e abre na tela de corte, com o som.

**APK:** a cada push, o GitHub compila o app em *Actions > APK*. O arquivo `zapsti-arm64` serve para a maioria dos
celulares. O APK é assinado com uma chave privada, guardada nos secrets `RELEASE_KEYSTORE_BASE64` (o arquivo, em
base64) e `RELEASE_KEYSTORE_PASSWORD` (a senha), com o alias `zapsti`. A chave em `android/app/debug.keystore` é pública
e só serve para builds de teste.

O Android não atualiza um app com outra chave: para trocar um APK antigo, assinado com a chave pública, exporte os
pacotes, desinstale, instale o novo e importe.

Abaixo, o README original.

---

# Stickers

Simple android sticker maker for WhatsApp without ads.

[![](https://upload.wikimedia.org/wikipedia/commons/7/78/Google_Play_Store_badge_EN.svg)](https://play.google.com/store/apps/details?id=de.loicezt.stickers)

Or download from the latest [GitHub Release](https://github.com/lolocomotive/stickers/releases)

## Features

- Quick mode: sharing an image to the app automatically adds it to whatsapp
- Editor
    - Crop your sticker to your heart's content
    - Add texts with different sizes, fonts, colors and backgrounds
    - Draw with different colors and brush sizes, with undo/redo support
    - Every element has its own layer under the hood, so you can draw above and below texts
    - Open a sticker again later to change it
- Animated stickers from videos and GIFs (even the ones from your keyboard), with trimming, cropping
  and speed settings
- Stickers with sounds: record one, or use a part of an audio or video file
- Import/Export
    - Add a whole bunch of pictures at once
    - Export to `.zip` to share or backup your packs
    - Import from various formats (own `.zip` format, `.wastickers`, `.stickify`, shouldn't be too
      hard to add more because most of them are just a ZIP file with pictures and a simple manifest)
- Create, edit and delete multiple packs and their metadata (author, title, tray icon and more)

## Screenshots

| Home                              | Pack view                         | Editor                                |
|-----------------------------------|-----------------------------------|---------------------------------------|
| ![home.png](screenshots/home.png) | ![pack.png](screenshots/pack.png) | ![editor.png](screenshots/editor.png) |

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

And then you just need to

```
flutter build apk
```

### API Keys
Because the Google Fonts API key is kept out of Git, you will need to create a stub file to compile the app locally:
Create `lib/src/api_keys.dart` with the following content:
```dart
String fontsKey = ""; // Or place your real API key here
```

## Fuzzing

GitHub runs two fuzzers for each push to `dev` and each pull request (see `.github/workflows/fuzz.yml`):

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

Any contributions (Pull requests, feature requests and bug reports) are very welcome!
Be aware that I set my line width to 120 instead of 80, so be careful before reformatting entire
files. If you're using vscode, the settings in the repo already take care of it.

Also the code is not very well documented yet so sorry in advance to anyone trying to read it.

## TODO

Some features I plan to work on in the future

- [ ] Image layers on stickers

## iOS Support

I don't own any Apple devices, therefore I can't build for iOS nor test an iOS app. It's a flutter
app, but by now a good part of it is Android-only native code, so it won't work as is.
If you want to add iOS support, you're welcome! Here's some things to look out for:

- The Kotlin code in `android/app/src/main/kotlin` (videos, sounds) would need an iOS equivalent, and
  the C++ code in `android/app/src/main/cpp` (WEBP and GIF) would have to be built for iOS
- `image_editor` would have to be modified to support WEBP on iOS (I only added support for WEBP on
  Android)
- `whatsapp_stickers_plus` package might not work (it didn't on Android).
- Many widgets would have to be replaced with their `.adaptive` equivalent if you want it to look
  like an iOS app

# Android native build

Pantas discovers this plugin through Flutter. The Android build uses
`src/main/cpp/Android.mk` to build `libhost4_retroarch.so` (arm64, GLES2/EGL,
OpenSL ES and dynamic cores).

## Checkout and build

From the Host4 repository root, run this once after cloning and after changing
the recorded submodule revision. The same command is the checkout step for CI;
the source is the public libretro/RetroArch repository on GitHub.

```sh
git submodule update --init --checkout -- third_party/retroarch
```

From the Pantas repository run `flutter pub get`, then in `android/` run
`./gradlew :host4_flutter_libretro:assembleDebug :app:assembleMobileDebug`.

## Updating RetroArch

The Host4 gitlink at `third_party/retroarch` pins the official RetroArch
master commit `92514b458027008fe7cca3680bc5f3c7e125725c`. The plugin
compiles the checked-out sources directly using Android NDK 29.0.14206865.
The NDK version follows the pinned revision's Phoenix Gradle project.

When upgrading, fetch the desired upstream revision, check it out in the
submodule and review the upstream build and driver changes. Build the plugin
and Launcher and verify the packaged libraries before staging the new gitlink.

## Bundled Android arm64 cores

These prebuilt cores were downloaded from Libretro Buildbot on 2026-12-07.
Each archive member is packaged under `src/main/jniLibs/arm64-v8a/lib<core>_libretro.so`.
The nightly URLs track the latest build. The SHA-256 values identify the exact uncompressed binaries in this checkout.

| Core | Official archive | SHA-256 of the .so |
| --- | --- | --- |
| fceumm | [fceumm_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/fceumm_libretro_android.so.zip) | `dd8d04bbd203abde4559d53e878c9937a8a9d862eb95dd0d67d9719dca509666` |
| genesis_plus_gx | [genesis_plus_gx_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/genesis_plus_gx_libretro_android.so.zip) | `20723c106d23177dc38f69b1415021ed7acec0ac54927dca3cbb0e20937692e1` |
| mgba | [mgba_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/mgba_libretro_android.so.zip) | `83fca13b5bdb778cc26afe1c8127b37646c0157e764d7cb1abba39d0fd44c490` |
| snes9x | [snes9x_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/snes9x_libretro_android.so.zip) | `bf9d138d0c0ed37a03bbc6d66a7ce64893d430eccd62b6ee1b785dd6c17df5dc` |

FCEUmm covers NES, Genesis Plus GX covers Mega Drive, mGBA covers GB/GBC/GBA, and Snes9x covers SNES.
Flutter game sessions continue to use their existing backends until the embedded Android host is implemented.

# Android native build

Pantas discovers this plugin through Flutter. The Android build uses
`src/main/cpp/Android.mk` to build `libhost4_retroarch.so` (`armeabi-v7a` and `arm64-v8a`, GLES2/EGL,
AAudio, OpenSL ES and dynamic cores).

Host4 supplies an explicit configuration, so it imports RetroArch's Android
device defaults for audio only. The pinned revision prefers AAudio from API 27
and loads it at runtime. If AAudio fails to open at startup, Host4 asks
RetroArch to retry with OpenSL ES before presenting the first frame.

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

## Pantas core delivery

When Pantas supplies its own core directories or sets `-PcoreDelivery`, the
plugin omits its legacy bundle and packages the NDK shared C++ runtime for
both ABIs. For a universal build use `-Ptarget-platform=android-arm,android-arm64`.
The application loads only cores matching the process ABI.

- For `bundled`, populate `libretro_cores/android/<abi>/lib<core>_libretro.so`
  in the Pantas checkout for each ABI.
- For `local`, `ra` and `company`, provide `libretro_cores/catalog/pantas-cores.txt`
  for ARM64 and `pantas-cores-armeabi-v7a.txt` in the same folder for ARM32.
  Each line contains a core ID, a space and the SHA-256 of the uncompressed library.

## Legacy bundled Android arm64 cores

These prebuilt cores were downloaded from Libretro Buildbot on 2026-12-07 and 2026-12-08.
Each archive member is packaged under `src/main/jniLibs/arm64-v8a/lib<core>_libretro.so`.
The nightly URLs track the latest build. The SHA-256 values identify the exact uncompressed binaries in this checkout.

Versions come from each core’s `retro_get_system_info().library_version` on PHN110. Download dates record when the project acquired the binary.

| Core | Reported version | Download date | Official archive | SHA-256 of the .so |
| --- | --- | --- | --- | --- |
| fceumm | `(SVN) fb919fb` | 2026-12-07 | [fceumm_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/fceumm_libretro_android.so.zip) | `dd8d04bbd203abde4559d53e878c9937a8a9d862eb95dd0d67d9719dca509666` |
| genesis_plus_gx | `v1.7.4 51348f6` | 2026-12-07 | [genesis_plus_gx_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/genesis_plus_gx_libretro_android.so.zip) | `20723c106d23177dc38f69b1415021ed7acec0ac54927dca3cbb0e20937692e1` |
| mgba | `0.11-205-1cf9aba` | 2026-12-07 | [mgba_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/mgba_libretro_android.so.zip) | `83fca13b5bdb778cc26afe1c8127b37646c0157e764d7cb1abba39d0fd44c490` |
| snes9x | `1.63 f79edac` | 2026-12-07 | [snes9x_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/snes9x_libretro_android.so.zip) | `bf9d138d0c0ed37a03bbc6d66a7ce64893d430eccd62b6ee1b785dd6c17df5dc` |
| armsx2 | `ec01139` | 2026-12-08 | [armsx2_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/armsx2_libretro_android.so.zip) | `69cf2f7a2a07a5fae3a3268d8758df67b8c2b28b9de77e9562d01484e21bc06c` |
| azahar | `2127.1` | 2026-12-08 | [azahar_libretro.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/azahar_libretro.so.zip) | `e5eef3b68639d08dcfd48771ef5d1e2b65e458b9330b896bbcfb72b37ec348e1` |
| desmume | `git 95b4d79` | 2026-12-08 | [desmume_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/desmume_libretro_android.so.zip) | `d4c4147f6cec697011815b456ed458f34aa0b711864f1c533234cb42230612e2` |
| dolphin | `2609.0.171+ef51acdf91` | 2026-12-08 | [dolphin_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/dolphin_libretro_android.so.zip) | `a011aee3cce121d161ea91c05f35e5f4348401aae9b78ff641a6fb12168d9149` |
| fbalpha2012_cps1 | `v0.2.97.28` | 2026-12-08 | [fbalpha2012_cps1_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/fbalpha2012_cps1_libretro_android.so.zip) | `1551697c5008f133ac902ef1b7454c1077d1dbc2c15a6c3012c0e22760257e4b` |
| fbalpha2012_neogeo | `v0.2.97.29 e092097` | 2026-12-08 | [fbalpha2012_neogeo_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/fbalpha2012_neogeo_libretro_android.so.zip) | `093fc2ef0dc3023c3c5c008ed8ae107fb48fada73cec5b5a4d357b199d5bea92` |
| fbneo | `v1.0.0.03 261207 GITa576472` | 2026-12-08 | [fbneo_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/fbneo_libretro_android.so.zip) | `e1ae9d18dff8fff5c28903c2fa86b1064b3a211ac2ea8b2200ccb73f43f9e802` |
| flycast | `a6d31a4` | 2026-12-08 | [flycast_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/flycast_libretro_android.so.zip) | `3c9b53d24322e3faedc2b816bbe99b4102ecda8e457a460a5dee7acfbae396ed` |
| gearsystem | `3.9.27-11-g6228ee0` | 2026-12-08 | [gearsystem_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/gearsystem_libretro_android.so.zip) | `f63e8f353441d5fb5e0e161adc3411873b588cd8a5a9b5f942eb38de4f6b4d21` |
| mame2003_plus | `bc286cb` | 2026-12-08 | [mame2003_plus_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/mame2003_plus_libretro_android.so.zip) | `c01fcffa58b4fa739a2a2b7ed3795d7f2e3ad965e4745290292a796365955680` |
| mednafen_ngp | `v1.29.0.0 a50d5ac` | 2026-12-08 | [mednafen_ngp_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/mednafen_ngp_libretro_android.so.zip) | `f00e0c5b4915d1d3c0e671aeacfc400dfc4cae018968b50de7212e379421aa47` |
| mednafen_pce_fast | `v1.31.0.0 2e08e70` | 2026-12-08 | [mednafen_pce_fast_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/mednafen_pce_fast_libretro_android.so.zip) | `1e6c2bd185203b652eca55f4b34178ab97f43213532d810efaae2155f37be52b` |
| mednafen_wswan | `v0.9.35.1` | 2026-12-08 | [mednafen_wswan_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/mednafen_wswan_libretro_android.so.zip) | `ffa49f8984a9afc72af507cab13a50a34fd1c22f035e2f35b4120747a69a29b7` |
| mupen64plus_next_gles3 | `3.0-Vulkan 8623e49` | 2026-12-09 | [mupen64plus_next_gles3_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/mupen64plus_next_gles3_libretro_android.so.zip) | `41e3733bab6c5cda6e6d883c7599635f2e05285572d6a7e68d8b3f95c5df2815` |
| pcsx_rearmed | `r26 7392607` | 2026-12-08 | [pcsx_rearmed_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/pcsx_rearmed_libretro_android.so.zip) | `de0baf83bd08044dacc87b0e5b062eab2a4347dac5a05391455873d321376ff1` |
| ppsspp | `5371a01` | 2026-12-08 | [ppsspp_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/ppsspp_libretro_android.so.zip) | `db5d6c10abaef280d8800c8460d50dae8902fff23a792c49a235b112010c0c02` |
| yabause | `v0.9.15 8926b0c` | 2026-12-08 | [yabause_libretro_android.so.zip](https://buildbot.libretro.com/nightly/android/latest/arm64-v8a/yabause_libretro_android.so.zip) | `4228569aafefff15943744cf3811fc2026bdd0bd73689cb1ed385e197321f061` |

Both Android flavors package the same 21 cores for 29 Launcher platform IDs. Switch retains its external launch route.


The plugin runs one RetroArch session at a time. A session calls upstream
`rarch_main()` once on its own thread. The upstream runloop drives frames and
consumes Flutter commands through the platform UI event hook. Each game view has
its own control channel and reports launch after rendering its first game
frame. On Android installs that leave libraries inside the APK, the plugin
copies the selected core from the base or ABI split APK to its private code
cache so RetroArch can open it by absolute path.

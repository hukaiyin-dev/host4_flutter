# RetroArch iOS 嵌入运行时

当前打包的 arm64 运行库使用 RetroArch 1.22.2（92514b458027008fe7cca3680bc5f3c7e125725c）。二进制校验值与 runtime-version.json 一致。iOS 端使用上游原有的 EAGL 共享组，供 Dolphin 和前端共享渲染纹理。

本版本的 ra_embed_start 接受 core、ROM、配置路径和 SRAM 四个参数。宿主在启动后挂载返回的视图。旧版 1.19.1 的五参数接口与此版本不兼容。

补丁增加无独立窗口的启动入口、游戏视图、按键与摇杆轴注入、暂停/恢复、重置、即时存档和 SRAM 接口，并将 iOS 目标构建为动态库、移除 Widget 构建依赖。Host4 生成临时 RA 配置，将 Pantas 准备的 BIOS 与存档目录传入运行时；Pantas 仍负责 core、ROM 准备和游戏页面。嵌入运行时不进入 RetroArch 菜单，但二进制尚未裁掉全部菜单源码。

iOS 和 Android 共用 `native/host4_audio.h`。iOS 在内置扬声器和有线耳机上请求 5 ms 回调，按实际周期决定是否缩短缓冲。切换输出、回退或退出时恢复原偏好。修改共用头文件或嵌入补丁后需要重建运行库，并同步更新 `runtime-version.json` 中的校验值。

在 Host4 仓库根目录执行以下命令即可重建，不需要依赖某台机器的临时源码目录：

```sh
git submodule update --init --checkout -- third_party/retroarch
packages/host4_flutter_libretro/ios/RetroArch/scripts/build-runtime.sh
```

脚本会校验 RetroArch commit，创建临时 worktree，应用补丁，使用 `pkg/apple/RetroArch.xcworkspace` 的 `RetroArch iOS Release` scheme 构建，并生成 `RetroArchRuntime.xcframework`。构建产物仍需用 `nm -gU` 核对 `ra_embed_*` 导出符号，用 `xcrun vtool -show-build` 核对最低系统版本。

嵌入启动必须使用 `--config` 读取宿主生成的配置，iOS 默认配置路径不可覆盖这个显式路径。当前配置选择 OpenGL ES 视频驱动；切换回 Metal 前需给宿主补齐 RetroArch 的 shader 资源。原生视图占满游戏区域，由运行时处理游戏画面比例，Flutter 在其上绘制虚拟按键。

同一进程内关闭后重开游戏时，`ra_embed_stop` 在 `retroarch_main_quit()` 后调用 RA 原有的 `main_exit(NULL)`，同步释放 core 与音视频驱动。RA 的进程退出路径会留下 `RUNLOOP_FLAG_SHUTDOWN_INITIATED`；嵌入路径在下次启动前清除该退出标志。宿主保留 RetroArch Framework 的加载句柄；退出请求在 Flutter 控制器内只发送一次，避免旧视图销毁时再次停止新会话。

当前二进制仅支持 arm64 真机。逐平台验收记录见 Pantas Notes《模拟器逐平台验收与上下文交接》。

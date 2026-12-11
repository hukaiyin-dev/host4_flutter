# RetroArch iOS 嵌入运行时

`Frameworks/RetroArchRuntime.xcframework` 是从本机 RetroArch 1.19.1 源码快照构建的 iOS 15+ arm64 动态 Framework，用于 Pantas 已映射的 iOS 平台。原始快照位于 `RetroTest/RetroArch`，没有 Git 元数据；`retroarch-1.19.1-embed.patch` 记录了为嵌入 Flutter 所做的源码改动。

补丁增加无独立窗口的启动入口、游戏视图、按键与摇杆轴注入、暂停/恢复、重置、即时存档和 SRAM 接口，并将 iOS 目标构建为动态库、移除 Widget 构建依赖。Host4 生成临时 RA 配置，将 Pantas 准备的 BIOS 与存档目录传入运行时；Pantas 仍负责 core、ROM 准备和游戏页面。嵌入运行时不进入 RetroArch 菜单，但二进制尚未裁掉全部菜单源码。

重建时使用 `pkg/apple/RetroArch.xcworkspace` 的 `RetroArch iOS Release` scheme（workspace 包含本地 AltKit），设置 `IPHONEOS_DEPLOYMENT_TARGET=15.0`、`GCC_SYMBOLS_PRIVATE_EXTERN=NO`。把构建出的动态库复制到 Framework 后，将安装名设为 `@rpath/RetroArchRuntime.framework/RetroArchRuntime`，并移除原 RetroArch App 的代码签名，让宿主 App 以 `com.host4.RetroArchRuntime` 重新签名。用 `nm -gU` 核对 `ra_embed_*` 导出符号，用 `xcrun vtool -show-build` 核对最低系统版本。

嵌入启动必须使用 `--config` 读取宿主生成的配置，iOS 默认配置路径不可覆盖这个显式路径。当前配置选择 OpenGL ES 视频驱动；切换回 Metal 前需给宿主补齐 RetroArch 的 shader 资源。原生视图占满游戏区域，由运行时处理游戏画面比例，Flutter 在其上绘制虚拟按键。嵌入模式隐藏 RA 自带的 HelperBar 和屏幕通知，避免辅助栏箭头及未适配字体的提示覆盖 Pantas 画面；RA 日志仍可从系统日志读取。如需键盘、触屏鼠标或方向锁定入口，应由宿主界面提供。

同一进程内关闭后重开游戏时，`ra_embed_stop` 在 `retroarch_main_quit()` 后调用 RA 原有的 `main_exit(NULL)`，同步释放 core 与音视频驱动。RA 的进程退出路径会留下 `RUNLOOP_FLAG_SHUTDOWN_INITIATED`；嵌入路径在清理完成后清除该退出标志，再移除游戏视图。宿主保留 RetroArch Framework 的加载句柄；退出请求在 Flutter 控制器内只发送一次，避免旧视图销毁时再次停止新会话。

当前二进制只有真机 arm64 slice，不能用于 iOS 模拟器。2026-12-08 已在真机完成 21 个有游戏的平台的启动与画面抽查；逐项结果见游戏平台验证表。音频、输入和存档尚未逐平台验收。重新构建或升级 RetroArch 时，需先确定可追溯的上游提交，再重新核对并移植补丁。

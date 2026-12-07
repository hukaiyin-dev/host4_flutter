# RetroArch iOS 嵌入运行时

`Frameworks/RetroArchRuntime.xcframework` 是从本机 RetroArch 1.19.1 源码快照构建的 iOS 15+ arm64 动态 Framework，用于 Pantas 已映射的 iOS 平台。原始快照位于 `RetroTest/RetroArch`，没有 Git 元数据；`retroarch-1.19.1-embed.patch` 记录了为嵌入 Flutter 所做的源码改动。

补丁增加无独立窗口的启动入口、游戏视图、按键与摇杆轴注入、暂停/恢复、重置、即时存档和 SRAM 接口，并将 iOS 目标构建为动态库、移除 Widget 构建依赖。Host4 生成临时 RA 配置，将 Pantas 准备的 BIOS 与存档目录传入运行时；Pantas 仍负责 core、ROM 准备和游戏页面。嵌入运行时不进入 RetroArch 菜单，但二进制尚未裁掉全部菜单源码。

重建时只编译 `RetroArchiOS` 目标，设置 `RA_IPHONEOS_DEPLOYMENT_TARGET=15.0`、`IPHONEOS_DEPLOYMENT_TARGET=15.0`、`GCC_SYMBOLS_PRIVATE_EXTERN=NO`、`DEAD_CODE_STRIPPING=NO`、`STRIP_INSTALLED_PRODUCT=NO`、`CODE_SIGNING_ALLOWED=NO`。最后把动态库的安装名设为 `@rpath/RetroArchRuntime.framework/RetroArchRuntime`，封装为 XCFramework；用 `nm -gU` 核对 `ra_embed_*` 导出符号，用 `xcrun vtool -show-build` 核对最低系统版本。

当前二进制只有真机 arm64 slice。它不能用于 iOS 模拟器；重新构建或升级 RetroArch 时，需先确定可追溯的上游提交，再重新核对并移植补丁。全部平台仅完成代码接入，尚未完成逐平台真机游戏、音频和存档验证；GBC 是首个待实测平台。

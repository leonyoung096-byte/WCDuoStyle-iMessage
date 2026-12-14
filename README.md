# WCDuoStyle（定制版 / Custom）

基于上游 DuoStyle 1.3.0 的定制版本，在保留液态玻璃的基础上，加入了 iMessage 风格气泡渲染等聊天页定制。

A customized build based on upstream DuoStyle 1.3.0. It keeps the liquid glass and adds iMessage-style bubble rendering and other chat-page customizations.

## 上游 / Upstream

- 上游插件：[5hux1n/WCDuoStyle](https://github.com/5hux1n/WCDuoStyle)，作者 Junhong，许可证 [MIT](LICENSE)。
- Upstream: [5hux1n/WCDuoStyle](https://github.com/5hux1n/WCDuoStyle) by Junhong, licensed under [MIT](LICENSE).

## 定制内容 / Customizations

iMessage 风格气泡、透明小胶囊、定位地图贴合、长消息切片、头像跟随尾巴、输入栏防卡高。

iMessage-style bubbles, transparent mini pills, location map fitting, long-message slicing, avatar following the tail, and input-bar anti-stuck fix.

## 运行环境 / Environment

- 设备 / Device：iPhone 16 Pro
- 系统 / iOS：27.0.1
- 微信 / WeChat：8.0.81（定制包，bundle id `com.tencent.xin`）
- 签名 / Signing：全能签

## 安装 / Installation

用全能签把构建出的 `.dylib` 注入到微信 8.0.81 的定制包中，或通过插件管理加载，重启微信后生效。已构建的 dylib 见 [Releases](../../releases)，当前定版为 `WCDuoStyle-1.3.0.dylib`。

Inject the built `.dylib` into the customized WeChat 8.0.81 package with 全能签 (or load it via your plugin manager), then restart WeChat. Prebuilt dylib is in [Releases](../../releases); current build is `WCDuoStyle-1.3.0.dylib`.

## 更新 / Changelog

- 修复已知显示问题。

## 构建 / Build

需要 Theos（Linux 亦可）。从本仓库根目录执行：

Requires Theos (Linux works too). Run from the repo root:

```sh
THEOS=~/theos make package FINALPACKAGE=1 TARGET_CODESIGN=<签名脚本 / signing script>
```

产物为通用 `arm64` + `arm64e` 的 `.dylib`，位于 `.theos/obj/WCDuoStyle.dylib`。

Output is a universal `arm64` + `arm64e` `.dylib` at `.theos/obj/WCDuoStyle.dylib`.

> 注意 / Note：Makefile 末尾的 `before-package` 使用了 macOS 风格的 `sed -i ''`，在 Linux 上会报一个打包错误，可忽略；dylib 本身已正常生成。
>
> The `before-package` step in the Makefile uses macOS-style `sed -i ''`, which errors on Linux during packaging; it can be ignored, the dylib itself builds fine.

## 免责声明 / Disclaimer

本插件仅供学习交流，使用风险自担，与腾讯、微信及上游作者无关；因使用导致的账号、数据问题，作者不承担责任。

This plugin is for learning purposes only. Use at your own risk. Not affiliated with Tencent, WeChat, or the upstream author. The author is not responsible for any account or data issues arising from its use.

**注意 / Note：** 不要在登录状态下用改动过的 bundle ID 短时间重复签名，会导致账号封禁。

**Note:** Do not repeatedly re-sign with a modified bundle ID in a short time while logged in — it can get your account banned.

## 许可证 / License

[MIT](LICENSE)

## 赞赏 / Donate

如果这个插件对你有帮助，欢迎赞赏支持。

If this plugin helps you, donations are welcome.

<img src="donate.svg" width="280" alt="赞赏码">

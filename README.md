# WCDuoStyle（定制版）

基于上游 DuoStyle 1.3.0 的定制版本，在保留液态玻璃的基础上，加入了 iMessage 风格气泡渲染等一系列聊天页定制。

![效果图](screenshot.jpg)

## 上游

- 上游插件：[5hux1n/WCDuoStyle](https://github.com/5hux1n/WCDuoStyle)
- 作者：Junhong（[GitHub](https://github.com/5hux1n)）
- 许可证：[MIT](LICENSE)
- 本仓库基于上游 v1.3.0（commit `970c2f3`）修改，液态玻璃、导航、底栏与安全区调整等核心功能均来自上游；以下定制内容为本仓库新增。

## 定制内容

- **iMessage 风格气泡**：按主题描摹的气泡轮廓（sender / receiver），运行时渲染为独立新图、直接替换微信默认气泡图，而非在原图上叠加。发送方蓝色 `#0091FF`，接收方深色 `#262626` / 浅色 `#E9E9EB`。
- **方向**：文字、语音、通话记录按颜色判定方向；文件、定位等卡片按头像位置判定方向（发送方尾巴在右下，接收方尾巴在左上）。
- **长消息切片**：多行长消息按顶盖 / 中间条 / 底盖三段渲染，中间与两端左右边齐平；发送方长消息尾巴翻到右上角，头像对齐顶部。
- **头像跟随尾巴**：单条消息的发送方头像贴到气泡底部（对齐尾巴）；长消息头像贴顶部；接收方头像保持左上不动。
- **透明小胶囊**：撤回、系统提示、时间、转文字等小胶囊背景变透明（含描边清理）。
- **定位地图**：地图顶部贴合地址分隔线，左右与底部各留 4pt，底部两角圆角、顶部两角直角。
- **输入栏防卡高**：输入栏卡在多行高度时自动回落到单行；键盘弹出、粘贴、快速输入时不干预，不会截断文字或拖慢贴合。

## 运行环境

- 设备：iPhone 16 Pro
- 系统：iOS 27.0.1
- 微信：8.0.81（定制包，bundle id `com.tencent.xin2`）
- 签名：全能签

## 安装

1. 用全能签把本仓库构建出的 `.dylib` 注入到微信 8.0.81 的定制包中，或通过插件管理加载。
2. 重启微信后生效。

已构建的 dylib 见 [Releases](../../releases)。当前定版为 `WCDuoStyle-1.3.0-fix58.dylib`。

## 构建

需要 Theos（Linux 亦可）。从本仓库根目录执行：

```sh
THEOS=~/theos make package FINALPACKAGE=1 TARGET_CODESIGN=<签名脚本>
```

产物为通用 `arm64` + `arm64e` 的 `.dylib`，位于 `.theos/obj/WCDuoStyle.dylib`。

> 注意：Makefile 末尾的 `before-package` 使用了 macOS 风格的 `sed -i ''`，在 Linux 上会报一个打包错误，可忽略；dylib 本身已正常生成。

## 许可证

[MIT](LICENSE)

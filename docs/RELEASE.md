# 雪莲 1.1 · 首个公开版本

**我只是想听张 CD，最后写了个播放器。**

一张盘，一根线，同一台 LG 光驱。在 Windows 上听歌，在 Mac 上看它消失。我叫 AI Agent 一起翻日志、换盘、做对照，终于找到了这台光驱愿意配合的节奏。一次读一个扇区，刚好 2,352 字节。

雪莲能直接播放音乐 CD，也能把歌存成 WAV、FLAC 或 ALAC。工作时把它缩成一小条，想收藏专辑时再打开资料库。中间那朵像素雪莲会跟着转，实时频谱在开发过程中被我亲手砍了。听歌的时候，屏幕也可以休息一下。

**作者**　FFF132（在读取 CD 时）

## 版本内容

- 缩小了盘标里的雪莲。保留旋转盘面，增加置顶迷你播放器。
- 增加本地专辑资料库、手动 MusicBrainz 识别和封面下载。
- 增加 FLAC 与 ALAC，导出新文件后验证解码 PCM。可以按轨选择、取消和重试。
- 支持扇区短读及 I/O 错误重试、AccurateRip v1/v2 校验值、本地 dBAR 比对和 JSON 报告。
- 现阶段支持 Apple Silicon Mac 与 BP55EB40。暂不提供联网 AccurateRip 查库或通用光驱兼容性保证。

## 下载

[下载应用 · Apple Silicon](https://github.com/FFF-666/SnowLotus/releases/download/v1.1/SnowLotus-1.1-macOS-arm64.zip) · [PNG 图标](https://github.com/FFF-666/SnowLotus/releases/download/v1.1/SnowLotus.png) · [macOS 图标](https://github.com/FFF-666/SnowLotus/releases/download/v1.1/SnowLotus.icns) · [校验清单](https://github.com/FFF-666/SnowLotus/releases/download/v1.1/SHA256SUMS.txt)

支持 macOS 14 及以上版本的 Apple Silicon Mac。应用采用本机临时签名，未使用 Developer ID 签名，未经 Apple 公证。首次启动可能被 macOS 拦截。可参照[安全说明](https://support.apple.com/zh-cn/102445)或[从源码编译](../README.md#安装)。

[雪莲非商业源码共享许可 1.0](../LICENSE) 适用于代码和图标等随附资源。禁止商业化和收费。分发原版或改版须免费公开对应源码、保留署名并沿用同一许可。

## 测试与发布检查

| 项目 | 方法 |
| --- | --- |
| 本地构建 | 运行 `./build.sh -O`，再执行 `codesign --verify --deep --strict build/雪莲.app`。 |
| 回归测试 | 运行 `./test.sh`，验证三种格式、解码一致性、扇区重试、取消、重复导出和合成校验记录。 |
| 可选网络测试 | 运行 `./test.sh --online`，使用固定的公开示例 Disc ID，不读取个人 CD。服务繁忙时可稍后重试。 |
| 可选实盘测试 | 退出所有读盘应用。放入首轨长于 40 秒且第二轨长于 5 秒的标准音乐 CD，预备从同一张盘导出的 01.wav 和 02.wav。执行 `./drive-test.sh "/path/to/folder"`。测试程序自身静音，临时导出第一轨后与原文件比较。 |

[主界面](images/lotus-main.png) · [迷你播放器](images/lotus-mini.png) · [关于雪莲](images/lotus-about.png)

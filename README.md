<p align="center"><a href="https://github.com/FFF-666/SnowLotus/releases/download/v1.1/SnowLotus.png"><img src="SnowLotus.png" width="144" alt="像素雪莲，点按下载原图"></a></p>
<h1 align="center">雪莲 · Snow Lotus</h1>
<p align="center">一款为 LG BP55EB40 写的 macOS 音乐 CD 播放器与无损抓轨工具</p>
<p align="center"><strong><a href="https://github.com/FFF-666/SnowLotus/releases/download/v1.1/SnowLotus-1.1-macOS-arm64.zip">下载雪莲 1.1 · Apple Silicon</a></strong>　｜　<a href="https://github.com/FFF-666/SnowLotus/releases/download/v1.1/SnowLotus.png">图标 PNG</a>　｜　<a href="https://github.com/FFF-666/SnowLotus/releases/download/v1.1/SnowLotus.icns">图标 ICNS</a></p>
<p align="center"><a href="#安装">安装</a> · <a href="#听歌和抓轨">使用</a> · <a href="docs/READING.md">读盘实验</a> · <a href="docs/RELEASE.md">更新记录</a></p>

## 一连接 Mac 就掉盘，怎么办？

我想听一张 CD。光驱转了，Mac 认了，连 17 首歌的时长都列好了。

我一点播放，光驱下班了。

同一台光驱，接到 Windows 笔记本上又能读。我换回 Mac，塞进光驱附赠的软件盘，居然一口气读完了 516 个文件。合着它喜欢上班，唯独不喜欢听歌。

于是我叫来一个 AI Agent，原本只想请它帮我查查日志。查着查着，我们试了个有点笨的办法。绕开访达里看到的 AIFF 文件，直接从光驱一次只拿一个音频扇区，**每次 2,352 字节**。第一首完整读完。换成每次四个扇区再读一遍，结果逐字节相同。

我本来只缺一个播放键。后来又想，既然都写了，能不能加个进度条？再加个无损导出？盘面中间那朵花能不能小一点？

于是有了雪莲。花也小了。

![雪莲主界面，左侧是银色 CD 和播放控制，右侧是 17 条音轨及导出选项](docs/images/lotus-main.png)

> **先确认设备。** 当前版本专门匹配 LG / HL-DT-ST BP55EB40，支持单区段、双声道音乐 CD。只在 Apple Silicon、macOS 15.7、光驱固件 1.01 上做过实盘验证。它不安装驱动、不刷固件，也不修复物理掉电。其他型号、混合模式盘、DVD、蓝光电影和刻录不在当前范围内。

## 安装

### 下载应用

在 [Releases](https://github.com/FFF-666/SnowLotus/releases/tag/v1.1) 下载 `SnowLotus-1.1-macOS-arm64.zip`，解压后将「雪莲」拖进「应用程序」。需要 Apple Silicon Mac 和 macOS 14 或更高版本。

应用采用本机临时签名，未经 Apple 公证。macOS 可能阻止首次打开。请先核对来源和 [SHA-256 清单](https://github.com/FFF-666/SnowLotus/releases/download/v1.1/SHA256SUMS.txt)，并参考 [Apple 的安全说明](https://support.apple.com/zh-cn/102445)。也可以从下方源码自行构建。

### 从源码构建

需要能提供 Swift 5.10 及以上工具链的 Xcode 或 Command Line Tools。首次构建前可运行 `xcode-select --install`。没有第三方运行库。

```sh
git clone --branch v1.1 https://github.com/FFF-666/SnowLotus.git
cd SnowLotus
./build.sh -O
open build/雪莲.app
```

构建产物使用本机临时签名。可以退出应用后将它拖入「应用程序」。已安装版本和构建目录中的版本请只打开一个，以免同时访问同一台光驱。

## 听歌和抓轨

1. **放盘。** 退出其他正在读盘的程序。若系统总是打开「音乐」，连接光驱后，在[系统设置的「CD 与 DVD」](https://support.apple.com/zh-cn/guide/mac-help/mchlp2397/mac)中将音乐 CD 操作设为「忽略」。
2. **听歌。** 点击曲名，空格暂停或继续。按进度条跳转，左侧箭头切换顺序播放、单曲循环和列表循环。按 ⇧⌘M 开关置顶迷你播放器。
3. **认专辑。** 点右上角地球，主动发起查询，再从返回的发行版本中选择。匹配后在本机显示封面、歌手和曲名。查不到也能播放。
4. **抓轨。** 勾选要保存的音轨，留空则导出全部。点底部格式菜单选 WAV、FLAC 或 ALAC，再按 ⌘E 选目录。导出时暂停播放。每张 CD 单独建文件夹，ALAC 使用 .m4a 容器。
5. **看校验。** 新文件在保存前会解码并核对原始 PCM 的 SHA-256。完成后点盾牌，查看 AccurateRip v1/v2 校验值、重读情况并保存 JSON 报告。可以导入合法取得的同盘 dBAR 参考文件。**没有参考文件时只计算校验值，不会显示已匹配。**
6. **离线听。** ⌘O 打开资料库，已导出的文件夹会自动加入，也能手动添加 44.1 kHz 双声道 WAV、FLAC 和 ALAC。移除条目会保留原文件。按 ⌘R 刷新并切回光盘。

<p align="center"><img src="docs/images/lotus-mini.png" width="384" alt="迷你播放器"></p>

| 遇到的情况 | 可以怎么处理 |
| --- | --- |
| 音轨能列出，播放却中断 | 确认其他程序已停止读取，换线或直连电脑，重新放盘后按 ⌘R。 |
| 某一首反复卡在同一位置 | 在滑杆图标里调整扇区重试次数，默认两次，最多五次。也可先勾选其他音轨。 |
| 导出被中断 | 重新选同一格式和目录。能解码且格式、时长匹配的同名文件会跳过，不会覆盖。要重新抓取，请选新目录。 |
| 找不到歌名或封面 | 可能没有精确匹配，或在线服务暂时不可用。曲目编号仍可用。 |

## 隐私与校验范围

- 光盘播放、抓轨和本地资料库都可离线使用。资料库索引、选定的专辑信息和封面保存在 `~/Library/Application Support/SnowLotus/library.json`。删除它会重置这些记录，音频仍在原处。
- 手动识别会向 [MusicBrainz](https://musicbrainz.org/doc/MusicBrainz_API) 发送 Disc ID，选择版本后使用发行版 ID 向 [Cover Art Archive](https://musicbrainz.org/doc/Cover_Art_Archive/API) 请求封面。标识可以透露所听的专辑。不会上传音频或本地文件名。封面权利归各自权利人，曲目信息保存在本地索引，未写入音频标签。
- AccurateRip 数据库[要求第三方事先取得许可](https://www.accuraterip.com/3rdparty-access.htm)。雪莲只做本地计算和文件比对，不访问数据库，不随应用分发参考数据。有关偏移、静默读错和超时的限制，见[技术说明](docs/READING.md)。

## 参与开发

`./test.sh` 在临时目录生成测试样本，无需光驱。加 `--online` 时会查询公开示例专辑和封面。实盘测试步骤见[发布检查清单](docs/RELEASE.md)。

如果你也遇到掉盘，欢迎附上光驱型号、固件版本、macOS 版本、连接方式、光盘类型，以及卡住的是列目录、播放、跳转还是导出。请勿附上完整系统日志、个人路径或音乐文件。

<p align="center"><img src="docs/images/lotus-about.png" width="260" alt="关于雪莲，作者 FFF132（在读取 CD 时）"></p>
<p align="center">FFF132（在读取 CD 时）</p>

## 许可

**[雪莲非商业源码共享许可 1.0](LICENSE) · Noncommercial source-available**

个人可以免费使用、研究和修改。向他人提供原版或改版时，必须免费公开该版本的完整对应源码，附上同一许可并保留署名。禁止商业使用、收费分发、广告变现和商业产品集成。仅自己使用的修改无需公开。具体条件以 [LICENSE](LICENSE) 为准。

由于限制商业使用，本项目不属于 [OSI 所定义的开源软件](https://opensource.org/osd)。外部服务、音乐和封面不在这份许可的授权范围内。

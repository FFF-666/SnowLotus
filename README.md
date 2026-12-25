<p align="center"><a href="https://github.com/FFF-666/SnowLotus/releases/download/v1.2.1/SnowLotus.png"><img src="SnowLotus.png" width="144" alt="像素雪莲，点按下载原图"></a></p>
<h1 align="center">雪莲 · Snow Lotus</h1>
<p align="center"><strong>Mac 上一听歌就下班的光驱，让它回来上班。</strong><br>为 LG BP55EB40 写的 macOS 音乐 CD / 数据音乐光盘播放器与无损抓轨工具</p>
<p align="center"><strong><a href="https://github.com/FFF-666/SnowLotus/releases/download/v1.2.1/SnowLotus-1.2.1-macOS-arm64.zip">下载雪莲 1.2.1 · Apple Silicon</a></strong>　｜　<a href="https://github.com/FFF-666/SnowLotus/releases/download/v1.2.1/SnowLotus.png">图标 PNG</a>　｜　<a href="https://github.com/FFF-666/SnowLotus/releases/download/v1.2.1/SnowLotus.icns">图标 ICNS</a></p>
<p align="center"><a href="#安装">安装</a> · <a href="#听歌和抓轨">使用</a> · <a href="docs/READING.md">读盘实验</a> · <a href="docs/RELEASE.md">更新记录</a></p>

## 下载、安装与系统版本选择

| 你的设备 / 系统 | 应该用什么 | 获取方式 |
|---|---|---|
| **Mac（Apple Silicon，macOS 14+）** | **雪莲 `SnowLotus-1.2.1-macOS-arm64.zip`** | [下载 v1.2.1 Release](https://github.com/FFF-666/SnowLotus/releases/tag/v1.2.1) |
| **Mac（Intel x86_64）** | 暂不提供预编译包 | 仅在 Apple Silicon 上构建与验证 |
| **Windows 10 / 11** | **无需安装雪莲**，直接使用系统自带媒体播放器、foobar2000 或 Exact Audio Copy（EAC） | 雪莲是为绕开 macOS `DiscRecording` 读 CD 掉盘问题而写的；Windows 原生读/抓音频 CD 本身稳定，无需额外套壳 |

**macOS 安装与校验命令：**
```sh
curl -LO https://github.com/FFF-666/SnowLotus/releases/download/v1.2.1/SnowLotus-1.2.1-macOS-arm64.zip
shasum -a 256 SnowLotus-1.2.1-macOS-arm64.zip   # 与 Release 中 SHA256SUMS.txt 核对
unzip SnowLotus-1.2.1-macOS-arm64.zip
# 将「雪莲.app」拖进「应用程序」；应用为 ad-hoc 签名未公证，首次打开请右键「打开」或在「系统设置 → 隐私与安全性」放行
```

**从源码构建（Apple Silicon，需 Xcode Command Line Tools）：**
```sh
git clone https://github.com/FFF-666/SnowLotus.git && cd SnowLotus
./build.sh -O
```

### v1.2.1 更新亮点
- **歌单内实时搜索（`⌘F`）**：播放音乐 CD、本地专辑或数据音乐盘专辑时，可直接在曲目列表顶部搜索曲名、编号或文件名（支持空格分词多条件匹配）；点按结果立即播放，回车播放首条匹配，`Esc` 清空搜索；输入搜索词时空格键不会误触暂停/播放。
- **跨专辑全盘搜歌**：在 50G / 100G 数据音乐盘的专辑浏览页搜索时，除匹配专辑与歌手外，同步检索全盘歌曲，点击即可跳入对应专辑并直接播放。
- **包含 v1.2 数据音乐盘直读能力**：支持 50G/100G BDXL 数据音乐光盘、`snowlotus-index.json` 索引秒开、44.1–192 kHz 动态 Hi-Res 采样率切换、单曲预缓存 + SHA-256 校验与重读保护，以及 `tools/make_music_disc_index.py` 刻前索引脚本。

## 长话短说

同一台光驱，Windows 上放得好好的，到了 Mac 一按播放就掉盘。供电查了，不是它。最后和 AI Agent 一起翻日志，整出一个邪修方案：绕开系统的读法，**每次只读一个扇区（2,352 字节）**，歌直接放出来了。顺手做成 App，配了朵像素雪莲，就是你现在看到的这个。

## 事情是这样的

**一、光驱下班了**

我只是想听张 CD。光驱转了，Mac 认了，17 首歌连时长都列得清清楚楚。

我按下播放，光驱就下班了。USB 断开，光盘从桌面上消失，只剩我和一个灰掉的播放键。

**二、换到 Windows 上**

同一台光驱，同一张盘，接到 Windows 笔记本上，播放正常，一点毛病没有。

所以光驱没坏，盘也没坏，问题出在 Mac 这边。

**三、先怀疑供电**

光驱掉盘，大家第一个想到的都是供电。我也查了，不是它。

最能说明问题的是光驱自己：同一台 Mac 上，它一口气读完了附赠软件盘里的 516 个文件，大约 601 MB，一次都没掉。

它不是没力气，就是不想陪我听歌。

**四、叫 Agent 来帮忙**

我叫来一个 AI Agent，本来只想让它帮我看看日志，结果越查越深：

- 把「音乐」App 关掉再读，照样掉盘，所以跟音乐 App 没关系；
- 每次掉线前的最后一条命令都是 `0xBE`（READ CD），大约 30 秒超时，然后 USB 重置；
- 那就换个读法：不碰访达里那些 AIFF 文件，直接从原始设备读，**每次只读一个音频扇区**。

第一首歌完整读下来了。

再按每次四个扇区重读一遍，两次结果**逐字节相同**。

看到「完全一致」那一行的时候，我觉得比听歌本身还爽。

**五、做着做着就多了**

我本来只想要一个播放键。

能播了，那加个进度条吧。

能读了，那加个无损导出吧。WAV 有了，FLAC 和 ALAC 也一起加上。

导出总得校验一下，AccurateRip v1/v2 也算上。

导出的歌得有地方放，那就做个本地资料库。

窗口太占地方，再加个置顶的迷你播放器。

盘面中间那朵花好像有点大……那就改小。

**六、挑个图标**

正经 App 得有个像样的图标。最后选了这朵像素雪莲：深蓝底、冰白色花瓣、三颗朱红色花蕊。播放的时候，它会跟着盘面一起转。

实时频谱也做过，后来被我自己删了。听歌的时候，屏幕也歇一会儿吧。

**七、发出来**

打包好，签上名（本机临时签名，没走 Apple 公证），源码放上 GitHub。

如果你的 Mac 也接着一台一听歌就掉盘的光驱，希望雪莲能帮上忙。

| | Windows | Mac 直接读 | Mac + 雪莲 |
| --- | --- | --- | --- |
| 认盘、列出音轨 | 正常 | 正常 | 正常 |
| 播放音乐 CD | 正常 | 约 30 秒后掉盘 | 正常 |
| 无损抓轨 | 没试（光顾着听歌了） | 掉盘 | WAV / FLAC / ALAC |

![雪莲主界面，左侧是银色 CD 和播放控制，右侧是 17 条音轨及导出选项](docs/images/lotus-main.png)

> [!IMPORTANT]
> **用之前先看看你的光驱。** 雪莲目前只适配这一台机器：LG / HL-DT-ST BP55EB40，支持单区段、双声道音乐 CD。只在 Apple Silicon、macOS 15.7、光驱固件 1.01 上实际测过。它不装驱动、不刷固件，硬件本身断电它也救不了。其他型号、混合模式盘、DVD、蓝光电影和刻录暂时都不支持。

## 安装

### 下载应用

在 [Releases](https://github.com/FFF-666/SnowLotus/releases/tag/v1.1) 下载 `SnowLotus-1.1-macOS-arm64.zip`，解压后把「雪莲」拖进「应用程序」。需要 Apple Silicon Mac，macOS 14 或更高版本。

应用用的是本机临时签名，没经过 Apple 公证，第一次打开时 macOS 可能会拦一下。打开前请先核对来源和 [SHA-256 清单](https://github.com/FFF-666/SnowLotus/releases/download/v1.1/SHA256SUMS.txt)，处理方法见 [Apple 的安全说明](https://support.apple.com/zh-cn/102445)。不放心的话，也可以按下面的步骤自己编译。

### 从源码构建

需要 Xcode 或 Command Line Tools，Swift 5.10 及以上。第一次构建前可以先运行 `xcode-select --install`。不依赖任何第三方库。

```sh
git clone --branch v1.1 https://github.com/FFF-666/SnowLotus.git
cd SnowLotus
./build.sh -O
open build/雪莲.app
```

编译出来的应用同样是本机临时签名，退出后可以拖进「应用程序」。已安装的版本和构建目录里的版本请只开一个，免得两个同时去读同一台光驱。

## 听歌和抓轨

1. **放盘。** 先退出其他正在读盘的程序。如果每次一放盘系统就打开「音乐」，可以在[系统设置的「CD 与 DVD」](https://support.apple.com/zh-cn/guide/mac-help/mchlp2397/mac)里把音乐 CD 的操作改成「忽略」。
2. **听歌。** 点曲名开始播放，空格键暂停或继续。拖进度条跳转，左侧箭头切换顺序播放、单曲循环和列表循环。⇧⌘M 打开或关闭置顶迷你播放器。
3. **识别专辑。** 点右上角的地球图标手动查询，再从结果里选对应的发行版本。匹配后会显示封面、歌手和曲名。查不到也不影响播放。
4. **抓轨。** 勾选要保存的音轨，不勾就导出全部。在底部格式菜单里选 WAV、FLAC 或 ALAC，按 ⌘E 选择保存位置。导出时会暂停播放。每张 CD 单独一个文件夹，ALAC 保存为 .m4a。
5. **看校验。** 新文件保存前会先解码，核对原始 PCM 的 SHA-256。导出完成后点盾牌图标，可以看到 AccurateRip v1/v2 校验值和重读情况，并保存 JSON 报告。也可以导入合法取得的同一张盘的 dBAR 参考文件。**没有参考文件时只算校验值，不会显示「已匹配」。**
6. **离线听。** ⌘O 打开资料库，导出过的文件夹会自动加进来，也可以手动添加 44.1 kHz 双声道的 WAV、FLAC 和 ALAC。从资料库移除不会删除原文件。⌘R 刷新并切回光盘。

<p align="center"><img src="docs/images/lotus-mini.png" width="384" alt="迷你播放器"></p>

| 遇到的情况 | 可以这样处理 |
| --- | --- |
| 音轨能列出来，一播放就断 | 确认其他程序没在读盘，换根线或直接插电脑，重新放盘后按 ⌘R。 |
| 某一首总卡在同一个地方 | 在滑杆图标里调高扇区重试次数，默认 2 次，最多 5 次。也可以先导出其他音轨。 |
| 导出到一半断了 | 选同样的格式和目录重新导出。能正常解码、格式和时长都对的同名文件会跳过，不会被覆盖。想全部重抓，换个新目录。 |
| 找不到歌名或封面 | 可能没有完全匹配的结果，或者在线服务暂时连不上。不影响按曲目编号播放。 |

## 隐私与校验范围

- 播放光盘、抓轨和本地资料库都可以离线使用。资料库索引、选好的专辑信息和封面存在 `~/Library/Application Support/SnowLotus/library.json`，删掉这个文件就能重置这些记录，音频文件不受影响。
- 手动识别时会向 [MusicBrainz](https://musicbrainz.org/doc/MusicBrainz_API) 发送 Disc ID，选好版本后再用发行版 ID 向 [Cover Art Archive](https://musicbrainz.org/doc/Cover_Art_Archive/API) 请求封面。这些标识能看出你在听哪张专辑，但不会上传音频或本地文件名。封面版权归各自的权利人，曲目信息只存在本地索引里，不会写进音频标签。
- AccurateRip 数据库[要求第三方事先取得许可](https://www.accuraterip.com/3rdparty-access.htm)。雪莲只在本地计算和比对文件，不访问这个数据库，也不附带任何参考数据。偏移、读错没报错、超时这些情况的限制，见[技术说明](docs/READING.md)。

## 参与开发

`./test.sh` 会在临时目录里生成测试样本，不需要光驱。加上 `--online` 会顺便查询公开的示例专辑和封面。用真实光盘测试的步骤见[发布检查清单](docs/RELEASE.md)。

如果你的光驱也掉盘，欢迎提 issue，请附上这些信息：

- 光驱型号和固件版本
- macOS 版本，以及光驱是怎么连到电脑上的
- 光盘类型
- 卡在哪一步：列出音轨、播放、跳转，还是导出

请不要附完整的系统日志、个人路径或音乐文件。

<p align="center"><img src="docs/images/lotus-about.png" width="260" alt="关于雪莲，作者 FFF132（在读取 CD 时）"></p>
<p align="center">FFF132（在读取 CD 时）</p>

## 许可

**[雪莲非商业源码共享许可 1.0](LICENSE) · Noncommercial source-available**

个人可以免费使用、研究和修改。如果把原版或改版提供给别人，必须免费公开这个版本的完整源码，附上同一份许可并保留署名。禁止商业使用、收费分发、广告变现和集成到商业产品中。只给自己用的修改不需要公开。具体以 [LICENSE](LICENSE) 为准。

因为限制了商业使用，严格来说本项目是「源码公开」，不属于 [OSI 定义的开源软件](https://opensource.org/osd)。外部服务、音乐和封面不在本许可的授权范围内。

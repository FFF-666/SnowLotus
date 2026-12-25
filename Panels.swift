import SwiftUI

enum SheetType: String, Identifiable {
    case library = "音乐资料库", info = "在线识别专辑", settings = "读取与导出", verify = "抓轨校验"
    var id: String {
        rawValue
    }
}

struct Mini: View {
    @ObservedObject var p: Player
    var body: some View {
        HStack(spacing: 11) {
            ZStack {
                Circle().fill(AngularGradient(
                    colors: [Color(0x839AA9), .ivory, .jade, .mist, .white, .mist],
                    center: .center
                ))
                Image(nsImage: discLabel).resizable().clipShape(Circle()).padding(14)
            }.frame(width: 56, height: 56)
            VStack(spacing: 4) {
                HStack {
                    Text(p.current.map(p.name) ?? "雪莲").font(.system(size: 14, weight: .medium)).lineLimit(1)
                    Spacer()
                    Text(clockText(p.elapsed)).font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.mist)
                    IconKey(icon: "xmark", hint: "关闭迷你播放器", size: 12, tint: .mist) { p.toggleMini() }
                }
                HStack(spacing: 6) {
                    Text(p.exporting ? p.notice : (p.album?.artist ?? (p.dataDisc != nil ? "雪莲 · \(p.dataDisc!.mediaKind)" : (p.local == nil ? "雪莲 · CD" : "雪莲 · 本地"))))
                        .font(.system(size: 12)).foregroundStyle(Color.mist).lineLimit(1)
                    Spacer()
                    IconKey(icon: "backward.end.fill", hint: "上一首") { p.step(-1) }
                    IconKey(
                        icon: p.playing ? "pause.fill" : "play.fill",
                        hint: "播放或暂停",
                        size: 18,
                        tint: .jade
                    ) { p.toggle() }
                    IconKey(icon: "forward.end.fill", hint: "下一首") { p.step(1) }
                }.disabled(p.exporting || p.scanning || p.tracks.isEmpty)
            }
        }.padding(.horizontal, 17).frame(width: 384, height: 100)
            .foregroundStyle(Color.ivory).background(
                LinearGradient(colors: [Color(0x203847), Color.ink], startPoint: .topLeading,
                               endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 20)
            )
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.edge))
    }
}

struct Sheet: View {
    @ObservedObject var p: Player
    var kind: SheetType
    @State var search = ""
    @State var message = ""
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Text(kind.rawValue).font(.system(size: 21, weight: .semibold))
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Divider()
            switch kind {
            case .library: library
            case .settings: settings
            case .info: info
            case .verify: verify
            }
            if !message.isEmpty {
                Text(message).font(.callout).foregroundStyle(Color(0xFFB294))
            }
        }.padding(24).frame(width: 548).background(Color.panel).foregroundStyle(Color.ivory)
            .preferredColorScheme(.dark).tint(.jade)
    }

    var library: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                TextField("搜索专辑或文件夹", text: $search).textFieldStyle(.roundedBorder)
                Button("添加文件夹…") {
                    if let u = p.directory("选择音频文件夹", "添加并打开") {
                        do { try p.load(u); dismiss() } catch { message = error.localizedDescription }
                    }
                }
            }
            ScrollView {
                VStack(spacing: 6) {
                    if p.catalog.items.isEmpty {
                        Text("导出的音轨会自动加入这里。也可以添加已有的 WAV、FLAC 或 ALAC 文件夹。").foregroundStyle(Color.mist)
                            .padding(
                                .top,
                                42
                            )
                    }
                    ForEach(p.catalog.items
                        .filter {
                            search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || $0.folder
                                .lastPathComponent.localizedCaseInsensitiveContains(search)
                        }) { item in
                            HStack {
                                Button {
                                    do { try p.load(item.folder); dismiss() } catch {
                                        message = error.localizedDescription
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        let album = item.discID.flatMap { p.catalog.albums[$0] }
                                        Image(nsImage: album?.cover.flatMap { NSImage(data: $0) } ?? logo)
                                            .resizable().scaledToFill().frame(
                                                width: 43,
                                                height: 43
                                            ).clipShape(RoundedRectangle(cornerRadius: 6))
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(item.title).lineLimit(1)
                                            Text("\(item.count) 首 · " +
                                                (album?.artist ?? item.folder.deletingLastPathComponent()
                                                    .lastPathComponent)).font(.caption)
                                                .foregroundStyle(Color.mist)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                IconKey(icon: "folder", hint: "在访达中打开") {
                                    NSWorkspace.shared.open(item.folder)
                                }
                                IconKey(icon: "minus.circle", hint: "从资料库移除，保留文件", tint: .mist) {
                                    p.catalog.items.removeAll { $0.id == item.id }; p.persist()
                                }
                            }.padding(8).background(
                                .white.opacity(0.045),
                                in: RoundedRectangle(cornerRadius: 9)
                            )
                        }
                }
            }.frame(height: 256)
            Text("资料库只记录本机文件夹。移除条目会保留原文件。").font(.callout).foregroundStyle(Color.mist)
        }
    }

    var settings: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("无损格式", selection: $p.codec) {
                ForEach(Codec.allCases, id: \.self) { f in Text(f.rawValue).tag(f) }
            }.pickerStyle(.segmented)
            Text("输出为 44.1 kHz 双声道，ALAC 使用 .m4a 容器。每次新导出后会解码并核对 PCM 数据。").foregroundStyle(Color.mist)
            Divider()
            Stepper("扇区读取失败后重试 \(p.retries) 次", value: $p.retries, in: 0 ... 5)
            Text("下一次开始播放或导出时生效。连续失败会停止，保留已完成的音轨。无法检测光驱静默返回的错误数据。").foregroundStyle(Color.mist)
            Divider()
            HStack {
                Text("最近一次导出")
                Spacer()
                Button("查看校验结果") { p.panel = .verify }.disabled(p.report == nil)
            }
        }
    }

    var info: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("向 MusicBrainz 查询光盘 ID。选定版本后，使用发行版 ID 从 Cover Art Archive 下载封面。音频和文件名留在本机。")
                .foregroundStyle(Color.mist)
            HStack {
                Button(p.online ? "查询中…" : "查询这张 CD") { p.identify() }.disabled(p.online || p.disc == nil)
                if p.online {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                if p.album != nil {
                    Button("恢复音轨编号") { p.forgetMetadata() }.disabled(p.online)
                }
            }
            if let a = p.album {
                HStack {
                    Image(nsImage: a.cover.flatMap { NSImage(data: $0) } ?? logo).resizable().scaledToFit()
                        .frame(
                            width: 60,
                            height: 60
                        )
                    VStack(alignment: .leading) {
                        Text(a.title).bold(); Text(a.subtitle).foregroundStyle(Color.mist)
                    }
                }
            }
            if !p.lookupNote.isEmpty {
                Text(p.lookupNote).foregroundStyle(Color.jade)
            }
            if !p.proposals.isEmpty {
                ScrollView {
                    ForEach(p.proposals) { a in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(a.title).font(.headline)
                                Text(a.subtitle).foregroundStyle(Color.mist)
                                Text(a.tracks.prefix(2).joined(separator: "  /  ")).lineLimit(1)
                                    .font(.caption)
                            }
                            Spacer()
                            Button("使用") { p.choose(a) }.disabled(p.online)
                        }.padding(8).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    }
                }.frame(height: 200)
            }
        }
    }

    var verify: some View {
        VStack(alignment: .leading, spacing: 11) {
            if let r = p.report {
                Text("AccurateRip v1 / v2  ·  \(r.codec.rawValue)  ·  偏移 +6 样本").font(.headline)
                Text("使用本地参考文件比对，未连接 AccurateRip 数据库。仅有校验值不表示与他人抓轨一致。").foregroundStyle(Color.mist)
                Text(r.id.name).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                ScrollView {
                    VStack(spacing: 9) {
                        ForEach(r.sums, id: \.number) { s in
                            HStack {
                                Text(two(s.number)).foregroundStyle(Color.mist)
                                Text(String(format: "%08X  %08X", s.v1, s.v2))
                                Text("重读 \(s.retries)").foregroundStyle(Color.mist)
                                Spacer()
                                Text(p.matches.map { $0[s.number] ?? "未匹配" } ?? "待比对")
                                    .foregroundStyle(Color.jade)
                            }.font(.system(size: 12, design: .monospaced))
                        }
                    }.textSelection(.enabled)
                }.frame(height: 194)
                HStack {
                    Button("导入 dBAR 参考文件…") {
                        let dialog = NSOpenPanel()
                        guard dialog.runModal() == .OK, let u = dialog.url else { return }
                        do {
                            p.matches = nil
                            let f = try FileHandle(forReadingFrom: u); defer { try? f.close() }
                            p.matches = try r.compare(f.read(upToCount: 8_000_001) ?? Data()); message = ""
                        } catch { message = error.localizedDescription }
                    }
                    Button("保存报告…") {
                        let dialog = NSSavePanel(); dialog.nameFieldStringValue = "SnowLotus-\(r.codec.rawValue).json"
                        if dialog.runModal() == .OK, let u = dialog.url {
                            do {
                                let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                                try enc.encode(r).write(to: u, options: .atomic)
                            } catch { message = error.localizedDescription }
                        }
                    }
                }
            } else {
                Text("请先导出音轨。")
            }
        }
    }
}

struct About: View {
    var body: some View {
        VStack(spacing: 13) {
            Image(nsImage: logo).resizable().frame(width: 108, height: 108)
            Text("雪莲").font(.custom("Songti SC Bold", size: 29)).tracking(4)
            Text("SNOW LOTUS   /   1.2.1").tracking(2).font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.mist)
            Divider().padding(.vertical, 5)
            Text("作者").foregroundStyle(Color.mist).font(.callout)
            Text("FFF132（在读取 CD 时）").font(.system(size: 16, weight: .medium)).textSelection(.enabled)
            Link("GitHub  ↗", destination: URL(string: "https://github.com/FFF-666/SnowLotus")!)
                .foregroundStyle(Color.jade).padding(
                    .top,
                    10
                )
        }.padding(30).frame(width: 350, height: 368).foregroundStyle(Color.ivory)
            .background(LinearGradient(
                colors: [Color(0x1B3542), Color.ink],
                startPoint: .top,
                endPoint: .bottom
            ))
            .preferredColorScheme(.dark)
    }
}

struct AboutMenu: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("关于雪莲") { openWindow(id: "about") }
        }
    }
}

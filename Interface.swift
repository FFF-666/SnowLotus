import AppKit
import SwiftUI

extension Color {
    init(_ hex: Int) {
        self.init(
            red: Double((hex >> 16) & 255) / 255,
            green: Double((hex >> 8) & 255) / 255,
            blue: Double(hex & 255) / 255
        )
    }

    static let ink = Color(0x0C161F), panel = Color(0x101D28), mist = Color(0x97ADBB), jade = Color(0x87E4D5),
               ivory = Color(0xF7F1E5), edge = Color.white.opacity(0.10)
}

let logo = NSImage(contentsOf: Bundle.main.url(forResource: "Flower", withExtension: "png")!)!
let discLabel = NSImage(contentsOf: Bundle.main.url(forResource: "DiscLabel", withExtension: "png")!)!
struct IconKey: View {
    let icon: String, hint: String
    var size: CGFloat = 15
    var tint: Color = .ivory
    var action: () -> Void
    @State private var over = false
    @Environment(\.isEnabled) var enabled
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size, weight: .medium))
                .foregroundStyle(over && enabled ? Color.jade : tint)
                .frame(width: max(30, size + 18), height: max(30, size + 18))
                .background(.white.opacity(over && enabled ? 0.08 : 0), in: Circle())
                .contentShape(Circle())
        }.buttonStyle(.plain).help(hint).accessibilityLabel(hint).onHover { over = $0 }
    }
}

struct Mountains: View {
    var body: some View {
        Canvas { ctx, sz in
            let w = sz.width, h = sz.height
            for k in 0 ... 3 {
                let y0 = h * 0.39 + CGFloat(k) * 19
                for j in 0 ... 26 {
                    var path = Path()
                    for x in stride(from: 0.0, through: w + 4, by: 3.0) {
                        let u = x / w
                        let offset = Double(k) * 1.55 + Double(j) * 0.021
                        let ridge = sin(u * 8 + offset) * 22 + sin(u * 17 + offset) * 7 +
                            cos(u * 48 + offset) * 3 + sin(u * 97 + offset) * 1.1
                        let y = y0 + ridge + Double(j) * 2.3 - sqrt(abs(u - 0.5)) * 80
                        if x == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(
                                x: x,
                                y: y
                            ))
                        }
                    }
                    ctx.stroke(path, with: .color(.jade.opacity(0.12 - Double(j) * 0.004)), lineWidth: 0.6)
                }
            }
        }.allowsHitTesting(false)
    }
}

struct DiscArt: View {
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) var reduce
    private let foil = [
        0x8295AC,
        0xD7E4EA,
        0xF6EAD3,
        0xF3C8BE,
        0xD8CAED,
        0xA8B7D0,
        0x8496A6,
        0xCDCFE1,
        0xF2FBF8,
        0xADECE5,
        0x8DAFC0,
        0x99A4B7,
        0xE6ECFA,
        0xC9DBEC,
        0x8295AC,
    ].map(Color.init)
    @State private var phase = 0.0
    @State private var epoch = Date()
    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.height, geo.size.width)
            let s = d * 0.884
            ZStack {
                Canvas { c, _ in
                    c.translateBy(x: d / 2, y: d / 2)
                    for i in 0 ..< 120 {
                        var p = Path()
                        p.move(to: CGPoint(x: 0, y: -d * 0.47))
                        p.addLine(to: CGPoint(x: 0, y: -d * (i % 10 == 0 ? 0.496 : 0.48)))
                        c.stroke(
                            p,
                            with: .color(i == 0 ? Color(0xFF805D) : Color.mist
                                .opacity(i % 10 == 0 ? 0.94 : 0.4)),
                            lineWidth: i % 10 == 0 ? 1.7 : 0.8
                        )
                        c.rotate(by: .degrees(3))
                    }
                }
                Circle().fill(AngularGradient(
                    colors: foil,
                    center: .center,
                    startAngle: .degrees(-21),
                    endAngle: .degrees(339)
                ))
                .overlay(Circle().stroke(.white.opacity(0.7), lineWidth: 1.3))
                .shadow(color: .black.opacity(0.48), radius: 12, y: 12)
                .frame(width: s, height: s)
                Canvas { c, sz in
                    let b = CGRect(origin: .zero, size: sz)
                    for j in 0 ... 102 {
                        let inset = Double(j) / 102 * s * 0.285 + 2.0
                        let path = Path(ellipseIn: b.insetBy(dx: inset, dy: inset))
                        c.stroke(
                            path,
                            with: .color(j % 3 == 0 ? Color.ink.opacity(0.13) : Color.white.opacity(0.21)),
                            lineWidth: 0.48
                        )
                    }
                }.frame(width: s, height: s)
                Circle().stroke(Color.ink.opacity(0.4), lineWidth: 1).frame(width: s - 9, height: s - 9)
                Circle().stroke(.white.opacity(0.7), lineWidth: 2).frame(width: s * 0.445, height: s * 0.445)
                TimelineView(.animation(minimumInterval: 1 / 24, paused:!playing || reduce)) { ctx in
                    let spin = playing && !reduce ? ctx.date.timeIntervalSince(epoch) * 14.0 : 0.0
                    ZStack {
                        Circle().fill(Color(0x020F22))
                        Image(nsImage: discLabel).resizable().interpolation(.none).scaledToFit().scaleEffect(0.91)
                        Circle().stroke(Color.mist.opacity(0.4), lineWidth: 1).padding(3)
                    }.clipShape(Circle()).rotationEffect(.degrees(phase + spin))
                }.frame(width: s * 0.412, height: s * 0.412)
                    .onChange(of: playing) { _, now in
                        if now {
                            epoch = Date()
                        } else if !reduce {
                            phase += Date().timeIntervalSince(epoch) * 14
                        }
                    }
            }.frame(width: d, height: d).position(x: geo.size.width / 2, y: geo.size.height / 2)
        }.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
}

struct Strip: View {
    var fraction: Double
    var thickness: CGFloat = 4
    var moved: (Double) -> Void
    var ended: (Double) -> Void
    @State private var over = false
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let x = min(max(0, fraction), 1) * (w - 10) + 5
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18)).frame(height: thickness)
                Capsule().fill(Color.jade).frame(width: x, height: thickness)
                Circle().fill(Color.ivory).frame(width: 10, height: 10).scaleEffect(over ? 1.25 : 1)
                    .offset(x: x - 5)
            }.frame(height: 20).contentShape(Rectangle()).onHover { over = $0 }
                .gesture(DragGesture(minimumDistance: 0).onChanged { moved(min(
                    1,
                    max(0, ($0.location.x - 5) / (w - 10))
                )) }
                .onEnded { ended(min(1, max(0, ($0.location.x - 5) / (w - 10)))) })
        }.frame(height: 20)
    }
}

struct Deck: View {
    @ObservedObject var p: Player
    @State private var drag: Double?
    @State private var oldVolume = 0.6
    @State private var hoverPlay = false
    var controls: some View {
        HStack(spacing: 16) {
            IconKey(
                icon: ["arrow.right.to.line", "repeat.1", "repeat"][p.loop],
                hint: ["顺序播放，点按切换单曲循环", "单曲循环，点按切换列表循环", "列表循环，点按切换顺序播放"][p.loop],
                size: 15,
                tint: p.loop == 0 ? .mist : .jade
            ) { p.loop = (p.loop + 1) % 3 }
            IconKey(icon: "backward.end.fill", hint: "上一首", size: 20) { p.step(-1) }
            Button { p.toggle() } label: {
                ZStack {
                    Circle().fill(hoverPlay ? Color.ivory : Color.jade)
                        .shadow(color: Color.jade.opacity(0.16), radius: 12, y: 4)
                    Image(systemName: p.playing ? "pause.fill" : "play.fill").font(.system(
                        size: 23,
                        weight: .semibold
                    )).offset(x: p.playing ? 0 : 1.5).foregroundStyle(Color.ink)
                }.frame(width: 60, height: 60).contentShape(Circle())
            }.buttonStyle(.plain).keyboardShortcut(.space, modifiers: []).help("播放或暂停（空格键）")
                .accessibilityLabel(p.playing ? "暂停" : "播放").onHover { hoverPlay = $0 }
            IconKey(icon: "forward.end.fill", hint: "下一首", size: 20) { p.step(1) }
            IconKey(icon: "stop.fill", hint: "停止并回到开头", size: 14, tint: .mist) { p.stop(); p.elapsed = 0 }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(nsImage: logo).resizable().frame(width: 39, height: 39)
                Text("雪莲").font(.custom("Songti SC Bold", size: 22)).tracking(2)
                Text("SNOW LOTUS").font(.system(size: 10, weight: .semibold)).tracking(2.4)
                    .foregroundStyle(Color.mist).padding(
                        .top,
                        5
                    )
                Spacer()
                IconKey(icon: "pip.enter", hint: "迷你播放器", size: 17, tint: p.mini ? .jade : .mist) {
                    p.toggleMini()
                }.keyboardShortcut(
                    "m",
                    modifiers: [.command, .shift]
                )
                IconKey(icon: "slider.horizontal.3", hint: "读取与导出", size: 16, tint: .mist) {
                    p.panel = .settings
                }.disabled(p.exporting)
            }.padding(.trailing, 20).padding(.leading, 25).padding(.top, 12)
            Spacer(minLength: 6)
            DiscArt(playing: p.playing && !p.loading).frame(maxWidth: 312, maxHeight: 312).padding(
                .horizontal,
                40
            )
            Spacer(minLength: 12)
            Text(p.current.map(p.name) ?? "等待放入光盘").font(.system(size: 24, weight: .semibold)).lineLimit(1)
                .truncationMode(.middle).padding(
                    .horizontal,
                    24
                )
            HStack(spacing: 7) {
                if p.loading {
                    ProgressView().controlSize(.small); Text("读取缓冲中")
                } else {
                    Text(p.current?.file?.pathExtension.uppercased().replacingOccurrences(
                        of: "M4A",
                        with: "ALAC"
                    ) ?? "CD-DA")
                    Text("·"); Text("44.1 kHz"); Text("·"); Text(p.local == nil ? "16 bit" : "Stereo")
                }
            }.font(.system(size: 12, design: .monospaced)).foregroundStyle(Color.mist).padding(.top, 6)
            VStack(spacing: 0) {
                let duration = p.current?.seconds ?? 0
                let value = drag ?? p.elapsed
                Strip(
                    fraction: value / max(duration, 0.01),
                    moved: { drag = $0 * duration },
                    ended: { drag = nil; p.seek($0 * duration) }
                )
                .accessibilityLabel("播放位置").accessibilityValue(clockText(value))
                .accessibilityAdjustableAction { dir in p.seek(max(
                    0,
                    min(duration, value + (dir == .increment ? 5 : -5))
                )) }
                HStack { Text(clockText(value)); Spacer(); Text(clockText(duration)) }.font(.system(
                    size: 11,
                    design: .monospaced
                )).foregroundStyle(Color.mist)
                controls.padding(.top, 8)
            }.padding(.horizontal, 42).padding(.top, 17)
                .disabled(p.tracks.isEmpty || p.scanning || p.exporting)
            HStack(spacing: 6) {
                IconKey(
                    icon: p.volume == 0 ? "speaker.slash.fill" : "speaker.wave.1.fill",
                    hint: "静音或恢复",
                    size: 13,
                    tint: .mist
                ) {
                    if p.volume > 0 {
                        oldVolume = p.volume; p.volume = 0
                    } else {
                        p.volume = oldVolume
                    }
                }
                Strip(fraction: p.volume, thickness: 3, moved: { p.volume = $0 }, ended: { p.volume = $0 })
                    .frame(width: 122)
                    .accessibilityLabel("音量").accessibilityAdjustableAction { dir in p.volume = min(
                        1,
                        max(0, p.volume + (dir == .increment ? 0.05 : -0.05))
                    ) }
                Image(systemName: "speaker.wave.3.fill").font(.system(size: 13)).foregroundStyle(Color.mist)
                    .frame(width: 30)
            }.padding(.top, 15).padding(.bottom, 22)
        }.background(Mountains())
            .background(RadialGradient(
                colors: [Color(0x264353), Color(0x132634), Color(0x0B1721)],
                center: UnitPoint(x: 0.43, y: 0.32),
                startRadius: 12,
                endRadius: 380
            ))
    }
}

struct SelectionBox: View {
    let checked: Bool, partial: Bool, action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: partial ? "minus.square.fill" : (checked ? "checkmark.square.fill" : "square"))
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(checked || partial ? Color.jade : Color.mist.opacity(0.72))
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct TrackLine: View {
    @ObservedObject var p: Player
    let track: Track, idx: Int
    @State private var over = false
    var active: Bool {
        p.index == idx
    }

    var body: some View {
        HStack(spacing: 12) {
            Button { p.select(idx) } label: {
                HStack(spacing: 15) {
                    Group {
                        if over || active {
                            Image(systemName: active && p
                                .playing ? (over ? "pause.fill" : "waveform") : "play.fill").font(.system(
                                size: 13,
                                weight: .semibold
                            ))
                        } else {
                            Text(two(track.id)).font(.system(size: 12, design: .monospaced))
                        }
                    }.frame(width: 24).foregroundStyle(active || over ? Color.jade : Color.mist)
                    Text(p.name(track)).font(.system(size: 14, weight: active ? .semibold : .regular))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(clockText(track.seconds)).font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(active ? Color.jade : Color.mist)
                }.frame(height: 41).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { over = $0 }.help("点按播放或暂停")
            if p.disc != nil {
                SelectionBox(checked: p.picked.contains(track.id), partial: false) {
                    if !p.picked.insert(track.id).inserted {
                        p.picked.remove(track.id)
                    }
                }.help("选择导出音轨 " + two(track.id)).accessibilityLabel("选择导出音轨 " + two(track.id))
            }
        }.foregroundStyle(active ? Color.jade : Color.ivory)
            .padding(.leading, 10).padding(.trailing, 8)
            .background(RoundedRectangle(cornerRadius: 8)
                .fill(active ? Color.jade.opacity(0.13) : Color.white.opacity(over ? 0.055 : 0)))
    }
}

struct Library: View {
    @ObservedObject var p: Player
    var busy: Bool {
        p.scanning || p.exporting
    }

    var header: some View {
        HStack(spacing: 6) {
            Circle().fill(p.current == nil ? Color.mist : Color.jade).frame(width: 7, height: 7)
            Text(p
                .scanning ? "正在读取…" :
                (p.local?.lastPathComponent ?? (p.disc == nil ? "未载入光盘" : "LG  BP55EB40")))
                .font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(Color.mist)
                .lineLimit(1).truncationMode(.middle)
            Spacer()
            Button { p.panel = .library } label: {
                Label("资料库", systemImage: "books.vertical").font(.system(size: 13)).padding(
                    .horizontal,
                    10
                ).frame(height: 30).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain).help("打开本地音乐资料库").keyboardShortcut("o")
            if p.disc != nil {
                IconKey(icon: "globe", hint: "在线识别专辑") { p.panel = .info }
            }
            IconKey(icon: "arrow.clockwise", hint: "刷新并切换到光盘") { p.refresh() }.keyboardShortcut("r")
            IconKey(icon: "eject.fill", hint: "推出光盘") { p.eject() }.disabled(p.disc == nil)
        }.padding(.horizontal, 24).padding(.top, 17).padding(.bottom, 16).disabled(busy)
    }

    var list: some View {
        VStack(spacing: 9) {
            HStack(alignment: .center, spacing: 12) {
                Text(p.local == nil ? "光盘音轨" : "本地音轨").font(.system(size: 21, weight: .semibold))
                Text("\(p.tracks.count) 首 · " + clockText(p.total)).font(.system(size: 12))
                    .foregroundStyle(Color.mist).monospacedDigit()
                Spacer()
                if p.disc != nil {
                    Text("全选").font(.system(size: 12)).foregroundStyle(Color.mist)
                    SelectionBox(
                        checked: p.picked.count == p.tracks.count,
                        partial:!p.picked.isEmpty && p.picked.count < p.tracks.count
                    ) {
                        p.picked = p.picked.count == p.tracks.count ? [] : Set(p.tracks.map(\.id))
                    }.accessibilityLabel("全选或取消全选").padding(.leading, -9)
                }
            }.padding(.horizontal, 10)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(p.tracks.enumerated()), id: \.element.id) { idx, t in
                            TrackLine(p: p, track: t, idx: idx).id(idx)
                        }
                    }
                }
                .onChange(of: p.index) { _, i in
                    withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(i) }
                }
            }
        }.padding(.horizontal, 17).padding(.top, 12).disabled(busy)
    }

    var footer: some View {
        VStack(spacing: 0) {
            Divider().overlay(Color.edge)
            HStack(spacing: 12) {
                if p.exporting {
                    VStack(alignment: .leading) {
                        Text(p.notice + "   \(Int(p.percent * 100))%").font(.system(size: 13))
                            .monospacedDigit()
                        ProgressView(value: p.percent).tint(.jade)
                    }
                    Button("取消") { p.cancel() }.buttonStyle(.bordered)
                } else if let folder = p.local {
                    Button("在访达中显示") { NSWorkspace.shared.open(folder) }
                    Spacer()
                    Button("返回光盘") { p.refresh() }
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        if let u = p.saved {
                            Button { NSWorkspace.shared.open(u) } label: { Label(
                                "查看导出文件",
                                systemImage: "folder"
                            ) }.buttonStyle(.plain).foregroundStyle(Color.jade)
                        } else {
                            Menu {
                                ForEach(Codec.allCases, id: \.self) { format in
                                    Button(format.rawValue) { p.codec = format }
                                }
                            } label: { HStack(spacing: 5) { Text("无损 " + p.codec.rawValue).font(.system(
                                size: 14,
                                weight: .medium
                            )); Image(systemName: "chevron.down").font(.caption) }}
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                                .help("更换无损格式")
                        }
                        Text(p.notice.isEmpty ? "44.1 kHz  /  16 bit  /  立体声" : p.notice)
                            .font(.system(size: 11)).foregroundStyle(Color.mist)
                    }
                    Spacer()
                    if p
                        .report !=
                        nil
                    {
                        IconKey(icon: "checkmark.shield", hint: "抓轨校验", tint: .jade) { p.panel = .verify }
                    }
                    Button { p.export() } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "arrow.down.to.line")
                            Text(p.picked.isEmpty || p.picked.count == p.tracks
                                .count ? "导出全部" : "导出 \(p.picked.count) 首")
                        }.font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.ink)
                            .padding(.horizontal, 18).frame(height: 38).background(
                                Color.jade,
                                in: RoundedRectangle(cornerRadius: 9)
                            )
                    }.buttonStyle(.plain).keyboardShortcut("e").disabled(busy).help("选择保存文件夹。导出时将暂停播放。")
                }
            }.frame(height: 76).padding(.horizontal, 26)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if p.current != nil {
                if let a = p.album {
                    HStack(spacing: 12) {
                        Image(nsImage: a.cover.flatMap { NSImage(data: $0) } ?? logo).resizable()
                            .scaledToFit().frame(
                                width: 48,
                                height: 48
                            ).clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(a.title).font(.headline).lineLimit(1)
                            Text(a.subtitle).font(.callout).foregroundStyle(Color.mist).lineLimit(1)
                        }
                        Spacer()
                    }.padding(.horizontal, 27).padding(.bottom, 6)
                }
                list; footer
            } else {
                Spacer()
                Image(systemName: "opticaldisc").font(.system(size: 45, weight: .light))
                    .foregroundStyle(Color.jade)
                Text(p.scanning ? "检查光驱中…" : "放入音乐 CD").font(.title2.bold()).padding(.top, 18)
                Text(p.notice).font(.system(size: 13)).foregroundStyle(Color.mist)
                    .multilineTextAlignment(.center).padding(16)
                Button("刷新光驱") { p.refresh() }.disabled(busy)
                Spacer()
            }
        }.background(Color.ink)
    }
}

struct Home: View {
    @StateObject var p = Player()
    var body: some View {
        GeometryReader { g in
            HStack(spacing: 0) {
                Deck(p: p).frame(width: g.size.width * 0.448)
                Rectangle().fill(Color.edge).frame(width: 1)
                Library(p: p).frame(maxWidth: .infinity, maxHeight: .infinity)
            }.background(Color.ink)
        }.foregroundStyle(Color.ivory).tint(.jade).preferredColorScheme(.dark)
            .frame(minWidth: 840, minHeight: 600)
            .onAppear { p.refresh() }
            .sheet(item: $p.panel) { type in Sheet(p: p, kind: type) }
            .alert("雪莲", isPresented: Binding(get: { !p.error.isEmpty }, set: {
                if !$0 {
                    p.error = ""
                }
            })) {
                Button("好") { p.error = "" }
            } message: { Text(p.error) }
    }
}

#if !TESTING
    @main struct SnowLotus: App {
        var body: some Scene {
            Window("雪莲", id: "deck") { Home() }
                .defaultSize(width: 940, height: 656).windowStyle(.hiddenTitleBar)
                .windowResizability(.contentMinSize)
                .commands { AboutMenu(); CommandGroup(replacing: .newItem) {} }
            Window("关于雪莲", id: "about") { About() }.windowStyle(.hiddenTitleBar)
                .windowResizability(.contentSize)
        }
    }
#endif

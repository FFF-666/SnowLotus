import AppKit
import AVFoundation
import SwiftUI

let pcm = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
let musicRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Music/雪莲",
    isDirectory: true
)
let work = DispatchQueue(label: "snowlotus.optical", qos: .userInitiated)

/// Keep at most eight half-second buffers in memory. A seek invalidates the old job.
func stream(
    _ retries: Int,
    _ disc: Disc?,
    _ track: Track,
    _ offset: Int,
    _ job: Job,
    _ enqueue: @escaping (AVAudioPCMBuffer, Bool, DispatchSemaphore) -> Void
) throws {
    let source = try disc.map { try Reader($0) }
    source?.retries = retries
    let file = try track.file.map { try AVAudioFile(forReading: $0) }
    let slots = DispatchSemaphore(value: 0)
    for _ in 0 ..< 8 {
        slots.signal()
    }
    file?.framePosition = AVAudioFramePosition(offset)
    var pos = offset
    while pos < track.frames {
        try job.check()
        while slots.wait(timeout: .now() + 0.08) == .timedOut {
            try job.check()
        }
        try job.check()
        let len = min(37 * 588, track.frames - pos)
        guard let buf = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(len))
        else { throw Problem("音频缓冲区创建失败") }
        if let reader = source {
            let data = try reader.read(track.start + pos / 588, len / 588, job)
            buf.frameLength = AVAudioFrameCount(len)
            let c = buf.floatChannelData!
            data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                let ptr = raw.bindMemory(to: Int16.self)
                for j in 0 ..< len {
                    c[0][j] = Float(ptr[2 * j]) / 32768
                    c[1][j] = Float(ptr[2 * j + 1]) / 32768
                }
            }
        } else if let f = file {
            try f.read(into: buf, frameCount: AVAudioFrameCount(len))
            guard buf.frameLength == len else { throw Problem("音频文件不完整。") }
        } else {
            throw Problem("没有音源")
        }
        pos += len
        let final = pos == track.frames
        DispatchQueue.main.async {
            if !job.cancelled {
                enqueue(buf, final, slots)
            }
        }
    }
}

final class Player: ObservableObject {
    @Published var catalog = Catalog.load()
    @Published var album: Album?
    @Published var proposals = [Album]()
    @Published var report: Report?
    @Published var matches: [Int: String]?
    @Published var panel: SheetType?
    @Published var mini = false
    @Published var online = false
    @Published var lookupNote = ""
    @Published var codec = Codec(rawValue: UserDefaults.standard.string(forKey: "codec") ?? "") ?? .wav {
        didSet { UserDefaults.standard.set(codec.rawValue, forKey: "codec") }
    }

    @Published var retries = 2
    private var lastQuery = Date.distantPast
    var popup: NSPanel?
    @Published var tracks = [Track]()
    @Published var disc: Disc?
    @Published var local: URL?
    @Published var index = 0
    @Published var picked = Set<Int>()
    @Published var playing = false
    @Published var loading = false
    @Published var scanning = false
    @Published var elapsed = 0.0
    @Published var volume = 0.6 {
        didSet { node.volume = Float(volume) }
    }

    @Published var loop = 0
    @Published var exporting = false
    @Published var percent = 0.0
    @Published var notice = ""
    @Published var saved: URL?
    @Published var error = ""
    var current: Track? {
        tracks.indices.contains(index) ? tracks[index] : nil
    }

    var total: Double {
        tracks.reduce(0) { $0 + $1.seconds }
    }

    private var playerJob: Job?
    private var exportJob: Job?
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var timer: Timer?
    private var startFrame = 0
    private var started = false
    private var observed: [NSObjectProtocol] = []
    init() {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: pcm)
        node.volume = Float(volume)
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observed.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    guard let s = self, s.local == nil, !s.exporting, !s.scanning else { return }
                    if (try? Disc.find().identity) != s.disc?.identity {
                        s.refresh()
                    }
                }
            })
        }
        observed.append(NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in self?.cancel(); self?.stop() })
    }

    func tick() {
        guard playing, started, let t = node.lastRenderTime, let p = node.playerTime(forNodeTime: t),
              p.sampleTime >= 0 else { return }
        elapsed = min(current?.seconds ?? 0, Double(startFrame + Int(p.sampleTime)) / 44100)
    }

    func stop() {
        playerJob?.cancel(); playerJob = nil
        timer?.invalidate(); timer = nil
        if started {
            node.stop()
        }
        if engine.isRunning {
            engine.stop()
        }
        playing = false; loading = false; started = false
    }

    func show(_ list: [Track], _ cd: Disc?, _ folder: URL?) {
        stop(); disc = cd; local = folder; tracks = list; index = 0; elapsed = 0
        picked = []; notice = ""; error = ""; saved = nil
        proposals = []; lookupNote = ""
        let id = cd?.musicID ?? catalog.items.first(where: { $0.folder == folder })?.discID
        album = id.flatMap { catalog.albums[$0] }
    }

    func refresh() {
        guard !exporting,!scanning else { return }
        stop(); scanning = true
        work.async {
            let result = Result { try Disc.find() }
            DispatchQueue.main.async {
                self.scanning = false
                switch result {
                case let .success(d): self.show(d.tracks, d, nil)
                case let .failure(e): self.show([], nil, nil); self.notice = e.localizedDescription
                }
            }
        }
    }

    func directory(_ title: String, _ prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title; panel.prompt = prompt; panel.canChooseFiles = false; panel
            .canChooseDirectories = true; panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.fileExists(atPath: musicRoot.path) ? musicRoot : musicRoot
            .deletingLastPathComponent()
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func files(_ dir: URL) throws -> [Track] {
        let files = try FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles
        )
        .filter { Codec.allCases.map(\.ext).contains($0.pathExtension.lowercased()) }
        .sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        var list = [Track]()
        for url in files {
            if let f = try? AVAudioFile(forReading: url), f.processingFormat.sampleRate == 44100,
               f.processingFormat.channelCount == 2,
               Codec.allCases
                   .contains(where: { $0.format == f.fileFormat.streamDescription.pointee.mFormatID }),
               f.length > 0
            {
                list.append(Track(id: list.count + 1, start: 0, frames: Int(f.length), file: url))
            }
        }
        guard !list.isEmpty else { throw Problem("请选择包含 44.1 kHz 双声道 WAV、FLAC 或 ALAC 文件的文件夹。") }
        return list
    }

    func load(_ dir: URL) throws {
        let list = try Self.files(dir)
        show(list, nil, dir)
        catalog.index(dir, list.count, nil); persist()
    }

    func toggle() {
        guard !exporting,!scanning, current != nil else { return }
        if playing {
            tick(); stop()
        } else {
            play(elapsed)
        }
    }

    func select(_ i: Int) {
        guard tracks.indices.contains(i),!exporting,!scanning else { return }
        if index == i {
            toggle(); return
        }
        index = i; play(0)
    }

    func step(_ dx: Int) {
        guard !tracks.isEmpty,!exporting,!scanning else { return }
        index = (index + dx + tracks.count) % tracks.count; play(0)
    }

    func seek(_ target: Double) {
        if playing {
            play(target)
        } else {
            elapsed = target
        }
    }

    func play(_ seconds: Double) {
        guard let track = current,!exporting,!scanning else { return }
        stop(); error = ""
        let job = Job(), cd = disc, limit = retries
        let start = min((track.frames - 1) / 588, max(0, Int(seconds * 75))) * 588
        elapsed = Double(start) / 44100; startFrame = start
        playing = true; loading = true; playerJob = job
        work.async {
            do {
                try stream(limit, cd, track, start, job) { [weak self] buffer, final, slots in
                    guard let s = self,!job.cancelled else { return }
                    do {
                        if !s.engine.isRunning {
                            try s.engine.start()
                        }
                        s.node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in
                            slots.signal()
                            if final {
                                DispatchQueue.main.async {
                                    guard !job.cancelled else { return }
                                    s.stop(); s.elapsed = 0
                                    if s.loop == 1 {
                                        s.play(0)
                                    } else if s.index + 1 < s.tracks.count || s.loop == 2 {
                                        s.step(1)
                                    }
                                }
                            }
                        }
                        if !s.started {
                            s.started = true; s.node.play(); s.loading = false
                            s.timer = Timer
                                .scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak s] _ in
                                    s?.tick()
                                }
                        }
                    } catch { s.stop(); s.error = error.localizedDescription }
                }
            } catch {
                DispatchQueue.main
                    .async {
                        if !job.cancelled {
                            self.stop(); self.error = error.localizedDescription
                        }
                    }
            }
        }
    }

    func cancel() {
        exportJob?.cancel(); notice = "正在取消…"
    }

    func export() {
        guard let cd = disc,!exporting,!scanning,!tracks.isEmpty else { return }
        let list = tracks.filter { picked.isEmpty || picked.contains($0.id) }
        guard let dir = directory("选择保存位置，雪莲会按光盘创建子文件夹", "导出 " + codec.rawValue) else { return }
        guard disc?.identity == cd.identity else { error = "光盘已变化，请重新选择。"; return }
        tick(); stop(); saved = nil; error = ""; exporting = true; percent = 0; notice = "准备导出…"
        let job = Job(), format = codec, limit = retries; exportJob = job
        work.async {
            let result = Result {
                let reader = try Reader(cd)
                reader.retries = limit
                return try reader.export(list, to: dir, job: job, codec: format) { id, fraction in
                    DispatchQueue.main.async {
                        guard !job.cancelled else { return }
                        self.percent = fraction; self.notice = "正在导出音轨 " + two(id)
                    }
                }
            }
            DispatchQueue.main.async {
                self.exporting = false; self.exportJob = nil
                switch result {
                case .success(let (url, n, summary)):
                    self.report = summary; self.matches = nil
                    let files = (try? FileManager.default.contentsOfDirectory(
                        at: url,
                        includingPropertiesForKeys: nil
                    )) ?? []
                    self.catalog.index(
                        url,
                        files.filter { Codec.allCases.map(\.ext).contains($0.pathExtension.lowercased()) }
                            .count,
                        cd.musicID
                    )
                    self.persist()
                    self.saved = url; self.notice = "已导出 \(n) 首，跳过 \(list.count - n) 首"
                case let .failure(e):
                    self.notice = ""
                    if job.cancelled {
                        self.notice = "已取消，已完成的音轨已保留"
                    } else {
                        self.error = e.localizedDescription
                    }
                }
            }
        }
    }

    func eject() {
        guard let cd = disc,!exporting,!scanning else { return }
        stop(); scanning = true
        work.async {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil"); p.arguments = [
                "eject",
                cd.device,
            ]
            do {
                guard try Disc.find().identity == cd.identity else { throw Problem("光盘已更换，请刷新。") }
                try p.run(); p.waitUntilExit()
                guard p.terminationStatus == 0 else { throw Problem("推出失败，请关闭其他正在使用光驱的程序。") }
                DispatchQueue.main
                    .async { self.show([], nil, nil); self.scanning = false; self.notice = "光盘已推出" }
            } catch {
                DispatchQueue.main.async { self.scanning = false; self.error = error.localizedDescription }
            }
        }
    }

    func persist() {
        do { try catalog.save() } catch { self.error = "资料库无法保存。" + error.localizedDescription }
    }

    func name(_ t: Track) -> String {
        let number = t.file.map { Int($0.deletingPathExtension().lastPathComponent) ?? 0 } ?? t.id
        if let a = album, number > 0, number <= a.tracks.count,
           !a.tracks[number - 1].isEmpty
        {
            return a.tracks[number - 1]
        }
        return t.title
    }

    func identify() {
        guard let cd = disc,!online else { return }
        if Date().timeIntervalSince(lastQuery) < 1.2 {
            lookupNote = "请稍候再试。"; return
        }
        lastQuery = Date()
        online = true; proposals = []; lookupNote = ""
        Task { @MainActor in
            defer { online = false }
            do {
                let results = try await Metadata.lookup(cd.musicID, cd.tracks.count)
                if self.disc?.identity == cd.identity {
                    proposals = results; lookupNote = "请选择与手中 CD 一致的版本。"
                }
            } catch {
                if self.disc?.identity == cd.identity {
                    lookupNote = error.localizedDescription
                }
            }
        }
    }

    func choose(_ value: Album) {
        guard let id = disc?.musicID,!online else { return }
        online = true; lookupNote = "正在读取封面…"
        Task { @MainActor in
            defer { online = false }
            var chosen = value
            if let bytes = try? await Metadata.cover(value.id),
               NSImage(data: bytes) != nil
            {
                chosen.cover = bytes
            }
            guard disc?.musicID == id else { return }
            album = chosen; catalog.albums[id] = chosen
            for i in catalog.items.indices
                where catalog.items[i].discID == id
            {
                catalog.items[i].title = chosen.title
            }
            persist(); proposals = []; lookupNote = chosen.cover == nil ? "已保存曲目信息，暂无可用封面。" : "已保存曲目与封面。"
        }
    }

    func forgetMetadata() {
        guard let id = disc?.musicID else { return }
        album = nil; catalog.albums.removeValue(forKey: id)
        for i in catalog.items.indices
            where catalog.items[i]
            .discID == id
        {
            catalog.items[i].title = catalog.items[i].folder.lastPathComponent
        }
        persist(); lookupNote = ""
    }

    func toggleMini() {
        if let w = popup, w.isVisible {
            w.orderOut(nil); mini = false; return
        }
        if popup == nil {
            let w = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 384, height: 100),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            w.level = .floating; w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = true
            w.isMovableByWindowBackground = true; w.hidesOnDeactivate = false
            w.isReleasedWhenClosed = false; w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.contentView = NSHostingView(rootView: Mini(p: self))
            if let screen = NSScreen.main?.visibleFrame {
                w.setFrameOrigin(NSPoint(
                    x: screen.maxX - 410,
                    y: screen.maxY - 130
                ))
            }
            popup = w
        }
        popup?.orderFrontRegardless(); mini = true
    }
}

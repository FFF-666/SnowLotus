import AppKit
import AVFoundation
import CryptoKit
import SwiftUI

let pcm = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
let musicRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Music/雪莲",
    isDirectory: true
)
let work = DispatchQueue(label: "snowlotus.optical", qos: .userInitiated)

enum SourceMode: Equatable {
    case none
    case audioCD(Disc)
    case dataDisc(DataDisc, selectedAlbumID: String?)
    case localFolder(URL)
}

/// Keep at most eight half-second buffers in memory. Supports both 44.1 kHz Audio CD and arbitrary Hi-Res (44.1–192 kHz) audio files.
func stream(
    _ retries: Int,
    _ disc: Disc?,
    _ track: Track,
    _ offset: Int,
    _ job: Job,
    fileOverride: URL? = nil,
    _ enqueue: @escaping (AVAudioPCMBuffer, Bool, DispatchSemaphore) -> Void
) throws {
    let source = try disc.map { try Reader($0) }
    source?.retries = retries
    let audioURL = fileOverride ?? track.file
    let file = try audioURL.map { try AVAudioFile(forReading: $0) }
    let format = file?.processingFormat ?? pcm
    let totalFrames = file.map { Int($0.length) } ?? track.frames
    let chunkSize = disc != nil ? (37 * 588) : max(4096, Int(format.sampleRate * 0.5))

    let slots = DispatchSemaphore(value: 0)
    for _ in 0 ..< 8 {
        slots.signal()
    }
    file?.framePosition = AVAudioFramePosition(min(offset, max(0, totalFrames - 1)))
    var pos = min(offset, totalFrames)
    while pos < totalFrames {
        try job.check()
        while slots.wait(timeout: .now() + 0.08) == .timedOut {
            try job.check()
        }
        try job.check()
        let len = min(chunkSize, totalFrames - pos)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(len))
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
            guard buf.frameLength > 0 else { break }
        } else {
            throw Problem("没有音源")
        }
        pos += Int(buf.frameLength)
        let final = pos >= totalFrames
        DispatchQueue.main.async {
            if !job.cancelled {
                enqueue(buf, final, slots)
            }
        }
    }
}

/// Copy selected tracks (and optional cover art) from a data music disc into local library folder with SHA-256 verification.
func copyDataAlbumToLocal(
    album: DataAlbum,
    tracks: [Track],
    destinationRoot: URL,
    retries: Int,
    job: Job,
    progress: (Int, Double) -> Void
) throws -> (folder: URL, copied: Int, verified: Int) {
    let fm = FileManager.default
    let safeName = album.title
        .replacingOccurrences(of: "/", with: "-")
        .replacingOccurrences(of: ":", with: "-")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let destDir = destinationRoot.appendingPathComponent(safeName.isEmpty ? "光盘专辑" : safeName, isDirectory: true)
    try fm.createDirectory(at: destDir, withIntermediateDirectories: true)

    if let cover = album.cover {
        let coverDest = destDir.appendingPathComponent(cover.lastPathComponent)
        if !fm.fileExists(atPath: coverDest.path) {
            try? fm.copyItem(at: cover, to: coverDest)
        }
    }

    var copied = 0
    var verified = 0
    let totalCount = max(1, tracks.count)

    for (idx, t) in tracks.enumerated() {
        try job.check()
        guard let srcURL = t.file else { continue }
        let dstURL = destDir.appendingPathComponent(srcURL.lastPathComponent)
        let expected = t.expectedSHA256?.lowercased()

        if fm.fileExists(atPath: dstURL.path) {
            if let exp = expected, !exp.isEmpty {
                let existingHash = try streamFileSHA256(dstURL, job: job)
                if existingHash == exp {
                    verified += 1
                    progress(t.id, Double(idx + 1) / Double(totalCount))
                    continue
                }
                try? fm.removeItem(at: dstURL)
            } else {
                progress(t.id, Double(idx + 1) / Double(totalCount))
                continue
            }
        }

        let attempts = max(1, retries + 1)
        var ok = false
        var lastHash = ""
        for attempt in 1 ... attempts {
            try job.check()
            let part = destDir.appendingPathComponent(".\(UUID().uuidString).part")
            defer { try? fm.removeItem(at: part) }
            guard fm.createFile(atPath: part.path, contents: nil) else {
                throw Problem("无法创建目标文件，请检查写入权限。")
            }
            let src = try FileHandle(forReadingFrom: srcURL)
            let dst = try FileHandle(forWritingTo: part)
            defer { try? src.close(); try? dst.close() }
            var hasher = SHA256()
            while true {
                try job.check()
                let chunk = try src.read(upToCount: 262_144) ?? Data()
                if chunk.isEmpty { break }
                hasher.update(data: chunk)
                try dst.write(contentsOf: chunk)
            }
            try dst.synchronize()
            try dst.close()
            lastHash = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            if let exp = expected, !exp.isEmpty {
                if lastHash == exp {
                    try fm.moveItem(at: part, to: dstURL)
                    copied += 1
                    verified += 1
                    ok = true
                    break
                }
                if attempt < attempts { Thread.sleep(forTimeInterval: 0.12) }
            } else {
                try fm.moveItem(at: part, to: dstURL)
                copied += 1
                ok = true
                break
            }
        }
        if !ok {
            throw Problem("文件「\(srcURL.lastPathComponent)」SHA-256 校验失败（已重读 \(attempts) 次仍不符，实际 \(lastHash.prefix(12))…），已中止导入。")
        }
        progress(t.id, Double(idx + 1) / Double(totalCount))
    }
    return (destDir, copied, verified)
}

func streamFileSHA256(_ url: URL, job: Job) throws -> String {
    let fh = try FileHandle(forReadingFrom: url)
    defer { try? fh.close() }
    var hasher = SHA256()
    while true {
        try job.check()
        let chunk = try fh.read(upToCount: 262_144) ?? Data()
        if chunk.isEmpty { break }
        hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

struct DataTrackMatch: Identifiable {
    let album: DataAlbum
    let filename: String
    let title: String
    let duration: Double?
    let sampleRate: Double?
    let bitDepth: Int?

    var id: String { album.id + "::" + filename }

    var isHiRes: Bool {
        (sampleRate ?? 44100) > 48000 || (bitDepth ?? 16) > 16
    }

    var rateText: String? {
        guard let sr = sampleRate, sr > 0 else { return nil }
        let khz = sr / 1000.0
        if abs(khz.rounded() - khz) < 0.05 {
            return "\(Int(khz.rounded())) kHz"
        }
        return String(format: "%.1f kHz", khz)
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

    // Three-state source mode
    @Published var sourceMode: SourceMode = .none
    @Published var tracks = [Track]()
    @Published var disc: Disc?
    @Published var dataDisc: DataDisc?
    @Published var selectedDataAlbum: DataAlbum?
    @Published var albumSearch = ""
    @Published var trackSearch = ""
    @Published var isSearchFocused = false
    @Published var verifyStates = [Int: TrackVerifyState]()
    @Published var cachingTrack = false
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

    let discCache = DiscCache()

    var current: Track? {
        tracks.indices.contains(index) ? tracks[index] : nil
    }

    var total: Double {
        tracks.reduce(0) { $0 + $1.seconds }
    }

    static func matchesQuery(_ query: String, in fields: [String]) -> Bool {
        let tokens = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return true }
        return tokens.allSatisfy { token in
            fields.contains { $0.localizedCaseInsensitiveContains(token) }
        }
    }

    var filteredDataAlbums: [DataAlbum] {
        guard let dd = dataDisc else { return [] }
        let q = albumSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return dd.albums }
        return dd.albums.filter {
            Self.matchesQuery(q, in: [$0.title, $0.artist, $0.id])
        }
    }

    var matchedDataTracks: [DataTrackMatch] {
        guard let dd = dataDisc else { return [] }
        let q = albumSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        var out = [DataTrackMatch]()
        for alb in dd.albums {
            if let indexed = alb.indexedTracks, !indexed.isEmpty {
                for m in indexed {
                    let display = (m.title?.isEmpty == false)
                        ? m.title!
                        : (m.filename as NSString).deletingPathExtension
                    if Self.matchesQuery(q, in: [display, m.filename, alb.title, alb.artist]) {
                        out.append(DataTrackMatch(
                            album: alb,
                            filename: m.filename,
                            title: display,
                            duration: m.duration,
                            sampleRate: m.sampleRate,
                            bitDepth: m.bitDepth
                        ))
                    }
                }
            } else {
                for u in alb.trackURLs {
                    let fn = u.lastPathComponent
                    let display = u.deletingPathExtension().lastPathComponent
                    if Self.matchesQuery(q, in: [display, fn, alb.title, alb.artist]) {
                        out.append(DataTrackMatch(
                            album: alb,
                            filename: fn,
                            title: display,
                            duration: nil,
                            sampleRate: nil,
                            bitDepth: nil
                        ))
                    }
                }
            }
            if out.count >= 120 { break }
        }
        return Array(out.prefix(120))
    }

    var filteredTrackEntries: [(idx: Int, track: Track)] {
        let q = trackSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return tracks.enumerated().compactMap { idx, t in
            if q.isEmpty { return (idx, t) }
            let fields = [
                name(t),
                t.title,
                t.file?.lastPathComponent ?? "",
                two(t.id),
                String(t.id),
            ]
            return Self.matchesQuery(q, in: fields) ? (idx, t) : nil
        }
    }

    var hasOpticalMedia: Bool {
        disc != nil || dataDisc != nil
    }

    private var playerJob: Job?
    private var exportJob: Job?
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var currentFormat: AVAudioFormat = pcm
    private var currentSampleRate: Double = 44100
    private var timer: Timer?
    private var startFrame = 0
    private var started = false
    private var observed: [NSObjectProtocol] = []

    init() {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: pcm)
        node.volume = Float(volume)
        let nc = NSWorkspace.shared.notificationCenter
        observed.append(nc.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                guard let s = self, s.local == nil, !s.exporting, !s.scanning else { return }
                s.checkOpticalChange()
            }
        })
        observed.append(nc.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] note in
            guard let s = self else { return }
            if let unmounted = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL,
               let dd = s.dataDisc,
               unmounted.standardizedFileURL == dd.volumeURL.standardizedFileURL
            {
                // Immediate stop + temp cache wipe on data disc unmount; never touches library.json
                s.stop()
                s.discCache.clearAll()
                s.showEmpty("光盘已推出，临时缓存已清空。")
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                guard let s = self, s.local == nil, !s.exporting, !s.scanning else { return }
                s.checkOpticalChange()
            }
        })
        observed.append(NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.cancel()
            self?.stop()
            self?.discCache.clearAll()
        })
    }

    private func checkOpticalChange() {
        let currentCDID = disc?.identity
        let currentDataID = dataDisc?.identity
        work.async {
            let source = try? Disc.findSource()
            DispatchQueue.main.async {
                switch source {
                case let .audioCD(cd) where cd.identity != currentCDID:
                    self.refresh()
                case let .dataDisc(dd) where dd.identity != currentDataID:
                    self.refresh()
                case nil where currentCDID != nil || currentDataID != nil:
                    self.discCache.clearAll()
                    self.refresh()
                default:
                    break
                }
            }
        }
    }

    private func configureEngine(for format: AVAudioFormat) {
        if currentFormat.sampleRate == format.sampleRate &&
            currentFormat.channelCount == format.channelCount &&
            currentFormat.commonFormat == format.commonFormat
        {
            return
        }
        if started { node.stop(); started = false }
        if engine.isRunning { engine.stop() }
        engine.disconnectNodeOutput(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        currentFormat = format
        currentSampleRate = format.sampleRate
    }

    func tick() {
        guard playing, started, let t = node.lastRenderTime, let p = node.playerTime(forNodeTime: t),
              p.sampleTime >= 0 else { return }
        elapsed = min(current?.seconds ?? 0, Double(startFrame + Int(p.sampleTime)) / max(1, currentSampleRate))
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
        playing = false; loading = false; cachingTrack = false; started = false
    }

    func showEmpty(_ message: String = "") {
        stop()
        disc = nil; dataDisc = nil; selectedDataAlbum = nil; local = nil
        sourceMode = .none
        tracks = []; index = 0; elapsed = 0
        picked = []; verifyStates = [:]; albumSearch = ""; trackSearch = ""
        notice = message; error = ""; saved = nil
        album = nil; proposals = []; lookupNote = ""
    }

    func show(_ list: [Track], _ cd: Disc?, _ folder: URL?) {
        stop()
        if dataDisc != nil { discCache.clearAll() }
        disc = cd; dataDisc = nil; selectedDataAlbum = nil; local = folder
        if let cd { sourceMode = .audioCD(cd) }
        else if let folder { sourceMode = .localFolder(folder) }
        else { sourceMode = .none }
        tracks = list; index = 0; elapsed = 0
        picked = []; verifyStates = [:]; albumSearch = ""; trackSearch = ""
        notice = ""; error = ""; saved = nil
        proposals = []; lookupNote = ""
        let id = cd?.musicID ?? catalog.items.first(where: { $0.folder == folder })?.discID
        album = id.flatMap { catalog.albums[$0] }
    }

    func showDataDisc(_ dd: DataDisc) {
        stop()
        if dataDisc?.identity != dd.identity { discCache.clearAll() }
        disc = nil; local = nil; dataDisc = dd
        picked = []; verifyStates = [:]; albumSearch = ""; trackSearch = ""
        notice = dd.fromIndex ? "索引秒开 · \(dd.albums.count) 张专辑" : "已扫描 \(dd.albums.count) 张专辑"
        error = ""; saved = nil; album = nil; proposals = []; lookupNote = ""
        if dd.albums.count == 1, let only = dd.albums.first {
            selectDataAlbum(only)
        } else {
            selectedDataAlbum = nil
            tracks = []; index = 0; elapsed = 0
            sourceMode = .dataDisc(dd, selectedAlbumID: nil)
        }
    }

    func selectDataAlbum(_ target: DataAlbum, autoPlayFilename: String? = nil) {
        guard let dd = dataDisc, !exporting, !scanning else { return }
        stop()
        selectedDataAlbum = target
        sourceMode = .dataDisc(dd, selectedAlbumID: target.id)
        picked = []; verifyStates = [:]; trackSearch = ""; error = ""; saved = nil
        scanning = true
        work.async {
            let list = DataDiscScanner.loadTracks(for: target)
            let coverData = target.cover.flatMap { try? Data(contentsOf: $0) }
            DispatchQueue.main.async {
                self.scanning = false
                guard self.dataDisc?.identity == dd.identity, self.selectedDataAlbum?.id == target.id else { return }
                self.tracks = list
                let startIdx = autoPlayFilename.flatMap { fn in
                    list.firstIndex { $0.file?.lastPathComponent == fn }
                } ?? 0
                self.index = startIdx; self.elapsed = 0
                self.album = Album(
                    id: target.id,
                    title: target.title,
                    artist: target.artist.isEmpty ? dd.volumeName : target.artist,
                    tracks: list.map(\.title),
                    date: dd.mediaKind,
                    cover: coverData
                )
                if autoPlayFilename != nil, list.indices.contains(startIdx) {
                    self.play(0)
                }
            }
        }
    }

    func playDataTrack(album target: DataAlbum, filename: String) {
        selectDataAlbum(target, autoPlayFilename: filename)
    }

    func backToAlbumList() {
        guard let dd = dataDisc, !exporting, !scanning else { return }
        stop()
        selectedDataAlbum = nil
        sourceMode = .dataDisc(dd, selectedAlbumID: nil)
        tracks = []; index = 0; elapsed = 0; picked = []; verifyStates = [:]; trackSearch = ""; album = nil
    }

    func refresh() {
        guard !exporting, !scanning else { return }
        stop(); scanning = true
        work.async {
            let result = Result { try Disc.findSource() }
            DispatchQueue.main.async {
                self.scanning = false
                switch result {
                case let .success(.audioCD(d)):
                    self.show(d.tracks, d, nil)
                case let .success(.dataDisc(dd)):
                    self.showDataDisc(dd)
                case let .failure(e):
                    self.discCache.clearAll()
                    self.showEmpty(e.localizedDescription)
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

    /// Loads audio files from a local folder (supports 44.1 / 48 / 88.2 / 96 / 192 kHz WAV, FLAC, ALAC/M4A, AIFF, MP3).
    static func files(_ dir: URL) throws -> [Track] {
        let files = try FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles
        )
        .filter { supportedAudioExtensions.contains($0.pathExtension.lowercased()) }
        .sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        var list = [Track]()
        for url in files {
            if let t = readAudioTrackMetadata(url, id: list.count + 1) {
                list.append(t)
            }
        }
        guard !list.isEmpty else { throw Problem("请选择包含 WAV、FLAC、ALAC、AIFF 或 MP3 音频文件的文件夹。") }
        return list
    }

    func load(_ dir: URL) throws {
        // Prevent removable read-only optical disc volumes from polluting library.json!
        let vals = try? dir.resourceValues(forKeys: [.volumeIsReadOnlyKey, .volumeIsRemovableKey])
        if vals?.volumeIsReadOnly == true && vals?.volumeIsRemovable == true && dir.path.hasPrefix("/Volumes/") {
            let dd = try DataDiscScanner.scan(
                volumeURL: dir,
                device: "volume",
                identity: UInt64(abs(dir.path.hashValue)),
                mediaKind: "只读光盘"
            )
            showDataDisc(dd)
            return
        }
        let list = try Self.files(dir)
        show(list, nil, dir)
        catalog.index(dir, list.count, nil); persist()
    }

    func toggle() {
        guard !exporting, !scanning, current != nil else { return }
        if playing {
            tick(); stop()
        } else {
            play(elapsed)
        }
    }

    func select(_ i: Int) {
        guard tracks.indices.contains(i), !exporting, !scanning else { return }
        if index == i {
            toggle(); return
        }
        index = i; play(0)
    }

    func step(_ dx: Int) {
        guard !tracks.isEmpty, !exporting, !scanning else { return }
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
        guard let track = current, !exporting, !scanning else { return }
        stop(); error = ""
        let job = Job(), cd = disc, dd = dataDisc, limit = retries
        let trackSampleRate = max(1, track.sampleRate)
        let start: Int
        if cd != nil {
            start = min((track.frames - 1) / 588, max(0, Int(seconds * 75))) * 588
        } else {
            start = min(max(0, track.frames - 1), max(0, Int(seconds * trackSampleRate)))
        }
        elapsed = Double(start) / trackSampleRate; startFrame = start
        playing = true; loading = true; playerJob = job

        work.async {
            do {
                var playFileOverride: URL? = nil
                if let dd, let srcURL = track.file {
                    DispatchQueue.main.async {
                        guard !job.cancelled else { return }
                        self.cachingTrack = true
                        if track.expectedSHA256 != nil {
                            self.verifyStates[track.id] = .checking
                        }
                    }
                    do {
                        let discID = "\(dd.volumeName)-\(dd.identity)"
                        let entry = try self.discCache.prepare(
                            discID: discID,
                            sourceURL: srcURL,
                            expectedSHA256: track.expectedSHA256,
                            maxRetries: limit,
                            job: job
                        )
                        playFileOverride = entry.localURL
                        DispatchQueue.main.async {
                            guard !job.cancelled else { return }
                            self.cachingTrack = false
                            if entry.verified {
                                self.verifyStates[track.id] = .verified
                            }
                        }
                    } catch {
                        DispatchQueue.main.async {
                            guard !job.cancelled else { return }
                            self.cachingTrack = false
                            self.verifyStates[track.id] = .failed(error.localizedDescription)
                        }
                        throw error
                    }
                }

                // Determine exact target AVAudioFormat for dynamic sample-rate engine reconfiguration
                let targetFormat: AVAudioFormat
                let actualFrames: Int
                if let url = playFileOverride ?? track.file, let af = try? AVAudioFile(forReading: url) {
                    targetFormat = af.processingFormat
                    actualFrames = Int(af.length)
                } else {
                    targetFormat = pcm
                    actualFrames = track.frames
                }

                try stream(limit, cd, track, min(start, max(0, actualFrames - 1)), job, fileOverride: playFileOverride) { [weak self] buffer, final, slots in
                    guard let s = self, !job.cancelled else { return }
                    do {
                        if !s.started {
                            s.configureEngine(for: targetFormat)
                        }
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
                DispatchQueue.main.async {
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
        if dataDisc != nil {
            importFromDataDisc()
            return
        }
        guard let cd = disc, !exporting, !scanning, !tracks.isEmpty else { return }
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
                        files.filter { supportedAudioExtensions.contains($0.pathExtension.lowercased()) }.count,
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

    /// Sequentially copies selected tracks (or full album) from a data music disc into ~/Music/雪莲/<专辑名>/ with SHA-256 verification.
    func importFromDataDisc() {
        guard let dd = dataDisc, let targetAlbum = selectedDataAlbum, !exporting, !scanning, !tracks.isEmpty else { return }
        let list = tracks.filter { picked.isEmpty || picked.contains($0.id) }
        tick(); stop(); saved = nil; error = ""; exporting = true; percent = 0; notice = "准备拷入本地资料库…"
        let job = Job(), limit = retries; exportJob = job
        work.async {
            let result = Result {
                try copyDataAlbumToLocal(
                    album: targetAlbum,
                    tracks: list,
                    destinationRoot: musicRoot,
                    retries: limit,
                    job: job
                ) { id, fraction in
                    DispatchQueue.main.async {
                        guard !job.cancelled else { return }
                        self.percent = fraction
                        self.notice = "正在拷入并校验第 \(two(id)) 首"
                    }
                }
            }
            DispatchQueue.main.async {
                self.exporting = false; self.exportJob = nil
                switch result {
                case .success(let (folder, copied, verified)):
                    guard self.dataDisc?.identity == dd.identity else { return }
                    let allCount = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                        .filter { supportedAudioExtensions.contains($0.pathExtension.lowercased()) }.count
                    self.catalog.index(folder, max(allCount, list.count), nil)
                    self.persist()
                    self.saved = folder
                    if verified > 0 {
                        self.notice = "已拷入 \(copied) 首（SHA-256 校验通过 \(verified) 首），已加入本地资料库"
                    } else {
                        self.notice = "已拷入 \(copied) 首至本地资料库，拔盘后可离线收听"
                    }
                case let .failure(e):
                    self.notice = ""
                    if job.cancelled {
                        self.notice = "已取消导入，已完成的文件已保留"
                    } else {
                        self.error = e.localizedDescription
                    }
                }
            }
        }
    }

    func eject() {
        guard !exporting, !scanning else { return }
        let targetDevice: String
        let expectedCDID = disc?.identity
        let isData = dataDisc != nil
        if let cd = disc {
            targetDevice = cd.device
        } else if let dd = dataDisc {
            targetDevice = dd.device
        } else {
            return
        }
        stop(); scanning = true
        if isData { discCache.clearAll() }
        work.async {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil"); p.arguments = [
                "eject",
                targetDevice,
            ]
            do {
                if let expectedCDID {
                    guard try Disc.find().identity == expectedCDID else { throw Problem("光盘已更换，请刷新。") }
                }
                try p.run(); p.waitUntilExit()
                guard p.terminationStatus == 0 else { throw Problem("推出失败，请关闭其他正在使用光驱的程序。") }
                DispatchQueue.main.async {
                    self.showEmpty("光盘已推出")
                    self.scanning = false
                }
            } catch {
                DispatchQueue.main.async { self.scanning = false; self.error = error.localizedDescription }
            }
        }
    }

    func persist() {
        do { try catalog.save() } catch { self.error = "资料库无法保存。" + error.localizedDescription }
    }

    func name(_ t: Track) -> String {
        if let custom = t.displayTitle, !custom.isEmpty { return custom }
        let number = t.file.map { Int($0.deletingPathExtension().lastPathComponent) ?? 0 } ?? t.id
        if disc != nil, let a = album, number > 0, number <= a.tracks.count,
           !a.tracks[number - 1].isEmpty
        {
            return a.tracks[number - 1]
        }
        return t.title
    }

    func identify() {
        guard let cd = disc, !online else { return }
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
        guard let id = disc?.musicID, !online else { return }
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

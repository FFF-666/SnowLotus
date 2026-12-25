import AVFoundation
import CryptoKit
import Foundation

struct Problem: LocalizedError {
    let message: String
    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? {
        message
    }
}

func two(_ n: Int) -> String {
    String(format: "%02d", n)
}

func clockText(_ seconds: Double) -> String {
    let t = max(0, Int(seconds))
    return "\(two(t / 60)):\(two(t % 60))"
}

let supportedAudioExtensions: Set<String> = ["wav", "flac", "m4a", "aif", "aiff", "mp3"]
let coverBaseNames: Set<String> = ["cover", "folder", "front", "album"]
let coverExtensions: Set<String> = ["jpg", "jpeg", "png", "webp"]

enum TrackVerifyState: Equatable {
    case none
    case checking
    case verified
    case failed(String)
}

struct Track: Identifiable {
    let id: Int
    let start: Int
    let frames: Int
    var file: URL?
    var sampleRate: Double = 44100
    var channels: UInt32 = 2
    var bitDepth: Int?
    var expectedSHA256: String?
    var displayTitle: String?

    var seconds: Double {
        Double(frames) / max(1, sampleRate)
    }

    var title: String {
        if let custom = displayTitle, !custom.isEmpty {
            return custom
        }
        if let f = file?.deletingPathExtension().lastPathComponent, Int(f) == nil {
            return f
        }
        return "音轨 " + two(id)
    }

    var rateText: String {
        let khz = sampleRate / 1000.0
        if abs(khz.rounded() - khz) < 0.05 {
            return "\(Int(khz.rounded())) kHz"
        }
        return String(format: "%.1f kHz", khz)
    }

    var isHiRes: Bool {
        sampleRate > 48000 || (bitDepth ?? 16) > 16
    }

    var codecLabel: String {
        guard let ext = file?.pathExtension.uppercased() else { return "CD-DA" }
        switch ext {
        case "M4A": return "ALAC"
        case "AIF": return "AIFF"
        default: return ext
        }
    }
}

struct DataAlbum: Identifiable, Hashable {
    let id: String // relative path (e.g. "Artist/2024 - Album")
    let title: String
    let artist: String
    let folder: URL
    let cover: URL?
    let trackURLs: [URL]
    let expectedHashes: [String: String]?
    let indexedTracks: [IndexedTrackMeta]?
}

struct IndexedTrackMeta: Codable, Hashable {
    let path: String
    let filename: String
    let title: String?
    let sampleRate: Double?
    let channels: UInt32?
    let bitDepth: Int?
    let duration: Double?
    let sha256: String?
}

struct DataDiscIndex: Codable {
    struct AlbumEntry: Codable {
        let id: String
        let title: String
        let artist: String?
        let folder: String
        let cover: String?
        let tracks: [IndexedTrackMeta]
    }
    let version: Int?
    let volumeName: String?
    let albums: [AlbumEntry]
}

struct DataDisc: Equatable {
    let device: String // e.g. "disk7"
    let identity: UInt64 // IORegistryEntryID
    let volumeURL: URL // /Volumes/<Label>
    let volumeName: String
    let mediaKind: String // "BD-R" / "BD-R DL" / "BDXL" / "BD-RE" / "DVD" / "CD-ROM"
    let albums: [DataAlbum]
    let fromIndex: Bool
}

enum OpticalSource: Equatable {
    case audioCD(Disc)
    case dataDisc(DataDisc)
}

func parseSHA256Manifest(_ text: String) -> [String: String] {
    var map = [String: String]()
    for raw in text.components(separatedBy: .newlines) {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.count >= 66, !line.hasPrefix("#") else { continue }
        let idx = line.index(line.startIndex, offsetBy: 64)
        let hash = String(line[..<idx]).lowercased()
        guard hash.allSatisfy({ $0.isHexDigit }) else { continue }
        var rel = String(line[idx...]).trimmingCharacters(in: .whitespaces)
        if rel.hasPrefix("*") { rel.removeFirst() }
        if rel.hasPrefix("./") { rel.removeFirst(2) }
        rel = rel.replacingOccurrences(of: "\\", with: "/")
        guard !rel.isEmpty else { continue }
        map[rel] = hash
    }
    return map
}

func readAudioTrackMetadata(_ url: URL, id: Int, expectedSHA256: String? = nil, displayTitle: String? = nil) -> Track? {
    guard let f = try? AVAudioFile(forReading: url),
          f.processingFormat.sampleRate > 0,
          f.processingFormat.channelCount >= 1,
          f.length > 0
    else { return nil }
    let sr = f.processingFormat.sampleRate
    let ch = f.processingFormat.channelCount
    let bits = Int(f.fileFormat.streamDescription.pointee.mBitsPerChannel)
    let depth: Int? = bits > 0 ? bits : (f.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int)
    return Track(
        id: id,
        start: 0,
        frames: Int(f.length),
        file: url,
        sampleRate: sr,
        channels: ch,
        bitDepth: depth,
        expectedSHA256: expectedSHA256,
        displayTitle: displayTitle
    )
}

enum DataDiscScanner {
    static func scan(
        volumeURL: URL,
        device: String,
        identity: UInt64,
        mediaKind: String
    ) throws -> DataDisc {
        let root = volumeURL.standardizedFileURL
        let volName = root.lastPathComponent
        let rootSumsURL = root.appendingPathComponent("SHA256SUMS.txt")
        let rootHashes = (try? String(contentsOf: rootSumsURL, encoding: .utf8)).map(parseSHA256Manifest) ?? [:]

        // Fast path: snowlotus-index.json (<0.5s instant open for 100 GB / 200+ albums)
        let indexURL = root.appendingPathComponent("snowlotus-index.json")
        if let data = try? Data(contentsOf: indexURL),
           let idx = try? JSONDecoder().decode(DataDiscIndex.self, from: data),
           !idx.albums.isEmpty
        {
            var albums = [DataAlbum]()
            for entry in idx.albums {
                let folderURL = entry.folder == "." || entry.folder.isEmpty
                    ? root
                    : root.appendingPathComponent(entry.folder, isDirectory: true)
                let coverURL = entry.cover.flatMap { c -> URL? in
                    let u = root.appendingPathComponent(c)
                    return FileManager.default.fileExists(atPath: u.path) ? u : nil
                }
                let trackURLs = entry.tracks.map { root.appendingPathComponent($0.path) }
                guard !trackURLs.isEmpty else { continue }

                var hashes = [String: String]()
                for t in entry.tracks {
                    let key = t.filename
                    if let h = t.sha256?.lowercased(), h.count == 64 {
                        hashes[key] = h
                    } else if let h = rootHashes[t.path] {
                        hashes[key] = h
                    }
                }
                // Merge optional album-local SHA256SUMS.txt
                if let localText = try? String(contentsOf: folderURL.appendingPathComponent("SHA256SUMS.txt"), encoding: .utf8) {
                    for (k, v) in parseSHA256Manifest(localText) {
                        hashes[URL(fileURLWithPath: k).lastPathComponent] = v
                    }
                }
                albums.append(DataAlbum(
                    id: entry.id,
                    title: entry.title,
                    artist: entry.artist ?? "",
                    folder: folderURL,
                    cover: coverURL,
                    trackURLs: trackURLs,
                    expectedHashes: hashes.isEmpty ? nil : hashes,
                    indexedTracks: entry.tracks
                ))
            }
            if !albums.isEmpty {
                return DataDisc(
                    device: device,
                    identity: identity,
                    volumeURL: root,
                    volumeName: idx.volumeName ?? volName,
                    mediaKind: mediaKind,
                    albums: albums,
                    fromIndex: true
                )
            }
        }

        // Fallback recursive scan (ignoring hidden / macOS / Windows metadata folders)
        let fm = FileManager.default
        let skipDirs: Set<String> = ["_MACOSX", "__MACOSX", "System Volume Information", "$RECYCLE.BIN"]
        var dirAudio = [URL: [URL]]()
        var dirCovers = [URL: URL]()
        let basePrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"

        if let e = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let u as URL in e {
                let name = u.lastPathComponent
                if name.hasPrefix(".") || skipDirs.contains(name) {
                    e.skipDescendants()
                    continue
                }
                guard let vals = try? u.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey]),
                      vals.isRegularFile == true else { continue }
                let ext = u.pathExtension.lowercased()
                let parent = u.deletingLastPathComponent().standardizedFileURL
                if supportedAudioExtensions.contains(ext) {
                    dirAudio[parent, default: []].append(u.standardizedFileURL)
                } else if coverExtensions.contains(ext) {
                    let stem = u.deletingPathExtension().lastPathComponent.lowercased()
                    if coverBaseNames.contains(stem) || dirCovers[parent] == nil {
                        if coverBaseNames.contains(stem) || dirCovers[parent] == nil {
                            dirCovers[parent] = u.standardizedFileURL
                        }
                    }
                }
            }
        }

        let sortedDirs = dirAudio.keys.sorted {
            $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }

        var albums = [DataAlbum]()
        for dir in sortedDirs {
            let tracks = (dirAudio[dir] ?? []).sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }
            guard !tracks.isEmpty else { continue }
            let relDir: String
            if dir.path == root.path {
                relDir = "."
            } else if dir.path.hasPrefix(basePrefix) {
                relDir = String(dir.path.dropFirst(basePrefix.count))
            } else {
                relDir = dir.lastPathComponent
            }

            let parts = relDir == "." ? [] : relDir.split(separator: "/").map(String.init)
            let title = parts.last ?? volName
            let artist = parts.count >= 2 ? parts[parts.count - 2] : ""

            var hashes = [String: String]()
            for t in tracks {
                let relFile = t.path.hasPrefix(basePrefix) ? String(t.path.dropFirst(basePrefix.count)) : t.lastPathComponent
                if let h = rootHashes[relFile] {
                    hashes[t.lastPathComponent] = h
                }
            }
            if let localText = try? String(contentsOf: dir.appendingPathComponent("SHA256SUMS.txt"), encoding: .utf8) {
                for (k, v) in parseSHA256Manifest(localText) {
                    hashes[URL(fileURLWithPath: k).lastPathComponent] = v
                }
            }

            albums.append(DataAlbum(
                id: relDir,
                title: title,
                artist: artist,
                folder: dir,
                cover: dirCovers[dir],
                trackURLs: tracks,
                expectedHashes: hashes.isEmpty ? nil : hashes,
                indexedTracks: nil
            ))
        }

        guard !albums.isEmpty else {
            throw Problem("检测到数据光盘「\(volName)」（\(mediaKind)），但盘内未找到可播放的音频文件（FLAC/WAV/ALAC/AIFF/MP3）。")
        }

        return DataDisc(
            device: device,
            identity: identity,
            volumeURL: root,
            volumeName: volName,
            mediaKind: mediaKind,
            albums: albums,
            fromIndex: false
        )
    }

    static func loadTracks(for album: DataAlbum) -> [Track] {
        var list = [Track]()
        let indexedByName: [String: IndexedTrackMeta] = Dictionary(
            uniqueKeysWithValues: (album.indexedTracks ?? []).map { ($0.filename, $0) }
        )
        for url in album.trackURLs {
            let fname = url.lastPathComponent
            let expected = album.expectedHashes?[fname]
            let meta = indexedByName[fname]
            if let meta, let sr = meta.sampleRate, sr > 0, let dur = meta.duration, dur > 0 {
                // Fast metadata path without hitting optical drive seek for every file!
                let frames = max(1, Int((dur * sr).rounded()))
                list.append(Track(
                    id: list.count + 1,
                    start: 0,
                    frames: frames,
                    file: url,
                    sampleRate: sr,
                    channels: meta.channels ?? 2,
                    bitDepth: meta.bitDepth,
                    expectedSHA256: expected ?? meta.sha256,
                    displayTitle: meta.title
                ))
            } else if let t = readAudioTrackMetadata(url, id: list.count + 1, expectedSHA256: expected, displayTitle: meta?.title) {
                list.append(t)
            }
        }
        return list
    }
}

/// Sequential single-track pre-cache for optical data discs with streaming SHA-256 verification and LRU cleanup.
final class DiscCache {
    struct Entry {
        let localURL: URL
        let verified: Bool
        let actualSHA256: String
        let attempts: Int
    }

    let rootURL: URL
    let maxFiles: Int
    let maxBytes: UInt64
    private let lock = NSLock()
    private var order: [URL] = []

    init(
        baseDir: URL = FileManager.default.temporaryDirectory.appendingPathComponent("SnowLotusDiscCache", isDirectory: true),
        maxFiles: Int = 5,
        maxBytes: UInt64 = 300 * 1024 * 1024
    ) {
        self.rootURL = baseDir
        self.maxFiles = maxFiles
        self.maxBytes = maxBytes
    }

    func cacheKey(discID: String, sourceURL: URL) -> URL {
        let digest = SHA256.hash(data: Data(sourceURL.path.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let ext = sourceURL.pathExtension.isEmpty ? "bin" : sourceURL.pathExtension.lowercased()
        return rootURL
            .appendingPathComponent(discID, isDirectory: true)
            .appendingPathComponent("\(digest).\(ext)")
    }

    /// Sequentially reads sourceURL into local SSD cache (zero random seek on optical drive).
    /// When expectedSHA256 is set, verifies streaming SHA-256 and automatically retries up to `maxRetries` times (default 2) on mismatch.
    func prepare(
        discID: String,
        sourceURL: URL,
        expectedSHA256: String?,
        maxRetries: Int = 2,
        job: Job,
        readOverride: ((Int, URL) throws -> Data)? = nil
    ) throws -> Entry {
        let fm = FileManager.default
        let target = cacheKey(discID: discID, sourceURL: sourceURL)
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)

        // Cache hit?
        if fm.fileExists(atPath: target.path), readOverride == nil {
            touchLRU(target)
            if let exp = expectedSHA256?.lowercased(), !exp.isEmpty {
                let cachedHash = try streamSHA256(of: target, job: job)
                if cachedHash == exp {
                    return Entry(localURL: target, verified: true, actualSHA256: cachedHash, attempts: 0)
                }
                try? fm.removeItem(at: target)
            } else {
                return Entry(localURL: target, verified: false, actualSHA256: "", attempts: 0)
            }
        }

        let expected = expectedSHA256?.lowercased()
        var lastHash = ""
        let totalAttempts = max(1, maxRetries + 1)

        for attempt in 1 ... totalAttempts {
            try job.check()
            let part = target.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).part")
            defer { try? fm.removeItem(at: part) }

            var hasher = SHA256()
            if let customRead = readOverride {
                let data = try customRead(attempt, sourceURL)
                hasher.update(data: data)
                try data.write(to: part, options: .atomic)
            } else {
                guard fm.createFile(atPath: part.path, contents: nil) else {
                    throw Problem("无法创建临时缓存文件，请检查磁盘空间。")
                }
                let src = try FileHandle(forReadingFrom: sourceURL)
                let dst = try FileHandle(forWritingTo: part)
                defer { try? src.close(); try? dst.close() }
                while true {
                    try job.check()
                    let chunk = try src.read(upToCount: 262_144) ?? Data()
                    if chunk.isEmpty { break }
                    hasher.update(data: chunk)
                    try dst.write(contentsOf: chunk)
                }
            }

            lastHash = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            if let exp = expected, !exp.isEmpty {
                if lastHash == exp {
                    try? fm.removeItem(at: target)
                    try fm.moveItem(at: part, to: target)
                    touchLRU(target)
                    evictIfNeeded(keeping: target)
                    return Entry(localURL: target, verified: true, actualSHA256: lastHash, attempts: attempt)
                }
                if attempt < totalAttempts {
                    Thread.sleep(forTimeInterval: 0.12)
                    continue
                }
                // Exhausted retries: still keep last file out of cache and throw explicit mismatch warning!
                throw Problem("SHA-256 校验失败（已重读 \(attempt) 次仍不符，可能发生光盘静默读错）：期望 \(exp.prefix(12))…，实际 \(lastHash.prefix(12))…")
            } else {
                try? fm.removeItem(at: target)
                try fm.moveItem(at: part, to: target)
                touchLRU(target)
                evictIfNeeded(keeping: target)
                return Entry(localURL: target, verified: false, actualSHA256: lastHash, attempts: attempt)
            }
        }
        throw Problem("光盘缓存读取失败。")
    }

    func streamSHA256(of url: URL, job: Job) throws -> String {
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

    private func touchLRU(_ url: URL) {
        lock.lock()
        defer { lock.unlock() }
        order.removeAll { $0 == url }
        order.append(url)
    }

    private func evictIfNeeded(keeping keep: URL) {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        func fileSize(_ u: URL) -> UInt64 {
            (try? fm.attributesOfItem(atPath: u.path)[.size] as? UInt64) ?? 0
        }
        while order.count > maxFiles {
            guard let oldest = order.first, oldest != keep else { break }
            order.removeFirst()
            try? fm.removeItem(at: oldest)
        }
        var total = order.reduce(UInt64(0)) { $0 + fileSize($1) }
        while total > maxBytes, order.count > 1 {
            guard let oldest = order.first, oldest != keep else { break }
            total -= min(total, fileSize(oldest))
            order.removeFirst()
            try? fm.removeItem(at: oldest)
        }
    }

    func clearAll() {
        lock.lock()
        order.removeAll()
        lock.unlock()
        try? FileManager.default.removeItem(at: rootURL)
    }
}

struct Disc: Equatable {
    let device: String
    let identity: UInt64
    let toc: Data
    let tracks: [Track]

    static func == (lhs: Disc, rhs: Disc) -> Bool {
        lhs.device == rhs.device && lhs.identity == rhs.identity && lhs.toc == rhs.toc
    }

    static func find() throws -> Disc {
        let items = try ioregMedia(className: "IOCDMedia")
        let discs = items
            .filter {
                ($0["IORegistryEntryName"] as? String)?
                    .contains("BP55EB40") == true && $0["Whole"] as? Bool == true
            }
        guard discs.count == 1, let d = discs.first else { throw Problem("请连接 BP55EB40，放入音乐 CD 或数据音乐盘，等光盘就绪后点刷新。") }
        guard let name = d["BSD Name"] as? String, name.range(
                  of: "^disk[0-9]+$",
                  options: .regularExpression
              ) != nil,
              let identity = d["IORegistryEntryID"] as? UInt64, let toc = d["TOC"] as? Data,
              let bytes = d["Size"] as? Int,
              d["Preferred Block Size"] as? Int == 2352 else { throw Problem("请使用标准音频 CD，数据盘和 DVD 不支持 CD 音轨模式。") }
        return try Disc(device: name, identity: identity, toc: toc, tracks: parse(toc, bytes))
    }

    /// Dual-mode optical source detection: Audio CD first (100% original path), then Blu-ray / DVD / CD-ROM data music discs.
    static func findSource() throws -> OpticalSource {
        if let cd = try? Disc.find() {
            return .audioCD(cd)
        }

        // Probe Blu-ray, DVD, and data CD media in IORegistry
        let mediaClasses: [(String, String)] = [
            ("IOBDMedia", "BD"),
            ("IODVDMedia", "DVD"),
            ("IOCDMedia", "CD-ROM"),
        ]
        var candidate: (device: String, identity: UInt64, kind: String, mountURL: URL)?
        for (cls, baseKind) in mediaClasses {
            guard let items = try? ioregMedia(className: cls) else { continue }
            // Prefer BP55EB40 first, fall back to any whole optical disc
            let ordered = items
                .filter { $0["Whole"] as? Bool == true }
                .sorted { a, b in
                    let aLG = (a["IORegistryEntryName"] as? String)?.contains("BP55EB40") == true
                    let bLG = (b["IORegistryEntryName"] as? String)?.contains("BP55EB40") == true
                    return aLG && !bLG
                }
            for item in ordered {
                guard let name = item["BSD Name"] as? String,
                      name.range(of: "^disk[0-9]+$", options: .regularExpression) != nil,
                      let identity = item["IORegistryEntryID"] as? UInt64 else { continue }
                // Skip raw 2352-byte audio CDs here (handled by Disc.find())
                if cls == "IOCDMedia", item["Preferred Block Size"] as? Int == 2352 { continue }
                guard let mountURL = mountPoint(forBSDDevice: name) else { continue }
                let sizeBytes = (item["Size"] as? Int64) ?? Int64((item["Size"] as? Int) ?? 0)
                let kind: String
                if baseKind == "BD" {
                    let isWritable = (item["Writable"] as? Bool) ?? false
                    if sizeBytes > 55_000_000_000 { kind = "BDXL" }
                    else if sizeBytes > 27_000_000_000 { kind = isWritable ? "BD-R DL" : "BD-R DL" }
                    else { kind = "BD-R" }
                } else {
                    kind = baseKind
                }
                candidate = (name, identity, kind, mountURL)
                break
            }
            if candidate != nil { break }
        }

        guard let hit = candidate else {
            throw Problem("请连接光驱，放入音乐 CD 或数据音乐光盘（BD-R / BDXL / DVD），等光盘挂载后点刷新。")
        }
        let dataDisc = try DataDiscScanner.scan(
            volumeURL: hit.mountURL,
            device: hit.device,
            identity: hit.identity,
            mediaKind: hit.kind
        )
        return .dataDisc(dataDisc)
    }

    private static func ioregMedia(className: String) throws -> [[String: Any]] {
        let proc = Process(), pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        proc.arguments = ["-a", "-r", "-c", className]
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard !data.isEmpty,
              let items = try PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]]
        else { return [] }
        return items
    }

    private static func mountPoint(forBSDDevice device: String) -> URL? {
        let proc = Process(), pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        proc.arguments = ["info", "-plist", device]
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        if let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let mp = dict["MountPoint"] as? String, !mp.isEmpty {
            return URL(fileURLWithPath: mp)
        }
        // Check slice partitions (e.g. disk7s1) if whole disk isn't mounted directly
        if let vols = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeIsReadOnlyKey, .volumeIsRemovableKey],
            options: [.skipHiddenVolumes]
        ) {
            for v in vols {
                let p2 = Process(), pipe2 = Pipe()
                p2.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
                p2.arguments = ["info", "-plist", v.path]
                p2.standardOutput = pipe2
                p2.standardError = FileHandle.nullDevice
                guard (try? p2.run()) != nil else { continue }
                let d2 = pipe2.fileHandleForReading.readDataToEndOfFile()
                p2.waitUntilExit()
                if let dict = try? PropertyListSerialization.propertyList(from: d2, format: nil) as? [String: Any],
                   let whole = dict["ParentWholeDisk"] as? String, whole == device {
                    return v
                }
            }
        }
        return nil
    }

    static func parse(_ toc: Data, _ bytes: Int) throws -> [Track] {
        let err = Problem("仅支持单区段、双声道音乐 CD。请确认光盘类型。")
        guard toc.count >= 26, (toc.count - 4) % 11 == 0, toc[2] == 1, toc[3] == 1 else { throw err }
        var marks = [Int: Int]()
        for j in stride(from: 4, to: toc.count, by: 11) {
            let k = Int(toc[j + 3])
            guard toc[j + 1] >> 4 == 1, (1 ... 99).contains(k) || k == 162 else { continue }
            guard toc[j + 1] & 12 == 0, toc[j + 9] < 60, toc[j + 10] < 75 else { throw err }
            marks[k] = (Int(toc[j + 8]) * 60 + Int(toc[j + 9])) * 75 + Int(toc[j + 10]) - 150
        }
        let n = marks.count - 1
        guard n > 0, marks.keys.sorted() == Array(1 ... n) + [162] else { throw err }
        let offsets = marks.keys.sorted().map { marks[$0]! }
        guard offsets[0] >= 0, offsets[n] * 2352 <= bytes else { throw err }
        return try (0 ..< n).map { i in
            let length = offsets[i + 1] - offsets[i]
            guard length > 0 else { throw err }
            return Track(id: i + 1, start: offsets[i], frames: length * 588)
        }
    }
}

final class Job {
    private let lock = NSLock()
    private var stopped = false
    func cancel() {
        lock.lock(); stopped = true; lock.unlock()
    }

    var cancelled: Bool {
        lock.lock(); defer { lock.unlock() }; return stopped
    }

    func check() throws {
        if cancelled {
            throw CancellationError()
        }
    }
}

final class Reader {
    let disc: Disc
    var retries = 2
    private(set) var recovered = 0
    private let fd: Int32
    #if TESTING
        init(_ disc: Disc, fixture: URL) throws {
            self.disc = disc; fd = Darwin.open(fixture.path, O_RDONLY)
            if fd < 0 {
                throw Problem("fixture open failed")
            }
        }
    #endif
    init(_ disc: Disc) throws {
        self.disc = disc
        let path = "/dev/r" + disc.device
        fd = Darwin.open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw Problem("无法打开光驱。请退出其他读盘软件，再刷新重试。") }
        guard try Disc.find().identity == disc.identity else { throw Problem("光盘已更换，请刷新。") }
    }

    deinit {
        if fd >= 0 {
            Darwin.close(fd)
        }
    }

    /// Use the raw CD device. Never combine sectors into a large optical I/O request.
    func read(_ start: Int, _ count: Int, _ job: Job) throws -> Data {
        var data = Data(count: 2352 * count)
        try data.withUnsafeMutableBytes { (buf: UnsafeMutableRawBufferPointer) in
            for j in 0 ..< count {
                try job.check()
                try retrySector(limit: retries, job: job) { attempt in
                    let n = pread(
                        fd,
                        buf.baseAddress!.advanced(by: j * 2352),
                        2352,
                        off_t((start + j) * 2352)
                    )
                    if n == 2352 {
                        if attempt > 0 {
                            recovered += 1
                        }
                        return true
                    }
                    if n < 0, errno != EIO, errno != EINTR {
                        throw Problem("光驱中断。请检查连接，重新放盘并刷新。")
                    }
                    return false
                } failed: { Problem("扇区 \(start + j) 无法读取，已重试 \(retries) 次。请检查光盘和连接。") }
            }
        }
        return data
    }

    func folder(_ root: URL, _ job: Job) throws -> URL {
        let t = disc.tracks[0]
        let sample = try read(t.start + min(750, t.frames / 588 - 1), 1, job)
        let sig = SHA256.hash(data: disc.toc + sample).prefix(6).map { String(format: "%02x", $0) }.joined()
        let folder = root.appendingPathComponent("CD-" + sig, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func header(_ frames: Int) -> Data {
        var h = Data()
        func ascii(_ s: String) {
            h.append(contentsOf: s.utf8)
        }
        func number(_ n: Int, _ bytes: Int = 4) {
            for i in 0 ..< bytes {
                h.append(UInt8(truncatingIfNeeded: n >> (8 * i)))
            }
        }
        ascii("RIFF"); number(frames * 4 + 36); ascii("WAVEfmt "); number(16)
        number(1, 2); number(2, 2); number(44100); number(176_400); number(4, 2); number(16, 2)
        ascii("data"); number(frames * 4)
        return h
    }

    func export(
        _ tracks: [Track],
        to root: URL,
        job: Job,
        codec: Codec = .wav,
        progress: (Int, Double) -> Void
    ) throws -> (URL, Int, Report) {
        let fm = FileManager.default, dest = try folder(root, job)
        let total = tracks.reduce(0) { $0 + $1.frames }
        var done = 0, saved = 0
        var report = Report(id: RipID(disc.tracks), sums: [], codec: codec)
        for t in tracks {
            try job.check()
            let before = recovered
            let url = dest.appendingPathComponent(two(t.id) + "." + codec.ext)
            let temp = dest.appendingPathComponent("." + UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: temp, withIntermediateDirectories: false)
            defer { try? fm.removeItem(at: temp) }
            let part = temp.appendingPathComponent("raw.wav")
            let output = temp.appendingPathComponent("output." + codec.ext)
            let exists = fm.fileExists(atPath: url.path)
            var source = SHA256()
            if !exists {
                guard fm.createFile(atPath: part.path, contents: nil)
                else { throw Problem("无法创建文件，请检查写入权限。") }
                let f = try FileHandle(forWritingTo: part)
                defer { try? f.close() }
                try f.write(contentsOf: Self.header(t.frames))
                for j in stride(from: 0, to: t.frames / 588, by: 75) {
                    let count = min(75, t.frames / 588 - j)
                    let bytes = try read(t.start + j, count, job)
                    try f.write(contentsOf: bytes)
                    source.update(data: bytes)
                    progress(t.id, Double(done + (j + count) * 490) / Double(total))
                }
                try f.synchronize(); try f.close()
                try codec.encode(part, output, job: job)
            }
            var sum = Sum(number: t.id)
            let last = t.id == disc.tracks.count
            var decoded = SHA256()
            try pcmData(exists ? url : output, t, codec, job) { data, pos in
                decoded.update(data: data)
                sum.add(data, pos, t, last)
            }
            guard exists || source.finalize() == decoded.finalize()
            else { throw Problem("解码结果不一致，未保存音轨 " + two(t.id)) }
            // Read the neighbouring six frames only for the offset-adjusted AccurateRip calculation.
            if !last {
                let next = try read(t.start + t.frames / 588, 1, job)
                sum.add(next, t.frames, t, false)
            }
            sum.retries = recovered - before
            try job.check()
            if !exists {
                try fm.moveItem(at: output, to: url); saved += 1
            }
            report.sums.append(sum)
            done += t.frames; progress(t.id, Double(done) / Double(total))
        }
        return (dest, saved, report)
    }
}

func retrySector(limit: Int, job: Job, read: (Int) throws -> Bool, failed: () -> Problem) throws {
    for i in 0 ... limit {
        try job.check()
        if try read(i) {
            return
        }
        if i < limit {
            Thread.sleep(forTimeInterval: Double(i + 1) * 0.06)
        }
    }
    throw failed()
}

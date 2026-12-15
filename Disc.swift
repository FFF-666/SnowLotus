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

struct Track: Identifiable {
    let id: Int
    let start: Int
    let frames: Int
    var file: URL?
    var seconds: Double {
        Double(frames) / 44100
    }

    var title: String {
        if let f = file?.deletingPathExtension().lastPathComponent, Int(f) == nil {
            return f
        }
        return "音轨 " + two(id)
    }
}

struct Disc {
    let device: String
    let identity: UInt64
    let toc: Data
    let tracks: [Track]
    static func find() throws -> Disc {
        let proc = Process(), pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        proc.arguments = ["-a", "-r", "-c", "IOCDMedia"]
        proc.standardOutput = pipe
        try proc.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard let items = try PropertyListSerialization
            .propertyList(from: data, format: nil) as? [[String: Any]] else { throw Problem("无法获取光盘信息") }
        let discs = items
            .filter {
                ($0["IORegistryEntryName"] as? String)?
                    .contains("BP55EB40") == true && $0["Whole"] as? Bool == true
            }
        guard discs.count == 1, let d = discs.first else { throw Problem("请连接 BP55EB40，放入音乐 CD，等光盘就绪后点刷新。") }
        guard let name = d["BSD Name"] as? String, name.range(
                  of: "^disk[0-9]+$",
                  options: .regularExpression
              ) != nil,
              let identity = d["IORegistryEntryID"] as? UInt64, let toc = d["TOC"] as? Data,
              let bytes = d["Size"] as? Int,
              d["Preferred Block Size"] as? Int == 2352 else { throw Problem("请使用标准音频 CD，数据盘和 DVD 不支持播放。") }
        return try Disc(device: name, identity: identity, toc: toc, tracks: parse(toc, bytes))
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

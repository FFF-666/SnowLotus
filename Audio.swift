import AVFoundation
import Foundation

enum Codec: String, CaseIterable, Codable {
    case wav = "WAV", flac = "FLAC", alac = "ALAC"
    var ext: String {
        self == .alac ? "m4a" : rawValue.lowercased()
    }

    var format: AudioFormatID {
        switch self {
        case .wav: return kAudioFormatLinearPCM;case .flac: return kAudioFormatFLAC;case .alac: return kAudioFormatAppleLossless
        }
    }

    func encode(_ input: URL, _ target: URL, job: Job) throws {
        try job.check()
        if self == .wav {
            try FileManager.default.moveItem(at: input, to: target); return
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        proc.arguments = [
            "-f",
            self == .flac ? "flac" : "m4af",
            "-d",
            self == .flac ? "flac" : "alac",
            input.path,
            target.path,
        ]
        try proc.run()
        while proc.isRunning {
            if job.cancelled {
                proc.terminate(); proc.waitUntilExit(); throw CancellationError()
            }
            Thread.sleep(forTimeInterval: 0.08)
        }
        guard proc.terminationStatus == 0 else { throw Problem("无损编码失败，未保存不完整文件。") }
    }
}

/// Compare the decoded samples, not just the file length or the container checksum.
func pcmData(
    _ url: URL,
    _ track: Track,
    _ codec: Codec,
    _ job: Job,
    _ consume: (Data, Int) throws -> Void
) throws {
    let f = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
    guard f.fileFormat.streamDescription.pointee.mFormatID == codec.format,
          f.processingFormat.sampleRate == 44100, f.processingFormat.channelCount == 2,
          f.length == track.frames, let buf = AVAudioPCMBuffer(
              pcmFormat: f.processingFormat,
              frameCapacity: 16384
          )
    else {
        throw Problem("音轨 " + two(track.id) + " 的格式或时长不符。请另选文件夹。")
    }
    var count = 0
    while count < track.frames {
        try job.check()
        try f.read(into: buf, frameCount: AVAudioFrameCount(min(16384, track.frames - count)))
        guard buf.frameLength > 0, let b = buf.int16ChannelData?[0] else { throw Problem("音频文件不完整") }
        try consume(Data(bytes: b, count: Int(buf.frameLength) * 4), count)
        count += Int(buf.frameLength)
    }
}

struct RipID: Codable, Equatable {
    let tracks: Int
    let a: UInt32, b: UInt32, c: UInt32
    init(_ list: [Track]) {
        tracks = list.count
        let offsets = list.map(\.start)
        let end = offsets.last! + list.last!.frames / 588
        a = UInt32(truncatingIfNeeded: offsets.reduce(end,+))
        var id = (tracks + 1) * end, sum = 0
        for (i, o) in offsets.enumerated() {
            id += (i + 1) * max(1, o)
            var sec = (o + 150) / 75
            while sec > 0 {
                sum += sec % 10; sec /= 10
            }
        }
        b = UInt32(truncatingIfNeeded: id)
        let duration = (end + 150) / 75 - (offsets[0] + 150) / 75
        c = UInt32((sum % 255) << 24 | (duration << 8) | tracks)
    }

    var name: String {
        String(format: "dBAR-%03d-%08x-%08x-%08x.bin", tracks, a, b, c)
    }
}

struct Sum: Codable, Equatable {
    var number: Int
    var v1: UInt32 = 0, v2: UInt32 = 0
    var retries = 0
    var offset = 6
    /// Positions are one-based. The ends of the disc have special exclusion zones.
    mutating func add(_ data: Data, _ position: Int, _ track: Track, _ last: Bool) {
        let firstPos = number == 1 ? 2940 : 1
        let lastPos = track.frames - (last ? 2940 : 0)
        let shift = position + 1 - offset
        let lo = max(0, firstPos - shift), hi = min(data.count / 4, lastPos - shift + 1)
        guard hi > lo else { return }
        var low = v1, folded = v2
        data.withUnsafeBytes { raw in
            for i in lo ..< hi {
                let word = raw.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)
                let x = UInt64(word) * UInt64(i + shift)
                let l = UInt32(truncatingIfNeeded: x)
                low &+= l
                folded &+= l &+ UInt32(x >> 32)
            }
        }
        v1 = low; v2 = folded
    }
}

struct Report: Codable {
    var id: RipID
    var sums: [Sum]
    var codec: Codec
    func compare(_ data: Data) throws -> [Int: String] {
        let stride = 13 + 9 * id.tracks, bad = Problem("参考文件与本张 CD 不匹配，或记录不完整。")
        guard !data.isEmpty, data.count % stride == 0, data.count <= 8_000_000 else { throw bad }
        func num(_ n: Int) -> UInt32 {
            data.withUnsafeBytes { $0.loadUnaligned(
                fromByteOffset: n,
                as: UInt32.self
            ) }
        }
        var result = [Int: String]()
        for base in Swift.stride(from: 0, to: data.count, by: stride) {
            guard data[base] == id.tracks, num(base + 1) == id.a, num(base + 5) == id.b,
                  num(base + 9) == id.c else { throw bad }
            for sum in sums {
                let p = base + 13 + (sum.number - 1) * 9, conf = data[p], crc = num(p + 1)
                if conf > 0, crc == sum.v1 || crc == sum.v2 {
                    result[sum.number] = "匹配 \(crc == sum.v2 ? "v2" : "v1") · 置信度 \(conf)"
                }
            }
        }
        return result
    }
}

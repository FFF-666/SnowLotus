import AVFoundation
import Foundation

@main struct Tests {
    static func main() async throws {
        let fm = FileManager.default, base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let raw = base.appendingPathComponent("input")
        let frames = 588 * 160
        let tracks = [Track(id: 1, start: 0, frames: frames), Track(id: 2, start: 160, frames: frames)]
        let cd = Disc(device: "fixture", identity: 0, toc: Data(), tracks: tracks)
        var samples = [UInt32]()
        for i in 0 ..< frames * 2 {
            samples.append(UInt32(truncatingIfNeeded: i * 0x1234567 + 12))
        }
        try samples.withUnsafeBytes { try Data($0).write(to: raw) }
        let r = try Reader(cd, fixture: raw), job = Job()
        var comparison: Report?
        for codec in Codec.allCases {
            let (folder, n, report) = try r.export(tracks, to: base, job: job, codec: codec) { _, _ in }
            precondition(n == 2)
            let skip = try r.export(tracks, to: base, job: job, codec: codec) { _, _ in }
            precondition(skip.1 == 0 && skip.2.sums == report.sums)
            if let other = comparison {
                precondition(other.sums == report.sums)
            }
            comparison = report
            let list = try Player.files(folder)
            precondition(list.count == (Codec.allCases.firstIndex(of: codec)! + 1) * 2)
            for t in list {
                let stop = Job()
                try stream(0, nil, t, 0, stop) { _, _, slots in slots.signal() }
            }
            print(codec.rawValue, "decoded PCM, skip and local playback OK")
        }
        let report = comparison!
        for (j, s) in report.sums.enumerated() {
            var a: UInt32 = 0, b: UInt32 = 0
            for n in (j == 0 ? 2940 : 1) ... (j == 1 ? frames - 2940 : frames) {
                let word = UInt64(samples[j * frames + n - 1 + 6]) * UInt64(n)
                a &+= UInt32(truncatingIfNeeded: word)
                b &+= UInt32(truncatingIfNeeded: word >> 32)
            }
            precondition(s.v1 == a && s.v2 == a &+ b)
        }
        var ref = Data([2])
        func push(_ v: UInt32) {
            withUnsafeBytes(of: v.littleEndian) { ref.append(contentsOf: $0) }
        }
        push(report.id.a); push(report.id.b); push(report.id.c)
        ref.append(9); push(report.sums[0].v1); push(0)
        ref.append(5); push(report.sums[1].v2); push(0)
        let matches = try report.compare(ref)
        precondition(matches.count == 2)
        ref[1] ^= 1
        do { _ = try report.compare(ref); fatalError() } catch is Problem {}
        var tries = 0
        try retrySector(limit: 2, job: job) { k in tries += 1; return k == 2 } failed: { Problem("fail") }
        precondition(tries == 3)
        do { try retrySector(limit: 1, job: job) { _ in
            false
        } failed: { Problem("fail") }; fatalError() } catch is Problem {}
        job.cancel()
        do { _ = try r.read(0, 1, job); fatalError() } catch is CancellationError {}
        print("retry, cancel, AccurateRip v1/v2, invalid record OK")
        let offsets = [
            150,
            22767,
            41887,
            58317,
            72102,
            91375,
            104_652,
            115_380,
            132_165,
            143_932,
            159_870,
            174_597,
            267_257,
        ]
        let list = (0 ..< 12).map { Track(
            id: $0 + 1,
            start: offsets[$0] - 150,
            frames: (offsets[$0 + 1] - offsets[$0]) * 588
        ) }
        let id = Disc(device: "", identity: 1, toc: Data(), tracks: list).musicID
        precondition(id == "I5l9cCSFccLKFEKS.7wqSZAorPU-")
        print("MusicBrainz Disc ID OK")
        if CommandLine.arguments.contains("--online") {
            let albums = try await Metadata.lookup(id, 12)
            print("release count", albums.count, albums[0].tracks.count)
            let data = try await Metadata.cover(albums[0].id)
            print("cover bytes", data.count)
        }
    }
}

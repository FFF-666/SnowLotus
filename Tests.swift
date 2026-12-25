import AVFoundation
import CryptoKit
import Foundation

@main struct Tests {
    static func writeSyntheticWAV(to url: URL, sampleRate: Int, frames: Int, freq: Double = 440) throws {
        var data = Data()
        func ascii(_ s: String) { data.append(contentsOf: s.utf8) }
        func num(_ n: Int, _ bytes: Int = 4) {
            for i in 0 ..< bytes { data.append(UInt8(truncatingIfNeeded: n >> (8 * i))) }
        }
        let byteRate = sampleRate * 4
        ascii("RIFF"); num(frames * 4 + 36); ascii("WAVEfmt "); num(16)
        num(1, 2); num(2, 2); num(sampleRate); num(byteRate); num(4, 2); num(16, 2)
        ascii("data"); num(frames * 4)
        for i in 0 ..< frames {
            let v = Int16(sin(2.0 * Double.pi * freq * Double(i) / Double(sampleRate)) * 12000.0)
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0); data.append(contentsOf: $0) }
        }
        try data.write(to: url)
    }

    static func sha256Hex(of url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func main() async throws {
        let fm = FileManager.default, base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        // ============================================================
        // 1. Original v1.1 Audio CD / AccurateRip / MusicBrainz regression tests
        // ============================================================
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
            150, 22767, 41887, 58317, 72102, 91375, 104_652,
            115_380, 132_165, 143_932, 159_870, 174_597, 267_257,
        ]
        let list = (0 ..< 12).map { Track(
            id: $0 + 1,
            start: offsets[$0] - 150,
            frames: (offsets[$0 + 1] - offsets[$0]) * 588
        ) }
        let id = Disc(device: "", identity: 1, toc: Data(), tracks: list).musicID
        precondition(id == "I5l9cCSFccLKFEKS.7wqSZAorPU-")
        print("MusicBrainz Disc ID OK")

        // ============================================================
        // 2. v1.2 Data Music Disc tests (multi-album, 44.1 + 96 kHz, index + fallback, cache SHA-256 retry & LRU, local import)
        // ============================================================
        let discRoot = base.appendingPathComponent("MOCK_BDXL_MUSIC", isDirectory: true)
        let alb1Dir = discRoot.appendingPathComponent("Sakamoto/1996 - Smoochy", isDirectory: true)
        let alb2Dir = discRoot.appendingPathComponent("Hisaishi/2024 - HiRes Live", isDirectory: true)
        try fm.createDirectory(at: alb1Dir, withIntermediateDirectories: true)
        try fm.createDirectory(at: alb2Dir, withIntermediateDirectories: true)

        let wav44 = alb1Dir.appendingPathComponent("01 - Theme.wav")
        let wav96 = alb2Dir.appendingPathComponent("01 - Summer 96k.wav")
        let wav96b = alb2Dir.appendingPathComponent("02 - Finale 96k.wav")
        try writeSyntheticWAV(to: wav44, sampleRate: 44100, frames: 44100) // exact 1.0s
        try writeSyntheticWAV(to: wav96, sampleRate: 96000, frames: 192_000) // exact 2.0s @ 96 kHz
        try writeSyntheticWAV(to: wav96b, sampleRate: 96000, frames: 96000) // exact 1.0s @ 96 kHz
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: alb2Dir.appendingPathComponent("cover.png"))

        let h44 = try sha256Hex(of: wav44)
        let h96 = try sha256Hex(of: wav96)
        let h96b = try sha256Hex(of: wav96b)
        let sumsContent = """
        \(h44)  Sakamoto/1996 - Smoochy/01 - Theme.wav
        \(h96)  Hisaishi/2024 - HiRes Live/01 - Summer 96k.wav
        \(h96b)  Hisaishi/2024 - HiRes Live/02 - Finale 96k.wav
        """
        try sumsContent.write(to: discRoot.appendingPathComponent("SHA256SUMS.txt"), atomically: true, encoding: .utf8)

        // 2a. Fallback recursive scan (no snowlotus-index.json yet)
        let fallbackDisc = try DataDiscScanner.scan(
            volumeURL: discRoot, device: "disk9", identity: 99, mediaKind: "BDXL"
        )
        precondition(!fallbackDisc.fromIndex)
        precondition(fallbackDisc.albums.count == 2)
        let hiResAlb = fallbackDisc.albums.first { $0.artist == "Hisaishi" }!
        precondition(hiResAlb.title == "2024 - HiRes Live" && hiResAlb.cover != nil)
        precondition(hiResAlb.expectedHashes?["01 - Summer 96k.wav"] == h96)

        let hiResTracks = DataDiscScanner.loadTracks(for: hiResAlb)
        precondition(hiResTracks.count == 2)
        precondition(hiResTracks[0].sampleRate == 96000 && abs(hiResTracks[0].seconds - 2.0) < 0.001)
        precondition(hiResTracks[0].isHiRes && hiResTracks[0].rateText == "96 kHz")
        precondition(hiResTracks[0].expectedSHA256 == h96)

        // Verify 96 kHz audio streaming decodes cleanly at native sampleRate
        var seenRates = Set<Double>()
        let streamJob = Job()
        try stream(0, nil, hiResTracks[0], 0, streamJob) { buf, _, slots in
            seenRates.insert(buf.format.sampleRate)
            slots.signal()
        }
        // Drain main queue once
        try await Task.sleep(nanoseconds: 50_000_000)
        precondition(seenRates.contains(96000))
        print("v1.2 Fallback scan + 96 kHz Hi-Res streaming OK")

        // 2b. Fast path snowlotus-index.json (invoke tools/make_music_disc_index.py if available, else write JSON)
        let idxScript = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("tools/make_music_disc_index.py")
        if fm.fileExists(atPath: idxScript.path) {
            let py = Process()
            py.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            py.arguments = [idxScript.path, discRoot.path, "--volume-name", "MOCK_BDXL_100G"]
            try py.run(); py.waitUntilExit()
            precondition(py.terminationStatus == 0)
        } else {
            let idx = DataDiscIndex(
                version: 1,
                volumeName: "MOCK_BDXL_100G",
                albums: [
                    .init(id: "Hisaishi/2024 - HiRes Live", title: "2024 - HiRes Live", artist: "Hisaishi",
                          folder: "Hisaishi/2024 - HiRes Live", cover: "Hisaishi/2024 - HiRes Live/cover.png",
                          tracks: [
                              .init(path: "Hisaishi/2024 - HiRes Live/01 - Summer 96k.wav", filename: "01 - Summer 96k.wav",
                                    title: "01 - Summer 96k", sampleRate: 96000, channels: 2, bitDepth: 16, duration: 2.0, sha256: h96),
                          ]),
                ]
            )
            try JSONEncoder().encode(idx).write(to: discRoot.appendingPathComponent("snowlotus-index.json"))
        }
        let indexedDisc = try DataDiscScanner.scan(
            volumeURL: discRoot, device: "disk9", identity: 99, mediaKind: "BDXL"
        )
        precondition(indexedDisc.fromIndex && indexedDisc.volumeName == "MOCK_BDXL_100G")
        precondition(indexedDisc.albums.count >= 1)
        let idxTracks = DataDiscScanner.loadTracks(for: indexedDisc.albums.first { $0.artist == "Hisaishi" }!)
        precondition(idxTracks[0].sampleRate == 96000 && idxTracks[0].expectedSHA256 == h96)
        print("v1.2 snowlotus-index.json fast-path + Python indexer OK")

        // 2c. DiscCache SHA-256 verification, transient silent-corruption retry recovery, persistent failure alert & LRU eviction
        let cacheDir = base.appendingPathComponent("cache", isDirectory: true)
        let cache = DiscCache(baseDir: cacheDir, maxFiles: 2, maxBytes: 100 * 1024 * 1024)
        let cJob = Job()

        // Transient silent bit-flip on attempt 1, recovers cleanly on attempt 2!
        let realBytes = try Data(contentsOf: wav96)
        var corruptedBytes = realBytes
        corruptedBytes[corruptedBytes.count - 1] ^= 0xFF
        var attemptCalls = 0
        let recoveredEntry = try cache.prepare(
            discID: "d1", sourceURL: wav96, expectedSHA256: h96, maxRetries: 2, job: cJob
        ) { attempt, _ in
            attemptCalls += 1
            return attempt == 1 ? corruptedBytes : realBytes
        }
        precondition(recoveredEntry.verified && recoveredEntry.attempts == 2 && attemptCalls == 2)

        // Persistent mismatch throws explicit warning after exhausting 3 attempts (1 + 2 retries)
        var failCalls = 0
        do {
            _ = try cache.prepare(
                discID: "d1", sourceURL: wav96b, expectedSHA256: h96b, maxRetries: 2, job: cJob
            ) { _, _ in
                failCalls += 1
                return corruptedBytes
            }
            fatalError("Expected SHA-256 mismatch error")
        } catch is Problem {
            precondition(failCalls == 3)
        }

        // LRU eviction (maxFiles = 2): adding 3rd file evicts 1st
        let e1 = try cache.prepare(discID: "d2", sourceURL: wav44, expectedSHA256: h44, job: cJob)
        let e2 = try cache.prepare(discID: "d2", sourceURL: wav96, expectedSHA256: h96, job: cJob)
        let e3 = try cache.prepare(discID: "d2", sourceURL: wav96b, expectedSHA256: h96b, job: cJob)
        precondition(!fm.fileExists(atPath: e1.localURL.path))
        precondition(fm.fileExists(atPath: e2.localURL.path) && fm.fileExists(atPath: e3.localURL.path))
        cache.clearAll()
        precondition(!fm.fileExists(atPath: cacheDir.path))
        print("v1.2 DiscCache SHA-256 retry, mismatch alert, LRU & cleanup OK")

        // 2d. Copy data album to local library with SHA-256 verification
        let localLib = base.appendingPathComponent("LocalLib", isDirectory: true)
        let copyRes = try copyDataAlbumToLocal(
            album: hiResAlb, tracks: hiResTracks, destinationRoot: localLib, retries: 2, job: cJob
        ) { _, _ in }
        precondition(copyRes.copied == 2 && copyRes.verified == 2)
        precondition(fm.fileExists(atPath: copyRes.folder.appendingPathComponent("cover.png").path))
        let localTracks = try Player.files(copyRes.folder)
        precondition(localTracks.count == 2 && localTracks[0].sampleRate == 96000)
        print("v1.2 Data album copy to local library + SHA-256 verify OK")

        // ============================================================
        // 3. v1.2.1 Real-time track & cross-album search tests
        // ============================================================
        precondition(Player.matchesQuery("", in: ["Theme"]))
        precondition(Player.matchesQuery("hisaishi 96k", in: ["01 - Summer 96k", "Hisaishi"]))
        precondition(!Player.matchesQuery("hisaishi theme", in: ["01 - Summer 96k", "Hisaishi"]))

        let searchPlayer = Player()
        searchPlayer.tracks = hiResTracks
        searchPlayer.trackSearch = "finale"
        let hits = searchPlayer.filteredTrackEntries
        precondition(hits.count == 1 && hits[0].idx == 1 && hits[0].track.id == 2)
        searchPlayer.trackSearch = "02"
        precondition(searchPlayer.filteredTrackEntries.count == 1 && searchPlayer.filteredTrackEntries[0].idx == 1)
        searchPlayer.trackSearch = "nonexistent-song"
        precondition(searchPlayer.filteredTrackEntries.isEmpty)
        searchPlayer.trackSearch = ""
        precondition(searchPlayer.filteredTrackEntries.count == 2)

        searchPlayer.dataDisc = indexedDisc
        searchPlayer.albumSearch = "96k"
        let crossHits = searchPlayer.matchedDataTracks
        precondition(crossHits.count >= 1 && crossHits.contains { $0.filename == "01 - Summer 96k.wav" })
        searchPlayer.albumSearch = "theme"
        precondition(searchPlayer.matchedDataTracks.allSatisfy { $0.filename.localizedCaseInsensitiveContains("theme") })
        print("v1.2.1 Track search & cross-album data disc search OK")

        if CommandLine.arguments.contains("--online") {
            let albums = try await Metadata.lookup(id, 12)
            print("release count", albums.count, albums[0].tracks.count)
            let data = try await Metadata.cover(albums[0].id)
            print("cover bytes", data.count)
        }
    }
}

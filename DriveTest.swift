import AVFoundation
import Foundation

@main struct Checks {
    static func wait(_ n: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(n))
    }

    static func main() throws {
        setbuf(stdout, nil)
        guard CommandLine.arguments.count == 2 else { throw Problem("请提供参考文件夹") }
        let dir = URL(fileURLWithPath: CommandLine.arguments[1])
        let p = Player()
        p.volume = 0
        let d = try Disc.find()
        guard d.tracks.count >= 2, d.tracks[0].seconds > 40,
              d.tracks[1].seconds > 5 else { throw Problem("光盘时长不足") }
        print(d.device, d.tracks.count)
        p.show(d.tracks, d, nil)
        p.toggle()
        for _ in 0 ..< 24 where p.elapsed < 1 {
            wait(0.5)
        }
        print("Playing", p.playing, p.elapsed, p.error)
        guard p.playing, p.elapsed > 0 else { throw Problem("play failed") }
        p.toggle()
        let e = p.elapsed
        wait(0.5)
        precondition(!p.playing && p.elapsed == e)
        p.seek(32)
        p.toggle()
        wait(3)
        print("Seek", p.elapsed, p.error)
        precondition(p.elapsed > 32)
        p.stop()
        try p.show(Player.files(dir), nil, dir)
        p.index = 0
        p.play(p.tracks[0].seconds - 1)
        wait(3)
        print("Offline", p.index, p.elapsed, p.error)
        precondition(p.index == 1 && p.elapsed > 0)
        p.stop()
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let job = Job(), reader = try Reader(d)
        let result = try reader.export([d.tracks[0]], to: base, job: job) { _, _ in }
        let file = result.0.appendingPathComponent("01.wav")
        guard fm.contentsEqual(atPath: file.path, andPath: dir.appendingPathComponent("01.wav").path)
        else { throw Problem("01.wav 与参考不一致") }
        let skip = try reader.export([d.tracks[0]], to: base, job: job) { _, _ in }
        precondition(skip.1 == 0)
        job.cancel()
        do { _ = try reader.read(0, 1, job); fatalError() } catch is CancellationError {}
        print("OK")
    }
}

import AppKit
import CryptoKit
import Foundation

extension Disc {
    var musicID: String {
        let out = tracks.last!.start + tracks.last!.frames / 588 + 150
        var text = String(format: "01%02X%08X", tracks.count, out)
        for t in tracks {
            text += String(format: "%08X", t.start + 150)
        }
        text += String(repeating: "00000000", count: 99 - tracks.count)
        let digest = Data(Insecure.SHA1.hash(data: Data(text.utf8)))
        return digest.base64EncodedString().replacingOccurrences(of: "+", with: ".").replacingOccurrences(
            of: "/",
            with: "_"
        ).replacingOccurrences(of: "=", with: "-")
    }
}

struct Album: Codable, Identifiable {
    var id: String
    var title: String
    var artist: String
    var tracks: [String]
    var date: String
    var cover: Data?
    var subtitle: String {
        [artist, date].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct ShelfItem: Codable, Identifiable {
    let folder: URL
    var id: URL {
        folder
    }

    var title: String
    var count: Int
    var discID: String?
}

struct Catalog: Codable {
    var albums = [String: Album]()
    var items = [ShelfItem]()
    static var file: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SnowLotus/library.json")
    }

    static func load() -> Self {
        (try? JSONDecoder().decode(Self.self, from: Data(contentsOf: file))) ?? Self()
    }

    func save() throws {
        try FileManager.default.createDirectory(
            at: Self.file.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try JSONEncoder().encode(self).write(to: Self.file, options: .atomic)
    }

    mutating func index(_ dir: URL, _ count: Int, _ id: String?) {
        let key = id ?? items.first(where: { $0.folder == dir })?.discID
        items.removeAll { $0.folder == dir }
        items.insert(
            ShelfItem(folder: dir, title: key.flatMap { albums[$0]?.title } ?? dir.lastPathComponent,
                      count: count, discID: key),
            at: 0
        )
    }
}

enum Metadata {
    static let agent = "SnowLotus/1.2.1 (https://github.com/FFF-666/SnowLotus)"
    static func get(_ url: URL, limit: Int) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: 16)
        req.setValue(agent, forHTTPHeaderField: "User-Agent")
        let (bytes, resp) = try await URLSession.shared.bytes(for: req)
        guard let r = resp as? HTTPURLResponse, r.statusCode == 200 else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            throw Problem(code == 404 ? "MusicBrainz 暂无这张光盘的精确匹配。" : "在线服务未响应（HTTP \(code)），稍后再试。")
        }
        guard resp.expectedContentLength <= limit else { throw Problem("在线资料过大") }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw Problem("在线资料过大") }
            data.append(byte)
        }
        return data
    }

    static func parse(_ data: Data, _ discID: String, _ count: Int) throws -> [Album] {
        typealias Dict = [String: Any]
        let json = try JSONSerialization.jsonObject(with: data) as? Dict
        var albums = [Album]()
        for release in json?["releases"] as? [Dict] ?? [] {
            guard let id = release["id"] as? String, UUID(uuidString: id) != nil,
                  let title = release["title"] as? String else { continue }
            let artists = (release["artist-credit"] as? [Dict] ?? []).map { artist in
                let name = artist["name"] as? String ?? (artist["artist"] as? Dict)?["name"] as? String ?? ""
                return name + (artist["joinphrase"] as? String ?? "")
            }.joined()
            let media = release["media"] as? [Dict] ?? []
            for m in media {
                let ids = (m["discs"] as? [Dict] ?? []).compactMap { $0["id"] as? String }
                guard ids.contains(discID) || (media.count == 1 && ids.isEmpty),
                      let list = m["tracks"] as? [Dict], list.count == count else { continue }
                let names = list
                    .map {
                        ($0["title"] as? String) ?? (($0["recording"] as? Dict)?["title"] as? String) ?? ""
                    }
                albums.append(Album(
                    id: id,
                    title: title,
                    artist: artists,
                    tracks: names,
                    date: release["date"] as? String ?? ""
                ))
                break
            }
        }
        guard !albums.isEmpty else { throw Problem("未找到音轨目录一致的版本。") }
        return albums
    }

    static func lookup(_ discID: String, _ count: Int) async throws -> [Album] {
        let url =
            URL(string: "https://musicbrainz.org/ws/2/discid/" + discID + "?inc=artists+recordings&fmt=json")!
        return try await parse(get(url, limit: 6_000_000), discID, count)
    }

    static func cover(_ id: String) async throws -> Data {
        let url = URL(string: "https://coverartarchive.org/release/" + id + "/front-250")!
        return try await get(url, limit: 2_000_000)
    }
}

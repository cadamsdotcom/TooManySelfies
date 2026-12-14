import Foundation

/// Tiny file-based persistence: a few binary plists in Application Support.
enum Persistence {
    enum File: String, CaseIterable {
        case state, records, sizes, copies
    }

    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TooManySelfies", isDirectory: true)
    }

    static func url(_ file: File) -> URL {
        directory.appendingPathComponent(file.rawValue + ".plist")
    }

    static func load<T: Decodable>(_ type: T.Type, file: File) -> T? {
        guard let data = try? Data(contentsOf: url(file)) else { return nil }
        return try? PropertyListDecoder().decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ value: T, file: File) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url(file), options: .atomic)
    }

    static func deleteAll() {
        for file in File.allCases {
            try? FileManager.default.removeItem(at: url(file))
        }
    }
}

extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}

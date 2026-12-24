import Foundation

/// One file in Application Support holding iOS scan or queue data.
///
/// Reading distinguishes "there is no file" from "the file cannot be read", so
/// callers never replace data they were merely unable to open.
struct MobileDataFile {
    let url: URL

    init(name: String, directory: URL? = nil) {
        let directory = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ListenScrobbler", isDirectory: true)
        self.url = directory.appendingPathComponent(name)
    }

    /// Returns `nil` only when the file does not exist.
    func read() throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    func write(_ data: Data) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }

    func remove() throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        }
    }

    /// Keeps a copy next to the file, so replacing it does not destroy the only
    /// record of the user's listens.
    func preserveUnreadableCopy(of data: Data) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(
            to: url.appendingPathExtension("unreadable-\(UUID().uuidString)"),
            options: .atomic
        )
    }
}

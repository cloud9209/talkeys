import Foundation

/// 무슨 일이 있었는지 나중에 확인할 수 있게 `~/Library/Logs/Talkeys.log`에 한 줄씩 남긴다.
enum AppLog {
    static let fileURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Talkeys.log")

    private static let queue = DispatchQueue(label: "talkeys.log")
    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    static func write(_ message: String) {
        queue.async {
            let line = "\(timestampFormatter.string(from: Date())) \(message)\n"
            FileHandle.standardError.write(line.data(using: .utf8)!)
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: fileURL)
            }
        }
    }
}

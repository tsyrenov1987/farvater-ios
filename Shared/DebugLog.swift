#if DEBUG
    import Foundation

    /// Debug builds only: one JSON line per event in this process's Documents (the app and the extension
    /// each have their own), to read off a test device with `devicectl device copy from`. The app logs each
    /// full report of the extension and each change of its state; the extension logs its watchdog, stops
    /// and memory. No receipts, no destinations, no error texts.
    enum DebugLog {
        private static let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("tunnel-log.jsonl")

        static func write(_ line: [String: Any]) {
            guard let url else { return }
            var line = line
            if line["t"] == nil { line["t"] = Int64(Date().timeIntervalSince1970 * 1000) }
            guard var data = try? JSONSerialization.data(withJSONObject: line) else { return }
            data.append(0x0A)
            if let h = try? FileHandle(forWritingTo: url) {
                defer { try? h.close() }
                if (try? h.seekToEnd()) ?? 0 > 4 << 20 { return }
                try? h.write(contentsOf: data)
            } else {
                try? data.write(to: url)
            }
        }
    }
#endif

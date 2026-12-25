import Foundation
import XCTest

/// Optional folder of real sample books kept outside the repo.
public enum SampleCorpus {
    /// `IQRA_SAMPLES_DIR` if set, else `~/Downloads/iqra-samples`; nil when the folder is missing.
    public static var directory: URL? {
        let path = ProcessInfo.processInfo.environment["IQRA_SAMPLES_DIR"]
            ?? NSString(string: "~/Downloads/iqra-samples").expandingTildeInPath
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Sorted by name; empty when the folder is absent.
    public static func files(withExtension ext: String) -> [URL] {
        guard let directory,
              let contents = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil) else { return [] }
        return contents
            .filter { $0.pathExtension.lowercased() == ext.lowercased() }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    public static func skipUnlessPresent() throws {
        if directory == nil { throw XCTSkip("iqra sample corpus not present") }
    }
}

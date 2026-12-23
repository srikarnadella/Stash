// Desktop right-click → New file. Compiled into the app (for the self-test) and into the Finder extension.
import Foundation

// An empty "Untitled.ext" in the folder, or "Untitled 2.ext"… if taken. Never replaces a file.
func newEmptyFile(in dir: URL, ext: String) throws -> URL {
    var n = 1
    while true {
        let url = dir.appendingPathComponent(n == 1 ? "Untitled.\(ext)" : "Untitled \(n).\(ext)")
        do { try Data().write(to: url, options: .withoutOverwriting); return url }
        catch CocoaError.fileWriteFileExists { n += 1 }
    }
}

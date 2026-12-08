import Foundation

/// Detects Cursor locally without opening its settings or credential stores.
enum CursorInstallation {
    static var isInstalled: Bool {
        let files = FileManager.default
        let home = files.homeDirectoryForCurrentUser
        let candidates = [
            URL(fileURLWithPath: "/Applications/Cursor.app", isDirectory: true),
            home.appendingPathComponent("Applications/Cursor.app", isDirectory: true),
            home.appendingPathComponent("Library/Application Support/Cursor", isDirectory: true)
        ]
        let appInstalled = candidates.contains { url in
            var isDirectory: ObjCBool = false
            return files.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
        }
        return appInstalled || files.isExecutableFile(atPath: home.appendingPathComponent(".local/bin/cursor-agent").path)
    }
}

final class CursorUsageController {
    private(set) var state = CursorUsageState()
    var onChange: (() -> Void)?

    func refresh() {
        let installed = CursorInstallation.isInstalled
        let next = CursorUsageState(isInstalled: installed)
        guard next != state else { return }
        state = next
        onChange?()
    }
}

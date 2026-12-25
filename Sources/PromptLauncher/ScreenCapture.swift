import AppKit

/// Takes a picture of a part of the screen with the system's own selection (the one of ⌘⇧4).
@MainActor
enum ScreenCapture {
    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    /// Asks for the Screen Recording permission: with the system's dialog the first time, which macOS shows only
    /// once, and in System Settings after that.
    static func requestAccess() {
        let key = "didRequestScreenCapture"
        if UserDefaults.standard.bool(forKey: key) {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        } else {
            UserDefaults.standard.set(true, forKey: key)
            _ = CGRequestScreenCaptureAccess()
        }
    }

    /// Nil when the user pressed Esc.
    static func selectArea() async -> AttachedImage? {
        // The picture passes through a folder only this user can read, and is gone from it at once.
        guard let folder = try? FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                        appropriateFor: FileManager.default.temporaryDirectory, create: true) else { return nil }
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("capture.png")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-i", "-o", "-x", "-t", "png", file.path]
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            process.terminationHandler = { _ in done.resume() }
            do { try process.run() } catch {
                process.terminationHandler = nil
                done.resume()
            }
        }
        return (try? Data(contentsOf: file)).flatMap(AttachedImage.init)
    }
}

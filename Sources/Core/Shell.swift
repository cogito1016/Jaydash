import Foundation

/// Runs an external command (ps, docker, ...) and returns its stdout. Call from a background queue.
enum Shell {
    struct Result {
        let status: Int32
        let out: String
    }

    static func run(_ path: String, _ args: [String], timeout: TimeInterval = 10) -> Result? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args

        // Apps launched from Finder get a short PATH; extend it so docker credential helpers etc. can be found
        var env = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        env["PATH"] = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.docker/bin", "\(home)/.orbstack/bin",
                       "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")
        p.environment = env

        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice

        do { try p.run() } catch { return nil }

        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()

        return Result(status: p.terminationStatus, out: String(decoding: data, as: UTF8.self))
    }
}

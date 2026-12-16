import Dispatch
import Foundation

/// Executes a bundled command directly, without a shell. No command arguments or stdout are logged.
struct Command {
    let executable: URL
    let timeout: Double
    init(_ path: String, timeout: Double = 3) {
        executable = URL(fileURLWithPath: path)
        self.timeout = timeout
    }

    func call(_ arguments: [String]) throws -> Data {
        let job = Process()
        let pipe = Pipe()
        job.executableURL = executable
        job.arguments = arguments
        job.standardInput = FileHandle.nullDevice
        job.standardOutput = pipe
        job.standardError = FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment
        // Always act on the installed desktop profile, even when the app was launched from a shell.
        for key in ["UNIC_PROFILE", "UNIC_HOME", "UNIC_CONFIG", "UNIC_SOCKET"] { env.removeValue(forKey: key) }
        job.environment = env
        do { try job.run() } catch { throw BridgeIssue.unavailable }
        let timeoutWork = DispatchWorkItem {
            if job.isRunning {
                job.terminate()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                    if job.isRunning { kill(job.processIdentifier, SIGKILL) }
                }
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: timeoutWork)
        defer { timeoutWork.cancel() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        job.waitUntilExit()
        guard job.terminationReason == .exit else { throw BridgeIssue.timedOut }
        guard job.terminationStatus == 0 else { throw BridgeIssue.unavailable }
        return data
    }

    func value<T: Decodable>(_ type: T.Type, _ arguments: [String]) throws -> T {
        let data = try call(arguments + ["--json"])
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw BridgeIssue.invalidResult }
    }
}

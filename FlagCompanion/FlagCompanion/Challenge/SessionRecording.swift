import SessionKit
import os

/// Reads one terminal's output through `SessionParser` and reports each
/// command. Until the JSONL log exists (E6), the commands go to the system
/// log, where Xcode's console and Console.app show them:
///
/// ```
/// t1 c1 started: ls in /Users/me/CTFs/pico/enc/files
/// t1 c1 ended: exit 0, 134 bytes
/// ```
enum SessionRecording {
    private static let logger = Logger(subsystem: "FlagCompanion", category: "Session")

    /// The returned task ends by itself when the shell exits and `output`
    /// finishes. Parsing happens off the main thread, in `SessionParser`;
    /// this task only receives the events, which are few and small.
    static func start(tabNumber: Int, output: AsyncStream<[UInt8]>) -> Task<Void, Never> {
        let events = SessionParser.events(from: output)
        return Task {
            for await event in events { log(event, tab: tabNumber) }
        }
    }

    private static func log(_ event: SessionEvent, tab: Int) {
        switch event {
        case .commandStart(let id, let command, let directory):
            // Commands and output can hold secrets: `.private` hides them in
            // the system log unless a debugger is attached.
            logger.info(
                "t\(tab) \(id) started: \(command, privacy: .private) in \(directory ?? "?", privacy: .private)")
        case .commandEnd(let id, let exitCode, let output):
            let code = exitCode.map(String.init) ?? "unknown"
            let truncated = output.isTruncated ? ", truncated" : ""
            logger.info("t\(tab) \(id) ended: exit \(code), \(output.totalBytes) bytes\(truncated)")
            logger.debug("t\(tab) \(id) output: \(OutputCleaner.clean(output), privacy: .private)")
        case .rawChunk(let output):
            logger.debug("t\(tab) raw chunk: \(output.count) bytes")
        }
    }
}

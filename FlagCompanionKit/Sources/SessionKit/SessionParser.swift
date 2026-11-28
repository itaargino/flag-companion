/// The whole parser for one terminal: `OSCScanner` finds the markers, and
/// `SessionStateMachine` turns them into commands.
///
/// ```swift
/// var parser = SessionParser()
/// for chunk in chunks { events += parser.feed(chunk) }
/// events += parser.finish()  // the shell exited
/// ```
public struct SessionParser: Sendable {
    private var scanner = OSCScanner()
    private var machine: SessionStateMachine

    public init(outputLimit: Int = CommandOutputLimit.maxBytesPerCommand) {
        machine = SessionStateMachine(outputLimit: outputLimit)
    }

    public mutating func feed(_ chunk: [UInt8]) -> [SessionEvent] {
        scanner.feed(chunk).flatMap { machine.handle($0) }
    }

    /// Ends the session, closing a command the shell never ended.
    public mutating func finish() -> [SessionEvent] {
        machine.shellExited()
    }

    /// Parses a terminal's output as it arrives, off the main thread, so a
    /// command printing megabytes never makes the window stutter.
    ///
    /// `chunks` is read by a single task, one chunk at a time, so they are
    /// parsed in the order they were printed even when a marker is split
    /// between two of them. One `Task` per chunk would give no such order.
    /// When `chunks` finishes (the shell exited), the open command is closed
    /// and the returned stream finishes too.
    ///
    /// ```swift
    /// for await event in SessionParser.events(from: terminal.output) {
    ///     log.write(event)
    /// }
    /// ```
    public static func events(
        from chunks: AsyncStream<[UInt8]>,
        outputLimit: Int = CommandOutputLimit.maxBytesPerCommand
    ) -> AsyncStream<SessionEvent> {
        let (events, output) = AsyncStream.makeStream(of: SessionEvent.self)
        // Detached: it must not inherit the caller's actor, which in the app
        // is the main actor.
        let task = Task.detached {
            var parser = SessionParser(outputLimit: outputLimit)
            for await chunk in chunks {
                for event in parser.feed(chunk) { output.yield(event) }
            }
            for event in parser.finish() { output.yield(event) }
            output.finish()
        }
        output.onTermination = { _ in task.cancel() }
        return events
    }
}

import AppKit
import SwiftTerm

/// `TerminalEmulating` backed by SwiftTerm's `LocalProcessTerminalView`, which
/// creates the pseudo-terminal, runs the shell and draws its output.
///
/// ```swift
/// let terminal = SwiftTermTerminal()
/// terminal.start(ShellLaunch.login(shell: UserShell.path(), in: filesFolder))
/// ```
@MainActor
public final class SwiftTermTerminal: TerminalEmulating {
    private let terminalView = OutputTappingTerminalView(frame: .zero)
    private let processEvents = ProcessEvents()
    private let outputInput: AsyncStream<[UInt8]>.Continuation

    public var onExit: (() -> Void)?
    public var view: NSView { terminalView }
    public let output: AsyncStream<[UInt8]>

    public init(fontSize: CGFloat = 13) {
        (output, outputInput) = AsyncStream.makeStream(of: [UInt8].self)
        terminalView.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        // Text colors follow the system appearance, so the terminal matches light and dark mode.
        terminalView.nativeBackgroundColor = .textBackgroundColor
        terminalView.nativeForegroundColor = .textColor
        terminalView.processDelegate = processEvents
        // Only a copy is made here, on the main thread; parsing happens
        // wherever `output` is read.
        terminalView.onOutput = { [outputInput] bytes in outputInput.yield(Array(bytes)) }
        processEvents.onTerminated = { [weak self, outputInput] in
            outputInput.finish()
            self?.onExit?()
        }
    }

    public var hasRunningCommand: Bool {
        guard let process = terminalView.process, process.running, process.childfd >= 0 else {
            return false
        }
        // The terminal's foreground process group is the shell itself while it waits at
        // the prompt, and the running program's group while a command runs.
        let foregroundGroup = tcgetpgrp(process.childfd)
        return foregroundGroup > 0 && foregroundGroup != process.shellPid
    }

    public func start(_ launch: ShellLaunch) {
        terminalView.startProcess(
            executable: launch.executable,
            args: [],
            environment: launch.environment,
            execName: launch.processName,
            currentDirectory: launch.currentDirectory
        )
    }

    public func terminate() {
        processEvents.onTerminated = nil
        outputInput.finish()
        terminalView.process?.terminate()
    }

    public func focus() {
        terminalView.window?.makeFirstResponder(terminalView)
    }
}

/// A `LocalProcessTerminalView` that also hands every chunk the shell prints
/// to `onOutput`, right after drawing it. SwiftTerm calls `dataReceived` on
/// the main thread, so `onOutput` must stay quick.
private final class OutputTappingTerminalView: LocalProcessTerminalView {
    var onOutput: ((ArraySlice<UInt8>) -> Void)?

    override func dataReceived(slice: ArraySlice<UInt8>) {
        super.dataReceived(slice: slice)
        onOutput?(slice)
    }
}

/// Receives SwiftTerm's process callbacks, which arrive on the main queue.
@MainActor
private final class ProcessEvents: @preconcurrency LocalProcessTerminalViewDelegate {
    var onTerminated: (() -> Void)?

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        onTerminated?()
        onTerminated = nil
    }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
}

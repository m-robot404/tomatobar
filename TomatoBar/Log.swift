import Foundation

extension Notification.Name {
    static let tbLogDidAppend = Notification.Name("tbLogDidAppend")
}

protocol TBLogEvent: Encodable {
    var type: String { get }
    var timestamp: Date { get }
}

final class TBLogEventAppStart: TBLogEvent {
    let type = "appstart"
    let timestamp = Date()
}

final class TBLogEventTransition: TBLogEvent {
    let type = "transition"
    let timestamp = Date()

    private let event: String
    private let fromState: String
    private let toState: String
    private let tag: String?

    init(fromContext context: TBStateMachine.Context, tag: String? = nil) {
        event = context.event.map { "\($0)" } ?? "none"
        fromState = "\(context.fromState)"
        toState = "\(context.toState)"
        self.tag = tag
    }
}

final class TBLogEventTag: TBLogEvent {
    let type = "tag"
    let timestamp = Date()
    private let tag: String?

    init(tag: String?) {
        self.tag = tag
    }
}

private let logFileName = "TomatoBar.log"
private let lineEnd = Data([0x0A])

let logger = TBLogger()

final class TBLogger {
    let fileURL: URL?
    private let logHandle: FileHandle?
    private let encoder = JSONEncoder()

    init() {
        encoder.outputFormatting = .sortedKeys
        encoder.dateEncodingStrategy = .secondsSince1970

        let fileManager = FileManager.default
        guard let cachesDirectory = fileManager
            .urls(for: .cachesDirectory, in: .userDomainMask)
            .first
        else {
            print("cannot locate caches directory")
            fileURL = nil
            logHandle = nil
            return
        }

        let logURL = cachesDirectory.appendingPathComponent(logFileName)
        fileURL = logURL
        let path = logURL.path

        // Reuse an existing log file without truncating it. New JSON events
        // are appended after the last complete line on every app launch.
        if !fileManager.fileExists(atPath: path),
           !fileManager.createFile(atPath: path, contents: nil)
        {
            print("cannot create log file")
            logHandle = nil
            return
        }

        guard let handle = FileHandle(forWritingAtPath: path) else {
            print("cannot open log file")
            logHandle = nil
            return
        }

        do {
            try handle.seekToEnd()
        } catch {
            print("cannot seek to end of log file: \(error)")
        }

        logHandle = handle
    }

    deinit {
        try? logHandle?.close()
    }

    func append(event: TBLogEvent) {
        guard let logHandle else {
            return
        }

        do {
            let jsonData = try encoder.encode(event)
            try logHandle.seekToEnd()
            try logHandle.write(contentsOf: jsonData + lineEnd)
            try logHandle.synchronize()
            NotificationCenter.default.post(name: .tbLogDidAppend, object: nil)
        } catch {
            print("cannot write to log file: \(error)")
        }
    }
}

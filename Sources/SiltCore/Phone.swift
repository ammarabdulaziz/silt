import Foundation

/// Why talking to a phone did not work, in words for the user.
public struct PhoneError: Error, LocalizedError {
    public let text: String
    public var errorDescription: String? { text }
    static let shut = PhoneError(text: "The phone's files are closed until you unlock it. Unlock it and try again.")
    static let gone = PhoneError(text: "The phone stopped answering. Check the cable, unlock the phone and try again.")
}

/// One phone that adb can see.
public struct PhoneLink: Identifiable, Equatable, Sendable {
    public enum State: Sendable { case ready, locked, asleep }
    public var id: String { serial }
    public let serial: String, model: String, state: State
}

/// An Android phone on a cable. Everything goes through adb, Google's own tool for this.
public final class Phone: @unchecked Sendable {
    public let serial: String, name: String
    public init(serial: String, name: String) { self.serial = serial; self.name = name }

    public static var adb: String? {
        let home = NSHomeDirectory()
        return ["/opt/homebrew/bin/adb", "/usr/local/bin/adb", home + "/Library/Android/sdk/platform-tools/adb"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static func links() -> [PhoneLink] {
        guard let adb else { return [] }
        return parse(links: String(decoding: run(adb, ["devices", "-l"], limit: 15).out, as: UTF8.self))
    }
    public static func parse(links text: String) -> [PhoneLink] {
        text.split(separator: "\n").dropFirst().compactMap { l in
            let p = l.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard p.count > 1, !l.hasPrefix("*") else { return nil }
            let model = p.first { $0.hasPrefix("model:") }.map { $0.dropFirst(6).replacingOccurrences(of: "_", with: " ") } ?? "Android phone"
            return PhoneLink(serial: p[0], model: model, state: p[1] == "device" ? .ready : p[1] == "unauthorized" ? .locked : .asleep)
        }
    }

    /// Opens a phone and asks for the name its owner gave it.
    public static func open(_ l: PhoneLink) -> Phone {
        let named = (try? Phone(serial: l.serial, name: "").shell("settings get global device_name"))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Phone(serial: l.serial, name: named.isEmpty || named == "null" ? l.model : named)
    }

    // MARK: Commands

    /// Puts any text safely inside a shell command.
    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    @discardableResult public func shell(_ command: String, limit: Double = 60) throws -> String {
        guard let adb = Self.adb else { throw PhoneError(text: "Silt needs adb to talk to the phone.") }
        let r = Self.run(adb, ["-s", serial, "shell", "-T", command], limit: limit)
        // 255 is adb's own way of saying the phone is not there. Other codes come from the command.
        if r.code == 255 || (r.code != 0 && r.out.isEmpty && !isReady) { throw PhoneError.gone }
        return String(decoding: r.out, as: UTF8.self)
    }
    private var isReady: Bool { Self.links().contains { $0.serial == serial && $0.state == .ready } }

    public func capacity() -> (free: Int64, total: Int64)? {
        guard let s = try? shell("df -k \(PhoneRules.home)", limit: 15), let l = s.split(separator: "\n").last else { return nil }
        let p = l.split(separator: " ").compactMap { Int64($0) }
        return p.count >= 3 && p[0] > 0 ? (p[2] * 1024, p[0] * 1024) : nil
    }

    // MARK: The helper

    static var helperFile: String? {
        [Bundle.main.path(forResource: "phone", ofType: "jar"), ProcessInfo.processInfo.environment["SILT_HELPER"], FileManager.default.currentDirectoryPath + "/Resources/phone.jar"].compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0) }
    }
    /// Copies the helper into the phone's temporary folder and returns the command that starts it. It removes itself as it starts.
    func start(_ args: [String]) throws -> [String] {
        guard let adb = Self.adb, let file = Self.helperFile else { throw PhoneError(text: "Silt can't find adb or its phone helper.") }
        let there = "/data/local/tmp/silt-\(UUID().uuidString).jar"
        guard Self.run(adb, ["-s", serial, "push", file, there], limit: 30).code == 0 else { throw PhoneError.gone }
        return ["-s", serial, "shell", "-T", "CLASSPATH=\(there) app_process / local.silt.Helper " + args.map(Self.quote).joined(separator: " ")]
    }

    /// Runs one job and hands over each record as it arrives. Throws unless the phone said it finished.
    func each(_ args: [String], input: [String] = [], limit: Double = 600, _ record: (String) -> Void) throws {
        let command = try start(args)
        var rest = Data(), whole = false
        _ = Self.run(Self.adb!, command, input: Data(input.map { $0 + "\0" }.joined().utf8), limit: limit) { d in
            rest.append(d)
            var from = rest.startIndex
            while let z = rest[from...].firstIndex(of: 0) {
                let s = String(decoding: rest[from..<z], as: UTF8.self); from = z + 1
                if s == "end" { whole = true } else { record(s) }
            }
            rest = Data(rest[from...])
        }
        if !whole { throw PhoneError.gone }
    }
    public func all(_ args: [String], input: [String] = [], limit: Double = 600) throws -> [String] { var out: [String] = []; try each(args, input: input, limit: limit) { out.append($0) }; return out }

    /// Contents are read on the phone. Only the results cross the cable.
    public var reader: Duplicates.Reader { .init(edges: { self.hashes($0, edges: true) }, full: { self.hashes($0, edges: false) }, folders: { $0.map { _ in nil } }) }
    func hashes(_ paths: [String], edges: Bool) -> [String?] {
        guard !paths.isEmpty, let r = try? all(["hash", edges ? "edges" : "full"], input: paths, limit: 3600), r.count == paths.count else { return paths.map { _ in nil } }
        return r.map { $0 == "-" ? nil : $0 }
    }

    /// Copies one file to this Mac so it can be looked at here.
    public func copy(_ path: String, to local: URL) -> Bool {
        guard let adb = Self.adb else { return false }
        return Self.run(adb, ["-s", serial, "pull", path, local.path], limit: 600).code == 0
    }

    /// Shows something on the phone's own screen: a file, a folder, or an app's page in Settings.
    public func show(_ path: String, isFolder: Bool) throws {
        if let app = PhoneRules.app(path) { try shell("am start -a android.settings.APPLICATION_DETAILS_SETTINGS -d package:\(app)"); return }
        if isFolder {
            let id = "primary:" + path.dropFirst(PhoneRules.home.count + 1), safe = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id
            try shell("am start -a android.intent.action.VIEW -t vnd.android.document/directory -d " + Self.quote("content://com.android.externalstorage.documents/document/" + safe)); return
        }
        let row = try shell("content query --uri content://media/external/file --projection _id:mime_type --where " + Self.quote("_data='" + path.replacingOccurrences(of: "'", with: "''") + "'"))
        guard let m = row.firstMatch(of: #/_id=(\d+), mime_type=([^\s,]+)/#) else { throw PhoneError(text: "The phone does not list this file, so it can't open it.") }
        try shell("am start -a android.intent.action.VIEW --grant-read-uri-permission -t \(Self.quote(m.2 == "NULL" ? "*/*" : String(m.2))) -d content://media/external/file/\(m.1)")
    }

    // MARK: Running adb

    static func run(_ tool: String, _ args: [String], input: Data = Data(), limit: Double) -> (code: Int32, out: Data) {
        var out = Data()
        let code = run(tool, args, input: input, limit: limit) { out.append($0) }
        return (code, out)
    }
    static func run(_ tool: String, _ args: [String], input: Data = Data(), limit: Double, _ got: (Data) -> Void) -> Int32 {
        let p = Process(), i = Pipe(), o = Pipe()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        p.standardInput = i; p.standardOutput = o; p.standardError = FileHandle.nullDevice
        // Without this, a pulled cable while writing would end Silt.
        _ = fcntl(i.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        guard (try? p.run()) != nil else { return -1 }
        let stop = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: stop)
        DispatchQueue.global().async { try? i.fileHandleForWriting.write(contentsOf: input); try? i.fileHandleForWriting.close() }
        while true {
            let d = o.fileHandleForReading.availableData
            if d.isEmpty { break }
            got(d)
        }
        p.waitUntilExit(); stop.cancel()
        return p.terminationStatus
    }
}

/// Keeps the helper running to make small pictures, so each one takes a moment and not a second.
public final class PhonePictures: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?, input: FileHandle?, waiting: [Int32: (Data?) -> Void] = [:], next: Int32 = 0
    private let phone: Phone
    public init(_ phone: Phone) { self.phone = phone }
    deinit { process?.terminate() }

    /// `what` is a package name for an icon, or a path for a picture or video.
    public func picture(_ what: String, _ kind: String) async -> Data? {
        await withCheckedContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async { self.ask(what, kind) { c.resume(returning: $0) } }
        }
    }
    private func ask(_ what: String, _ kind: String, _ done: @escaping (Data?) -> Void) {
        lock.lock(); defer { lock.unlock() }
        if process?.isRunning != true { begin() }
        guard let input else { done(nil); return }
        next += 1; waiting[next] = done
        do { try input.write(contentsOf: Data("\(next)\t\(kind)\t\(what)\0".utf8)) } catch { waiting.removeValue(forKey: next)?(nil) }
    }
    private func begin() {
        input = nil
        guard let command = try? phone.start(["serve"]) else { return }
        let p = Process(), i = Pipe(), o = Pipe()
        p.executableURL = URL(fileURLWithPath: Phone.adb!); p.arguments = command
        p.standardInput = i; p.standardOutput = o; p.standardError = FileHandle.nullDevice
        _ = fcntl(i.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        guard (try? p.run()) != nil else { return }
        process = p; input = i.fileHandleForWriting
        Thread.detachNewThread { [weak self] in
            let h = o.fileHandleForReading
            func number() -> Int32? { (try? h.read(upToCount: 4)).flatMap { $0.count == 4 ? $0.reduce(0) { $0 << 8 | Int32($1) } : nil } }
            while let id = number(), let n = number(), n >= 0, n < 20_000_000 {
                let d = n == 0 ? nil : try? h.read(upToCount: Int(n))
                guard let self else { return }
                self.lock.lock(); let done = self.waiting.removeValue(forKey: id); self.lock.unlock()
                done?(d)
            }
            guard let self else { return }
            // The cable came out. Nobody should wait for an answer that will not come.
            self.lock.lock(); let left = self.waiting.values; self.waiting = [:]; if self.process === p { self.process = nil; self.input = nil }; self.lock.unlock()
            left.forEach { $0(nil) }
        }
    }
}

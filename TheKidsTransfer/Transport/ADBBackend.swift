import Foundation

/// Optional zero-hassle USB ADB fallback for provisioned/developer tablets that have
/// USB debugging enabled while USB mode is still set to Charging-only.
/// Scopes every call with `adb -s <serial>` and only ever touches `/sdcard`.
final class ADBBackend: TabletTransport {
    let transportKind: TransportKind = .adb
    let deviceName: String

    private let adbPath: String
    private let serial: String
    private let remoteRoot = "/sdcard"
    private static let exitSentinel = "__TKOS_EXIT__:"

    static func openFirstAvailable() -> ADBBackend? {
        guard let adb = findADB() else { return nil }
        guard let output = run(adb, args: ["devices", "-l"], timeout: 4)?.stdout else { return nil }

        // Collect all authorized non-network (USB) serials.
        // Never hijack wireless/TCP (`ip:port`) or mDNS (`_adb-tls-connect._tcp`) ADB sessions.
        var usbMarked: [String] = []
        var nonNetworkFallback: [String] = []

        for line in output.split(separator: "\n").dropFirst() {
            let text = String(line)
            let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count >= 2, parts[1] == "device" else { continue }
            let serial = parts[0]
            if isNetworkSerial(serial) { continue }
            if text.contains("usb:") {
                usbMarked.append(serial)
            } else {
                nonNetworkFallback.append(serial)
            }
        }

        let chosenSerial: String?
        if let first = usbMarked.first {
            chosenSerial = first
        } else if !nonNetworkFallback.isEmpty {
            // ADB's libusb backend omits `usb:` in `devices -l`; verify via USB-only `-d` selector.
            if let dSerial = run(adb, args: ["-d", "get-serialno"], timeout: 3),
               dSerial.exitCode == 0 {
                let candidate = dSerial.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                chosenSerial = (!candidate.isEmpty && !isNetworkSerial(candidate)) ? candidate : nonNetworkFallback.first
            } else {
                chosenSerial = nonNetworkFallback.first
            }
        } else {
            chosenSerial = nil
        }

        guard let serial = chosenSerial else { return nil }
        let model = readDeviceName(adb: adb, serial: serial)
        return ADBBackend(adbPath: adb, serial: serial, deviceName: model)
    }

    static func isNetworkSerial(_ serial: String) -> Bool {
        serial.contains(":") || serial.contains("._adb-tls-") || serial.hasPrefix("emulator-")
    }

    private init(adbPath: String, serial: String, deviceName: String) {
        self.adbPath = adbPath
        self.serial = serial
        self.deviceName = deviceName
    }

    func close() {}

    func isAlive() -> Bool {
        guard let res = Self.run(adbPath, args: ["-s", serial, "get-state"], timeout: 3) else {
            return false
        }
        return res.exitCode == 0 && res.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "device"
    }

    func storageVolume() throws -> StorageVolume? {
        guard let res = runRemoteShell("df -k \(shellQuote(remoteRoot))", timeout: 5) else {
            throw TransportError.disconnected
        }
        guard res.remoteExitCode == 0 else { return nil }
        let lines = res.stdout.split(separator: "\n")
        guard lines.count >= 2 else { return nil }
        let cols = lines[1].split(whereSeparator: \.isWhitespace)
        guard cols.count >= 4,
              let totalKB = UInt64(cols[1]),
              let availKB = UInt64(cols[3]) else {
            return nil
        }
        return StorageVolume(
            id: 1,
            name: "Tablet Storage",
            capacityBytes: totalKB * 1024,
            freeBytes: availKB * 1024
        )
    }

    func listDirectory(path: String) throws -> [TabletItem] {
        let normalized = TabletItem.normalizePath(path)
        let remote = remotePath(for: normalized)
        let q = shellQuote(remote)
        // Return 44 when directory doesn't exist; swallow per-entry stat failures so a valid directory exits 0.
        let script = "if [ ! -d \(q) ]; then exit 44; fi; find -H \(q) -mindepth 1 -maxdepth 1 -exec stat -L -c '%F\t%s\t%Y\t%n' {} + 2>/dev/null; true"
        guard let res = runRemoteShell(script, timeout: 20) else {
            throw TransportError.disconnected
        }
        if res.remoteExitCode == 44 {
            throw TransportError.notFound(normalized)
        }
        if res.remoteExitCode != 0 {
            throw TransportError.disconnected
        }

        var items: [TabletItem] = []
        for rawLine in res.stdout.split(separator: "\n") {
            let line = String(rawLine).trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            let cols = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false)
            guard cols.count == 4 else { continue }
            let ftype = String(cols[0])
            let size = UInt64(cols[1]) ?? 0
            let mtime = TimeInterval(cols[2]) ?? 0
            let full = String(cols[3])
            let name = (full as NSString).lastPathComponent
            let isFolder = ftype == "directory"
            guard StorageFilter.isVisible(name: name, isFolder: isFolder, parentPath: normalized) else {
                continue
            }
            let itemPath = TabletItem.joinPath(normalized, name)
            items.append(
                TabletItem(
                    id: "adb:\(itemPath)",
                    name: name,
                    path: itemPath,
                    size: isFolder ? 0 : size,
                    isFolder: isFolder,
                    modificationDate: mtime > 0 ? Date(timeIntervalSince1970: mtime) : nil,
                    mtpObjectId: 0,
                    storageId: 1
                )
            )
        }
        return items.sorted { a, b in
            if a.isFolder != b.isFolder { return a.isFolder }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    func ensureFolder(path: String) throws {
        let normalized = TabletItem.normalizePath(path)
        guard normalized != "/" else { return }
        let q = shellQuote(remotePath(for: normalized))
        guard let res = runRemoteShell("mkdir -p \(q)", timeout: 10) else {
            throw TransportError.disconnected
        }
        guard res.remoteExitCode == 0 else {
            throw TransportError.operationFailed("Could not create folder \(normalized).")
        }
    }

    func uploadFile(
        localURL: URL,
        toDirectoryPath: String,
        onProgress: @escaping (UInt64, UInt64) -> Bool
    ) throws {
        let resolvedURL = localURL.resolvingSymlinksInPath()
        let attrs = try FileManager.default.attributesOfItem(atPath: resolvedURL.path)
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        if !onProgress(0, size) { throw TransportError.cancelled }

        let dirPath = TabletItem.normalizePath(toDirectoryPath)
        try ensureFolder(path: dirPath)

        // Check free space before pushing.
        if let vol = try? storageVolume(), vol.freeBytes > 0, size > vol.freeBytes {
            throw TransportError.insufficientSpace(required: size, available: vol.freeBytes)
        }

        // Push to a hidden `.part` file first so interrupted copies are never indexed by ReadMe,
        // and an existing file is preserved until the push succeeds 100%.
        let token = String(UUID().uuidString.prefix(8))
        let tempRemotePath = remotePath(for: TabletItem.joinPath(dirPath, ".tkos-tmp-\(token).part"))
        let finalRemotePath = remotePath(for: TabletItem.joinPath(dirPath, localURL.lastPathComponent))
        let timeout = max(120.0, Double(size) / 262_144.0 + 120.0)

        let pushRes = Self.run(
            adbPath,
            args: ["-s", serial, "push", resolvedURL.path, tempRemotePath],
            timeout: timeout,
            shouldCancel: { !onProgress(0, size) }
        )

        guard let pushRes else {
            cleanupRemoteTemp(tempRemotePath)
            throw TransportError.disconnected
        }
        if pushRes.wasCancelled {
            cleanupRemoteTemp(tempRemotePath)
            throw TransportError.cancelled
        }
        guard pushRes.exitCode == 0 else {
            cleanupRemoteTemp(tempRemotePath)
            let detail = pushRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw TransportError.operationFailed(
                detail.isEmpty
                    ? "Could not copy “\(localURL.lastPathComponent)” to the tablet."
                    : "Could not copy “\(localURL.lastPathComponent)”: \(detail)"
            )
        }

        // Atomically move temp `.part` file into its final path.
        let mvCmd = "mv -f \(shellQuote(tempRemotePath)) \(shellQuote(finalRemotePath))"
        guard let mvRes = runRemoteShell(mvCmd, timeout: 15), mvRes.remoteExitCode == 0 else {
            cleanupRemoteTemp(tempRemotePath)
            throw TransportError.operationFailed("Could not finalize “\(localURL.lastPathComponent)” on the tablet.")
        }
        _ = onProgress(size, size)
    }

    func downloadItem(
        _ item: TabletItem,
        toLocalDirectory: URL,
        onProgress: @escaping (UInt64, UInt64) -> Bool
    ) throws {
        if !onProgress(0, item.size) { throw TransportError.cancelled }

        // Always walk folders via `listDirectory` so `StorageFilter.isVisible` is respected
        // and re-downloading an existing folder never nests `Books/Books/...`.
        if item.isFolder {
            let destDir = toLocalDirectory.appendingPathComponent(item.name)
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            let children = try listDirectory(path: item.path)
            for child in children {
                if !onProgress(0, child.size) { throw TransportError.cancelled }
                try downloadItem(child, toLocalDirectory: destDir, onProgress: onProgress)
            }
            return
        }

        let staged = try SafeLocalFileTransfer.prepareStagedFile(in: toLocalDirectory, filename: item.name)
        var committed = false
        defer {
            if !committed {
                SafeLocalFileTransfer.cleanupTempFile(staged.tempURL)
            }
        }

        let remote = remotePath(for: item.path)
        let timeout = max(120.0, Double(item.size) / 262_144.0 + 120.0)
        let pullRes = Self.run(
            adbPath,
            args: ["-s", serial, "pull", remote, staged.tempURL.path],
            timeout: timeout,
            shouldCancel: { !onProgress(0, item.size) }
        )

        guard let pullRes else {
            throw TransportError.disconnected
        }
        if pullRes.wasCancelled {
            throw TransportError.cancelled
        }
        guard pullRes.exitCode == 0 else {
            let detail = pullRes.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw TransportError.operationFailed(
                detail.isEmpty
                    ? "Could not copy “\(item.name)” from the tablet."
                    : "Could not copy “\(item.name)”: \(detail)"
            )
        }

        try SafeLocalFileTransfer.commitStagedFile(staged, modificationDate: item.modificationDate)
        committed = true
        _ = onProgress(item.size, item.size)
    }

    func deleteItem(_ item: TabletItem) throws {
        if item.isProtectedRootFolder {
            throw TransportError.protectedFolder(item.name)
        }
        let q = shellQuote(remotePath(for: item.path))
        guard let res = runRemoteShell("rm -rf \(q)", timeout: 25) else {
            throw TransportError.disconnected
        }
        guard res.remoteExitCode == 0 else {
            throw TransportError.operationFailed("Could not delete “\(item.name)”.")
        }
    }

    // MARK: - Internals

    private struct RemoteShellResult {
        let remoteExitCode: Int32
        let stdout: String
    }

    /// Runs a command via `adb -s <serial> shell -T` inside a subshell and parses an explicit remote exit sentinel,
    /// so `exit N` inside `command` never skips printing the sentinel and remote exit codes are always exact.
    private func runRemoteShell(_ command: String, timeout: TimeInterval) -> RemoteShellResult? {
        let wrapped = "( \(command) ); printf '\\n\(Self.exitSentinel)%d\\n' $?"
        guard let res = Self.run(adbPath, args: ["-s", serial, "shell", "-T", wrapped], timeout: timeout),
              res.exitCode == 0 else {
            return nil
        }

        let cleaned = res.stdout.replacingOccurrences(of: "\r\n", with: "\n")
        guard let range = cleaned.range(of: Self.exitSentinel, options: .backwards) else {
            return nil
        }
        let body = String(cleaned[..<range.lowerBound])
        let codeToken = cleaned[range.upperBound...]
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let codeStr = codeToken, let code = Int32(codeStr) else {
            return nil
        }
        return RemoteShellResult(remoteExitCode: code, stdout: body)
    }

    private func cleanupRemoteTemp(_ remotePath: String) {
        _ = runRemoteShell("rm -f \(shellQuote(remotePath))", timeout: 5)
    }

    private func remotePath(for normalized: String) -> String {
        normalized == "/" ? remoteRoot : remoteRoot + normalized
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func readDeviceName(adb: String, serial: String) -> String {
        let market = run(adb, args: ["-s", serial, "shell", "getprop", "ro.product.marketname"], timeout: 3)?
            .stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !market.isEmpty { return market }
        let model = run(adb, args: ["-s", serial, "shell", "getprop", "ro.product.model"], timeout: 3)?
            .stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return model.isEmpty ? "TheKids Tablet" : model
    }

    private static func findADB() -> String? {
        let candidates: [String?] = [
            Bundle.main.resourceURL?.appendingPathComponent("adb").path,
            "/opt/homebrew/bin/adb",
            "/usr/local/bin/adb",
            "/opt/homebrew/share/android-commandlinetools/platform-tools/adb",
            NSHomeDirectory() + "/Library/Android/sdk/platform-tools/adb",
        ]

        for path in candidates.compactMap({ $0 }) where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private struct CommandResult {
        let exitCode: Int32
        let stdout: String
        let stderr: String
        let wasCancelled: Bool
    }

    /// Runs a subprocess while concurrently draining stdout and stderr pipes (avoiding macOS 64 KB pipe deadlocks),
    /// setting `terminationHandler` before launch, and supporting responsive mid-flight cancellation.
    private static func run(
        _ executable: String,
        args: [String],
        timeout: TimeInterval,
        shouldCancel: (() -> Bool)? = nil
    ) -> CommandResult? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        let exitSem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in exitSem.signal() }

        do {
            try proc.run()
        } catch {
            return nil
        }

        // Drain stdout and stderr concurrently from launch so pipes can never fill and deadlock.
        let drainGroup = DispatchGroup()
        var outData = Data()
        var errData = Data()

        drainGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            drainGroup.leave()
        }

        drainGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            drainGroup.leave()
        }

        let deadline = Date().addingTimeInterval(timeout)
        var wasCancelled = false
        var timedOut = false

        while true {
            let slice: TimeInterval = shouldCancel != nil ? 0.08 : min(0.25, max(0.01, deadline.timeIntervalSinceNow))
            if exitSem.wait(timeout: .now() + slice) == .success {
                break
            }
            if let check = shouldCancel, check() {
                wasCancelled = true
                terminateAndReap(proc, exitSem: exitSem)
                break
            }
            if Date() >= deadline {
                timedOut = true
                terminateAndReap(proc, exitSem: exitSem)
                break
            }
        }

        _ = drainGroup.wait(timeout: .now() + 2.0)

        if timedOut {
            return nil
        }

        let stdout = String(data: outData, encoding: .utf8) ?? ""
        let stderr = String(data: errData, encoding: .utf8) ?? ""
        return CommandResult(
            exitCode: proc.terminationStatus,
            stdout: stdout,
            stderr: stderr,
            wasCancelled: wasCancelled
        )
    }

    private static func terminateAndReap(_ proc: Process, exitSem: DispatchSemaphore) {
        if proc.isRunning {
            proc.terminate()
            if exitSem.wait(timeout: .now() + 1.0) == .timedOut, proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
                _ = exitSem.wait(timeout: .now() + 1.0)
            }
        }
    }
}

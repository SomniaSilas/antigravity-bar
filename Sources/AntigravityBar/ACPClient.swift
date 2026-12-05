import Foundation

/// Thread-safe JSON-RPC 2.0 client over stdio for `agy acp`.
final class ACPClient: @unchecked Sendable {
    enum ACPError: LocalizedError {
        case executableNotFound(String)
        case processNotRunning
        case rpcError(code: Int, message: String)
        case invalidResponse
        case terminated

        var errorDescription: String? {
            switch self {
            case .executableNotFound(let path):
                return "未找到 agy 可执行文件（\(path)）。请确认已安装 Antigravity CLI。"
            case .processNotRunning:
                return "Antigravity ACP 后台服务未运行。"
            case .rpcError(_, let message):
                return message
            case .invalidResponse:
                return "收到无效的 ACP 协议响应。"
            case .terminated:
                return "Antigravity ACP 进程已退出。"
            }
        }
    }

    private let queue = DispatchQueue(label: "com.antigravity.menubar.acp", qos: .userInitiated)
    private var process: Process?
    private var stdinPipe: Pipe?
    private var stdoutPipe: Pipe?
    private var stderrPipe: Pipe?

    private var nextId: Int = 1
    private var pending: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var readBuffer = Data()

    var onSessionUpdate: (@Sendable (_ sessionId: String, _ update: [String: Any]) -> Void)?
    var onPermissionRequest: (@Sendable (_ requestId: Int, _ params: [String: Any]) -> Void)?
    var onProcessTerminated: (@Sendable (_ status: Int32, _ stderrTail: String) -> Void)?

    private var stderrTail = ""

    static func resolveAgyPath(customPath: String) -> String? {
        let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, FileManager.default.isExecutableFile(atPath: trimmed) {
            return trimmed
        }
        let candidates = [
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/agy").path,
            "/usr/bin/agy"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    func start(agyPath: String, appDataDir: String) async throws {
        stop()

        guard let resolvedPath = Self.resolveAgyPath(customPath: agyPath) else {
            throw ACPError.executableNotFound(agyPath.isEmpty ? "agy" : agyPath)
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: resolvedPath)
        var args = ["acp"]
        if !appDataDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args.append(contentsOf: ["--app-data-dir", appDataDir])
        }
        proc.arguments = args

        // Ensure PATH includes Homebrew & standard locations so child tools work
        var env = ProcessInfo.processInfo.environment
        let extraPaths = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if let existing = env["PATH"], !existing.isEmpty {
            env["PATH"] = "\(extraPaths):\(existing)"
        } else {
            env["PATH"] = extraPaths
        }
        proc.environment = env

        let stdinP = Pipe()
        let stdoutP = Pipe()
        let stderrP = Pipe()
        proc.standardInput = stdinP
        proc.standardOutput = stdoutP
        proc.standardError = stderrP

        queue.sync {
            self.process = proc
            self.stdinPipe = stdinP
            self.stdoutPipe = stdoutP
            self.stderrPipe = stderrP
            self.readBuffer = Data()
            self.stderrTail = ""
        }

        stdoutP.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            self?.handleStdoutChunk(data)
        }

        stderrP.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            if let text = String(data: data, encoding: .utf8) {
                self?.queue.async {
                    guard let self else { return }
                    self.stderrTail = String((self.stderrTail + text).suffix(2000))
                }
            }
        }

        proc.terminationHandler = { [weak self] terminatedProc in
            self?.handleTermination(status: terminatedProc.terminationStatus)
        }

        try proc.run()

        // ACP initialize handshake
        _ = try await sendRequest(
            method: "initialize",
            params: [
                "protocolVersion": 1,
                "clientCapabilities": [:] as [String: Any],
                "clientInfo": [
                    "name": "AntigravityBar",
                    "version": "1.0.0"
                ]
            ]
        )
    }

    func stop() {
        queue.sync {
            stdoutPipe?.fileHandleForReading.readabilityHandler = nil
            stderrPipe?.fileHandleForReading.readabilityHandler = nil
            if let proc = process, proc.isRunning {
                proc.terminate()
            }
            process = nil
            stdinPipe = nil
            stdoutPipe = nil
            stderrPipe = nil
            let oldPending = pending
            pending.removeAll()
            for (_, cont) in oldPending {
                cont.resume(throwing: ACPError.terminated)
            }
        }
    }

    func listSessions() async throws -> [[String: Any]] {
        let res = try await sendRequest(method: "session/list", params: [:])
        return res["sessions"] as? [[String: Any]] ?? []
    }

    func newSession(cwd: String) async throws -> [String: Any] {
        return try await sendRequest(
            method: "session/new",
            params: [
                "cwd": cwd,
                "mcpServers": [] as [[String: Any]]
            ]
        )
    }

    func loadSession(sessionId: String, cwd: String) async throws -> [String: Any] {
        return try await sendRequest(
            method: "session/load",
            params: [
                "sessionId": sessionId,
                "cwd": cwd,
                "mcpServers": [] as [[String: Any]]
            ]
        )
    }

    func prompt(sessionId: String, contentBlocks: [[String: Any]]) async throws -> [String: Any] {
        return try await sendRequest(
            method: "session/prompt",
            params: [
                "sessionId": sessionId,
                "prompt": contentBlocks
            ]
        )
    }

    func cancel(sessionId: String) {
        sendNotification(
            method: "session/cancel",
            params: ["sessionId": sessionId]
        )
    }

    func setConfigOption(sessionId: String, configId: String, value: String) async throws -> [String: Any] {
        return try await sendRequest(
            method: "session/set_config_option",
            params: [
                "sessionId": sessionId,
                "configId": configId,
                "value": value
            ]
        )
    }

    func setMode(sessionId: String, modeId: String) async throws -> [String: Any] {
        return try await sendRequest(
            method: "session/set_mode",
            params: [
                "sessionId": sessionId,
                "modeId": modeId
            ]
        )
    }

    func respondToPermission(requestId: Int, optionId: String?) {
        let outcome: [String: Any]
        if let optionId {
            outcome = [
                "outcome": "selected",
                "optionId": optionId
            ]
        } else {
            outcome = [
                "outcome": "cancelled"
            ]
        }
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": requestId,
            "result": [
                "outcome": outcome
            ]
        ]
        writeJSON(payload)
    }

    // MARK: - JSON-RPC Transport

    private func sendRequest(method: String, params: [String: Any]) async throws -> [String: Any] {
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard let proc = self.process, proc.isRunning else {
                    continuation.resume(throwing: ACPError.processNotRunning)
                    return
                }
                let id = self.nextId
                self.nextId += 1
                self.pending[id] = continuation

                let payload: [String: Any] = [
                    "jsonrpc": "2.0",
                    "id": id,
                    "method": method,
                    "params": params
                ]
                self.writeJSONLocked(payload)
            }
        }
    }

    private func sendNotification(method: String, params: [String: Any]) {
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "method": method,
            "params": params
        ]
        writeJSON(payload)
    }

    private func writeJSON(_ object: [String: Any]) {
        queue.async {
            self.writeJSONLocked(object)
        }
    }

    private func writeJSONLocked(_ object: [String: Any]) {
        guard let stdinPipe,
              let data = try? JSONSerialization.data(withJSONObject: object, options: []) else {
            return
        }
        var line = data
        line.append(0x0A) // '\n'
        do {
            try stdinPipe.fileHandleForWriting.write(contentsOf: line)
        } catch {
            // Pipe closed
        }
    }

    private func handleStdoutChunk(_ data: Data) {
        queue.async {
            self.readBuffer.append(data)
            while let newlineIdx = self.readBuffer.firstIndex(of: 0x0A) {
                let lineData = self.readBuffer.subdata(in: self.readBuffer.startIndex..<newlineIdx)
                self.readBuffer.removeSubrange(self.readBuffer.startIndex...newlineIdx)
                guard !lineData.isEmpty else { continue }
                self.processJSONLine(lineData)
            }
        }
    }

    private func processJSONLine(_ lineData: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
            return
        }

        // Case 1: Incoming server->client request (has both method and id)
        if let method = obj["method"] as? String, let reqId = obj["id"] as? Int {
            let params = obj["params"] as? [String: Any] ?? [:]
            if method == "session/request_permission" {
                onPermissionRequest?(reqId, params)
            } else {
                // Unknown server request -> reply with method not found
                let errPayload: [String: Any] = [
                    "jsonrpc": "2.0",
                    "id": reqId,
                    "error": [
                        "code": -32601,
                        "message": "Method not supported by AntigravityBar: \(method)"
                    ]
                ]
                writeJSONLocked(errPayload)
            }
            return
        }

        // Case 2: Incoming notification (has method, no id)
        if let method = obj["method"] as? String {
            if method == "session/update",
               let params = obj["params"] as? [String: Any],
               let sessionId = params["sessionId"] as? String,
               let update = params["update"] as? [String: Any] {
                onSessionUpdate?(sessionId, update)
            }
            return
        }

        // Case 3: Response to our request (has id)
        if let id = obj["id"] as? Int, let cont = pending.removeValue(forKey: id) {
            if let errorObj = obj["error"] as? [String: Any] {
                let code = errorObj["code"] as? Int ?? -1
                let msg = errorObj["message"] as? String ?? "未知 RPC 错误"
                cont.resume(throwing: ACPError.rpcError(code: code, message: msg))
            } else if let result = obj["result"] as? [String: Any] {
                cont.resume(returning: result)
            } else {
                cont.resume(returning: [:])
            }
        }
    }

    private func handleTermination(status: Int32) {
        queue.async {
            let oldPending = self.pending
            self.pending.removeAll()
            let tail = self.stderrTail
            for (_, cont) in oldPending {
                cont.resume(throwing: ACPError.terminated)
            }
            self.onProcessTerminated?(status, tail)
        }
    }
}

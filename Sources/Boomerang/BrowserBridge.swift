import AppKit
import Combine
import Network

/// Authenticated loopback bridge. It is off until the user enables Chrome pairing.
@MainActor
final class BrowserBridge: ObservableObject {
    static let shared = BrowserBridge()
    @Published private(set) var enabled = false
    @Published private(set) var status = "Chrome disconnected"
    var onTask: ((String) -> Bool)?
    var onStop: (() -> Void)?
    private var listener: NWListener?
    private var lastPoll = Date.distantPast
    private var pending: [String: Any]?
    private var response: [String: Any]?
    private var jobID: String?
    private var generation = 0
    private var token: String {
        if let value = UserDefaults.standard.string(forKey: "browserPairingToken") { return value }
        let value = UUID().uuidString + UUID().uuidString
        UserDefaults.standard.set(value, forKey: "browserPairingToken")
        return value
    }
    func pair() {
        if !enabled { start() }
        guard enabled else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(token, forType: .string)
        status = "Pairing code copied"
    }
    func start() {
        do {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: 19471)
            let listener = try NWListener(using: parameters)
            self.listener = listener; enabled = true
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    if case .failed(let error) = state { self?.stop(); self?.status = error.localizedDescription }
                }
            }
            listener.start(queue: .main)
            status = "Waiting for Chrome"
        } catch { status = error.localizedDescription }
    }
    func stop() {
        cancelPending(); enabled = false; listener?.cancel(); listener = nil
        lastPoll = .distantPast; status = "Chrome disconnected"
    }
    func cancelPending() { generation += 1; pending = nil; jobID = nil; response = nil }
    func run(_ call: ToolCall) async throws -> [String: Any] {
        guard enabled, Date().timeIntervalSince(lastPoll) < 5 else { throw ActionError("Open the Boomerang Chrome side panel, pair it, and enable control for this tab first.") }
        guard jobID == nil else { throw ActionError("Another browser action is running.") }
        let id = UUID().uuidString, epoch = generation
        jobID = id; response = nil
        pending = ["id":id,"name":call.name,"args":call.args]
        defer { if jobID == id { pending = nil; response = nil; jobID = nil } }
        for _ in 0..<200 {
            try Task.checkCancellation()
            guard generation == epoch else { throw CancellationError() }
            if let response { return response }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw ActionError("Chrome did not respond within 20 seconds. Check the side panel and tab permission.")
    }
    private func accept(_ connection: NWConnection) {
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline:.now()+5) { connection.cancel() }
        receive(connection, buffer: Data())
    }
    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength:1, maximumLength:65536) { [weak self] data, _, complete, error in
            MainActor.assumeIsolated {
                guard let self else { connection.cancel(); return }
                var buffer = buffer; if let data { buffer.append(data) }
                guard buffer.count <= 262144 else { connection.cancel(); return }
                if let split = buffer.range(of:Data("\r\n\r\n".utf8)) {
                    let header = String(decoding:buffer[..<split.lowerBound],as:UTF8.self)
                    let lines = header.components(separatedBy:"\r\n")
                    let first = (lines.first ?? "").components(separatedBy:" ")
                    var headers: [String:String] = [:]
                    for line in lines.dropFirst() {
                        guard let colon = line.firstIndex(of:":") else { continue }
                        let key = line[..<colon].lowercased()
                        guard headers[key] == nil else { connection.cancel(); return }
                        headers[key] = line[line.index(after:colon)...].trimmingCharacters(in:.whitespaces)
                    }
                    guard headers["host"] == "127.0.0.1:19471", headers["transfer-encoding"] == nil,
                          let length = Int(headers["content-length"] ?? "0"), (0...131072).contains(length), first.count >= 2 else { connection.cancel(); return }
                    if buffer.count - split.upperBound >= length {
                        let body = Data(buffer[split.upperBound..<(split.upperBound+length)])
                        self.route(connection,method:first[0],path:first[1],headers:headers,body:body); return
                    }
                }
                if error != nil || complete { connection.cancel() } else { self.receive(connection,buffer:buffer) }
            }
        }
    }
    private func route(_ connection: NWConnection, method:String, path:String, headers:[String:String], body:Data) {
        let origin = headers["origin"] ?? ""
        guard origin.isEmpty || origin.hasPrefix("chrome-extension://") else { reply(connection,code:403,object:["error":"Origin not allowed"]); return }
        if method == "OPTIONS" {
            reply(connection,code:204,object:[:],origin:origin); return
        }
        guard headers["authorization"] == "Bearer " + token else { reply(connection,code:401,object:["error":"Pairing code is missing or incorrect"],origin:origin); return }
        let object = (try? JSONSerialization.jsonObject(with:body)) as? [String:Any] ?? [:]
        if method == "GET", path == "/ping" {
            reply(connection,object:["ok":true],origin:origin)
        } else if method == "GET", path == "/poll" {
            lastPoll = Date(); status = "Chrome connected"
            let job = pending; pending = nil
            reply(connection,object:job.map { ["job":$0] } ?? [:],origin:origin)
        } else if method == "POST", path == "/result" {
            guard let id = object["id"] as? String, id == jobID else { reply(connection,code:409,object:["error":"Action cancelled or expired"],origin:origin); return }
            response = object["result"] as? [String:Any] ?? ["error":"Invalid browser result"]
            reply(connection,object:["ok":true],origin:origin)
        } else if method == "POST", path == "/task", let text = object["text"] as? String, !text.isEmpty, text.count <= 8000 {
            let accepted = onTask?(text) ?? false
            reply(connection,code:accepted ? 200 : 409,object:accepted ? ["ok":true] : ["error":"Connect Boomerang on your Mac first"],origin:origin)
        } else if method == "POST", path == "/stop" {
            cancelPending(); onStop?(); lastPoll = .distantPast; status = "Chrome paused"
            reply(connection,object:["ok":true],origin:origin)
        } else { reply(connection,code:404,object:["error":"Unknown request"],origin:origin) }
    }
    private func reply(_ connection:NWConnection, code:Int = 200, object:[String:Any], origin:String = "") {
        let data = (try? JSONSerialization.data(withJSONObject:object)) ?? Data()
        var header = "HTTP/1.1 \(code) Response\r\nContent-Type: application/json\r\nContent-Length: \(data.count)\r\nConnection: close\r\nCache-Control: no-store\r\n"
        if origin.hasPrefix("chrome-extension://"), !origin.contains("\r"), !origin.contains("\n") {
            header += "Access-Control-Allow-Origin: \(origin)\r\nAccess-Control-Allow-Headers: Authorization, Content-Type\r\nAccess-Control-Allow-Methods: GET, POST, OPTIONS\r\n"
        }
        connection.send(content:Data((header+"\r\n").utf8)+data,completion:.contentProcessed { _ in connection.cancel() })
    }
}

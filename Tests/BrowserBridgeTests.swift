import Foundation
import Testing
@testable import Boomerang

@MainActor @Suite(.serialized) struct BrowserBridgeTests {
    @Test func authenticatesAndCompletesBrowserAction() async throws {
        let defaults = UserDefaults.standard
        let saved = defaults.string(forKey:"browserPairingToken")
        let token = UUID().uuidString
        defaults.set(token,forKey:"browserPairingToken")
        let bridge = BrowserBridge.shared
        bridge.start()
        defer {
            bridge.stop()
            if let saved { defaults.set(saved,forKey:"browserPairingToken") } else { defaults.removeObject(forKey:"browserPairingToken") }
        }
        try await Task.sleep(nanoseconds:200_000_000)
        func request(_ path:String, key:String? = nil, body:[String:Any]? = nil) async throws -> (Int,[String:Any]) {
            var request = URLRequest(url:URL(string:"http://127.0.0.1:19471"+path)!)
            if let key { request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization") }
            if let body { request.httpMethod = "POST"; request.httpBody = try JSONSerialization.data(withJSONObject:body); request.setValue("application/json",forHTTPHeaderField:"Content-Type") }
            let (data,response) = try await URLSession.shared.data(for:request)
            return ((response as! HTTPURLResponse).statusCode,(try JSONSerialization.jsonObject(with:data)) as! [String:Any])
        }
        let unauthorized = try await request("/poll")
        #expect(unauthorized.0 == 401)
        let ping = try await request("/ping",key:token)
        #expect(ping.0 == 200)
        _ = try await request("/poll",key:token)
        let action = Task { try await bridge.run(ToolCall(id:"test",name:"browser_read",args:[:])) }
        try await Task.sleep(nanoseconds:100_000_000)
        let poll = try await request("/poll",key:token)
        let job = try #require(poll.1["job"] as? [String:Any])
        #expect(job["name"] as? String == "browser_read")
        let id = try #require(job["id"] as? String)
        let completion = try await request("/result",key:token,body:["id":id,"result":["title":"Local fixture"]])
        #expect(completion.0 == 200)
        let result = try await action.value
        #expect(result["title"] as? String == "Local fixture")
        let stale = try await request("/result",key:token,body:["id":"expired","result":[:]])
        #expect(stale.0 == 409)
        _ = try await request("/stop",key:token,body:[:])
        #expect(bridge.status == "Chrome paused")
    }
}

import AppKit

/// Exercises the production setup with a synthetic image. Never starts the app delegate,
/// microphone, screen capture or computer controls. Generation requires an explicit flag.
@MainActor
enum ConnectionCheck {
    static func run() {
        let testReply = CommandLine.arguments.contains("--test-reply")
        let interactive = CommandLine.arguments.contains("--unlock")
        Task {
            await Settings.restoreKey(interactive: interactive)
            guard let key = Settings.apiKey else {
                print(Settings.keyLocked ? "Keychain authorization required." : "No key saved.")
                exit(2)
            }
            if AssistantModel.selected() == AssistantModel.economy && !testReply {
                if let error = await LiveClient.checkKey(key) { print(error); exit(1) }
                print("Economy model available. No image or response requested.")
                exit(0)
            }
            check(key: key, testReply: testReply)
        }
        RunLoop.main.run()
    }

    private static func check(key: String, testReply: Bool) {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let pixels = bitmap.bitmapData else { exit(3) }
        memset(pixels, 128, bitmap.bytesPerRow * bitmap.pixelsHigh)
        guard let jpeg = bitmap.representation(using: .jpeg, properties: [:]) else { exit(3) }
        let model = AssistantModel.selected()
        let client = AssistantModel.makeClient(model: model)
        var sentImage = false
        var requested = false
        var reply = ""
        func finish(_ message: String, _ status: Int32) -> Never {
            client.close()
            print(message)
            exit(status)
        }
        client.onEvent = { event in
            switch event {
            case .ready:
                guard !sentImage else { return }
                sentImage = true
                print("Session configured.")
                client.sendFrame(jpeg)
                if model == AssistantModel.economy && testReply {
                    requested = true
                    client.sendText("Reply with exactly OK. Do not use any tools.", testOnly: true)
                }
            case .outputText(let text):
                reply += text
            case .turnComplete:
                guard requested, !reply.isEmpty else { finish("Missing text response.", 1) }
                let isOK = reply.trimmingCharacters(in: .whitespacesAndNewlines) == "OK"
                finish(isOK ? "Received text reply OK." : "Received a different text reply.", isOK ? 0 : 1)
            case .toolCalls:
                finish("Unexpected tool request. No tool was run.", 1)
            case .closed(let error):
                finish("Connection failed (\(error.kind.rawValue)). " + error.message, 1)
            default: break
            }
        }
        (client as? LiveClient)?.onItemAccepted = { id in
            guard id.hasPrefix("img_"), !requested else { return }
            guard testReply else { finish("Synthetic image accepted.", 0) }
            requested = true
            print("Synthetic image accepted. Requesting one text response.")
            client.sendText("Reply with exactly OK. Do not use any tools.", testOnly: true)
        }
        client.connect(apiKey: key, tools: Toolbox.declarations, resumeHandle: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 35) { finish("Timed out waiting for OpenAI.", 3) }
    }
}

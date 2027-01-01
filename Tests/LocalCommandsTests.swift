import Testing
@testable import Boomerang

@Suite struct LocalCommandsTests {
    @Test func latestStableTranscriptWinsOnce() {
        var turn = LocalCommandTurn()
        #expect(turn.receive("  Open  ", final: false) == [.began, .partial("Open")])
        let old = turn.revision
        #expect(turn.receive("Open Calendar", final: false) == [.partial("Open Calendar")])
        #expect(turn.pause(after: old).isEmpty)
        let current = turn.revision
        #expect(turn.receive("Open Calendar", final: false).isEmpty)
        #expect(turn.revision == current)
        #expect(turn.pause(after: current) == [.ended("Open Calendar")])
        #expect(turn.receive("Open Calendar.", final: true).isEmpty)
        #expect(turn.pause(after: current).isEmpty)
    }

    @Test func hardwareFinalCanPrecedeTimerOrPartials() {
        var turn = LocalCommandTurn()
        #expect(turn.receive("Search", final: false) == [.began, .partial("Search")])
        let revision = turn.revision
        #expect(turn.receive("Search notes", final: true) == [.partial("Search notes"), .ended("Search notes")])
        #expect(turn.pause(after: revision).isEmpty)
        var next = LocalCommandTurn()
        #expect(next.receive("Search notes", final: true) == [.began, .partial("Search notes"), .ended("Search notes")])
    }

    @Test func noiseAndRetractedHypothesesCannotLaunchActions() {
        var turn = LocalCommandTurn()
        #expect(turn.receive("…", final: false).isEmpty)
        #expect(turn.receive("  ", final: false).isEmpty)
        #expect(turn.receive("हैलो", final: false) == [.began, .partial("हैलो")])
        let old = turn.revision
        #expect(turn.receive("", final: false).isEmpty)
        #expect(turn.pause(after: old).isEmpty)
        #expect(turn.receive("", final: true) == [.ended(nil)])
    }

    @Test func stoppingDropsLateSpeech() {
        var turn = LocalCommandTurn()
        _ = turn.receive("Move", final: false)
        let pending = turn.revision
        turn.cancel()
        #expect(turn.pause(after: pending).isEmpty)
        #expect(turn.receive("Move left", final: true).isEmpty)
    }

    @MainActor @Test func speechRequestsAlwaysStayOnDevice() {
        let request = LocalCommands.makeRequest()
        #expect(request.requiresOnDeviceRecognition)
        #expect(request.shouldReportPartialResults)
    }
}

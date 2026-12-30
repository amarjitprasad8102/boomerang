import Testing
@testable import Boomerang

@Suite struct FunctionShortcutsTests {
    @Test func bareFnTogglesOnRelease() {
        var state = FunctionKeyState()
        #expect(state.flags(fn:true,control:false,other:false) == nil)
        #expect(state.flags(fn:false,control:false,other:false) == .dictation)
        #expect(state.flags(fn:false,control:false,other:false) == nil)
    }
    @Test func controlFnStartsOnceAndNeverDictatesOnRelease() {
        var state = FunctionKeyState()
        #expect(state.flags(fn:true,control:true,other:false) == .assistant)
        #expect(state.flags(fn:true,control:true,other:false) == nil)
        #expect(state.flags(fn:true,control:false,other:false) == nil)
        #expect(state.flags(fn:false,control:false,other:false) == nil)
    }
    @Test func controlCanBePressedAfterFn() {
        var state = FunctionKeyState()
        #expect(state.flags(fn:true,control:false,other:false) == nil)
        #expect(state.flags(fn:true,control:true,other:false) == .assistant)
        #expect(state.flags(fn:false,control:true,other:false) == nil)
    }
    @Test func fnWithAnotherKeyDoesNotStartDictation() {
        var state = FunctionKeyState()
        _ = state.flags(fn:true,control:false,other:false)
        state.usedWithKey()
        #expect(state.flags(fn:false,control:false,other:false) == nil)
    }
    @Test func doubleEscapeStopsButRepeatAndLongGapsDoNot() {
        var state = FunctionKeyState()
        #expect(state.escape(at:1,repeated:false) == nil)
        #expect(state.escape(at:1.1,repeated:true) == nil)
        #expect(state.escape(at:1.5,repeated:false) == .stop)
        #expect(state.escape(at:1.6,repeated:false) == nil)
        #expect(state.escape(at:3,repeated:false) == nil)
        #expect(state.escape(at:3.7,repeated:false) == .stop)
    }
}

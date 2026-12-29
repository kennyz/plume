import XCTest
@testable import Plume

final class PlumeTests:XCTestCase {
    func testEndpoint() throws {
        for url in ["https://example.com","https://example.com/v1/","https://example.com/v1/chat/completions"] {
            XCTAssertEqual(try Provider(address:url).endpoint().absoluteString,"https://example.com/v1/chat/completions")
        }
        XCTAssertEqual(try Provider(address:"https://example.com/api/other/v2/").endpoint().path,"/api/other/v2/chat/completions")
        for bad in ["http://example.com","https://user:secret@example.com","https://example.com?key=secret","file:///tmp/x"] {
            XCTAssertThrowsError(try Provider(address:bad).endpoint())
        }
    }
    func testRequest() throws {
        let req = try Service.request("hello",provider:Provider(model:"demo",key:"test-key"))
        XCTAssertEqual(req.value(forHTTPHeaderField:"Authorization"),"Bearer test-key")
        let body = try JSONSerialization.jsonObject(with:req.httpBody!) as! [String:Any]
        XCTAssertEqual(body["model"] as? String,"demo")
        XCTAssertEqual((body["messages"] as? [[String:String]])?.last?["content"],"hello")
        XCTAssertNil(try Service.request("hello",provider:Provider()).value(forHTTPHeaderField:"Authorization"))
    }
    func testStrictMixedLanguageResponse() throws {
        let value = try Suggestion.parse(#"{"english":"Add a button.","kind":"ok"}"#,translating:false,original:"add a buttons")
        XCTAssertEqual(value.english,"Add a button.")
        XCTAssertThrowsError(try Suggestion.parse(#"{"english":"Please 推迟 it."}"#,translating:true,original:"please 推迟 it"))
    }
    func testParser() throws {
        let s = try Suggestion.parse("<think>test</think>\n```json\n{\"english\":\"Hi\"}\n```",translating:true,original:"你好")
        XCTAssertEqual(s.english,"Hi")
        XCTAssertThrowsError(try Suggestion.parse("not json",translating:false,original:"ok"))
        XCTAssertThrowsError(try Suggestion.parse("{\"english\":\"你好\"}",translating:true,original:"你好"))
    }
}

@MainActor final class ComposerTests: XCTestCase {
    private func makeComposer() -> Composer {
        let state = Composer()
        state.provider = Provider()
        state.board = NSPasteboard.withUniqueName()
        state.process = { input,_ in
            Suggestion(english:input.containsHan ? "Hello" : "Corrected",chinese:"修改",reason:"reason",kind:"fix")
        }
        return state
    }
    func testManualOnlyAndSingleRequest() async throws {
        let c = makeComposer()
        defer { c.board.releaseGlobally() }
        var requests: [String] = []
        c.process = { input,_ in
            requests.append(input)
            try await Task.sleep(nanoseconds:40_000_000)
            return Suggestion(english:"I need to postpone the meeting.",chinese:"",reason:"推迟 → postpone",kind:"translate")
        }
        c.edit("I need to")
        c.edit("I need to 推迟 the meeting.")
        try await Task.sleep(nanoseconds:550_000_000)
        XCTAssertTrue(requests.isEmpty)
        c.tab(); c.tab()
        try await Task.sleep(nanoseconds:90_000_000)
        XCTAssertTrue(c.expanded)
        XCTAssertEqual(c.output,"I need to 推迟 the meeting.")
        c.tab(); c.tab()
        XCTAssertEqual(c.output,"I need to postpone the meeting.")
        c.undo(); c.ignore(); c.tab(); c.tab()
        c.edit("I need to reschedule.")
        await Task.yield()
        XCTAssertEqual(c.phase,.idle)
        XCTAssertEqual(requests,["I need to 推迟 the meeting."])
    }
    func testNoRequestAfterClosingOrIME() async throws {
        let c = makeComposer()
        defer { c.board.releaseGlobally() }
        c.edit("汉",composing:true); c.tab()
        XCTAssertEqual(c.phase,.idle)
        c.edit("汉字")
        c.tab(); c.stop()
        await Task.yield()
        XCTAssertEqual(c.phase,.idle)
        XCTAssertNil(c.result)
        XCTAssertEqual(c.output,"汉字")
    }
    func testUnchangedEnglishIsNotResent() async throws {
        let c = makeComposer()
        defer { c.board.releaseGlobally() }
        var count = 0
        c.process = { input,_ in
            count += 1
            return Suggestion(english:input,chinese:"谢谢",reason:"",kind:"ok")
        }
        c.edit("Thanks!"); c.tab()
        try await Task.sleep(nanoseconds:50_000_000)
        c.tab(); c.tab()
        XCTAssertEqual(c.phase,.ready)
        XCTAssertFalse(c.offering)
        XCTAssertEqual(count,1)
    }
    func testCopyAndUndo() async throws {
        let c = makeComposer()
        defer { c.board.releaseGlobally() }
        c.edit("draft"); c.tab()
        try await Task.sleep(nanoseconds:50_000_000)
        XCTAssertEqual(c.output,"draft")
        c.accept(); XCTAssertEqual(c.output,"Corrected")
        c.undo(); XCTAssertEqual(c.output,"draft")
        c.accept(); c.copy()
        XCTAssertEqual(c.board.string(forType:.string),"Corrected")
        XCTAssertTrue(c.text.isEmpty)
    }
    func testTranslation() async throws {
        let c = makeComposer()
        defer { c.board.releaseGlobally() }
        c.edit("你好"); c.tab()
        XCTAssertEqual(c.output,"你好")
        try await Task.sleep(nanoseconds:50_000_000)
        XCTAssertEqual(c.output,"你好")
        XCTAssertTrue(c.offering)
        c.ignore()
        XCTAssertEqual(c.output,"你好")
        c.undo()
        c.tab()
        c.copy()
        XCTAssertEqual(c.board.string(forType:.string),"Hello")
    }
    func testNoStaleResult() async throws {
        let c = makeComposer()
        defer { c.board.releaseGlobally() }
        c.process = { value,_ in
            if value == "old" { try? await Task.sleep(nanoseconds:900_000_000) }
            return Suggestion(english:value,chinese:"",reason:"",kind:"ok")
        }
        c.edit("old"); c.tab()
        await Task.yield()
        c.edit("new"); c.tab()
        try await Task.sleep(nanoseconds:70_000_000)
        XCTAssertEqual(c.result?.english,"new")
        c.edit("拼音",composing:true)
        XCTAssertEqual(c.phase,.idle)
        XCTAssertNil(c.result)
    }
    func testFailedTranslation() async throws {
        let c = makeComposer()
        defer { c.board.releaseGlobally() }
        c.process = { _,_ in throw Problem("offline") }
        c.edit("你好"); c.tab()
        try await Task.sleep(nanoseconds:50_000_000)
        XCTAssertEqual(c.output,"你好")
        c.copy()
        XCTAssertEqual(c.board.string(forType:.string),"你好")
    }
}

@MainActor final class IntegrationTests: XCTestCase {
    func testProviderChangeKeepsTextAndDiscardsResult() async throws {
        let c = Composer()
        c.provider = Provider()
        c.edit("我的草稿")
        c.changeProvider(Provider(address:"https://example.com/v1"))
        XCTAssertEqual(c.text,"我的草稿")
        XCTAssertEqual(c.output,"我的草稿")
        XCTAssertNil(c.result)
        XCTAssertEqual(c.phase,.idle)
    }
    func testGlobalShortcutRegistrationAndLocalFallback() throws {
        let hotKey = HotKey()
        try hotKey.register(Shortcut.presets[5])
        defer { hotKey.clear() }
        let key = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[.option,.control],timestamp:0,windowNumber:0,context:nil,characters:"e",charactersIgnoringModifiers:"e",isARepeat:false,keyCode:14)!
        XCTAssertTrue(hotKey.matches(key))
        let plain = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,characters:"e",charactersIgnoringModifiers:"e",isARepeat:false,keyCode:14)!
        XCTAssertFalse(hotKey.matches(plain))
    }
    func testEditorKeyboardAndPasteboard() async throws {
        let c = Composer()
        c.board = NSPasteboard.withUniqueName()
        defer { c.board.releaseGlobally() }
        c.provider = Provider()
        let editor = ComposerTextView(frame:NSRect(x:0,y:0,width:480,height:28))
        c.editor = editor; editor.state = c
        c.process = { _,_ in Suggestion(english:"I am ready.",chinese:"我准备好了。",reason:"",kind:"fix") }
        editor.replace("I is ready.")
        c.edit(editor.string)
        func key(_ code: UInt16, _ symbol:String) -> NSEvent {
            NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,characters:symbol,charactersIgnoringModifiers:symbol,isARepeat:false,keyCode:code)!
        }
        editor.keyDown(with:key(48,"\t"))
        XCTAssertEqual(c.phase,.waiting)
        try await Task.sleep(nanoseconds:50_000_000)
        XCTAssertEqual(editor.string,"I is ready.")
        editor.keyDown(with:key(48,"\t"))
        XCTAssertEqual(editor.string,"I am ready.")
        editor.keyDown(with:key(36,"\r"))
        XCTAssertEqual(c.board.string(forType:.string),"I am ready.")
        XCTAssertEqual(editor.string,"")
    }
}

@MainActor final class ShortcutTests: XCTestCase {
    func testPresetMigrationAndPersistence() throws {
        let name = "local.plume.test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName:name))
        defer { store.removePersistentDomain(forName:name) }
        XCTAssertEqual(Shortcut.read(from:store),.standard)
        for i in Shortcut.presets.indices {
            store.set(i,forKey:"shortcut")
            XCTAssertEqual(Shortcut.read(from:store),Shortcut.presets[i])
        }
        let key = Shortcut.from(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[.command,.option,.shift],timestamp:0,windowNumber:0,context:nil,characters:"p",charactersIgnoringModifiers:"p",isARepeat:false,keyCode:35)!)
        try key.validate()
        key.store(in:store)
        XCTAssertEqual(Shortcut.read(from:UserDefaults(suiteName:name)!),key)
        XCTAssertFalse(key.label.contains("?"))
        Shortcut.standard.store(in:store)
        XCTAssertEqual(Shortcut.read(from:store),.standard)
    }
    func testRecordingValidationAndCancel() {
        let recorder = ShortcutRecorder()
        var result: Shortcut?
        recorder.begin { result = $0 }
        defer { recorder.stop() }
        recorder.receive(Shortcut(code:0,mask:0))
        XCTAssertTrue(recorder.recording)
        XCTAssertFalse(recorder.warning.isEmpty)
        recorder.stop()
        recorder.receive(.standard)
        XCTAssertNil(result)
        recorder.begin { result = $0 }
        recorder.receive(Shortcut(code:100,mask:0))
        XCTAssertFalse(recorder.recording)
        XCTAssertEqual(result?.label,"F8")
    }
    func testFailedRegistrationKeepsOriginal() throws {
        let a = HotKey(), b = HotKey()
        defer { a.clear(); b.clear() }
        let one = Shortcut(code:35,mask:Shortcut.presets[5].mask)
        let two = Shortcut(code:46,mask:Shortcut.presets[5].mask)
        try a.register(one)
        try b.register(two)
        XCTAssertThrowsError(try a.register(two))
        XCTAssertEqual(a.current,one)
        b.clear()
        try a.register(two)
        XCTAssertEqual(a.current,two)
        XCTAssertNoThrow(try b.register(one))
    }
}

@MainActor private final class NativeFieldFixture: InsertionTarget {
    let view = NSTextView(frame:NSRect(x:0,y:0,width:400,height:120))
    var focused = true
    var allowsMove = true
    var writes = 0
    init(_ value: String,_ position: Int,_ length: Int = 0) {
        view.string = value
        view.setSelectedRange(NSRange(location:position,length:length))
    }
    func currentSelection() -> Selection? {
        guard focused else { return nil }
        let r = view.selectedRange()
        return Selection(start:r.location,length:r.length)
    }
    func moveCaret(to location: Int) -> Bool {
        guard allowsMove else { return false }
        view.setSelectedRange(NSRange(location:location,length:0))
        return true
    }
    func insertAtCaret(_ text: String, at position: Int, clipboardValid: () -> Bool) -> Bool {
        guard currentSelection() == Selection(start:position,length:0), clipboardValid() else { return false }
        writes += 1
        view.insertText(text,replacementRange:view.selectedRange())
        return true
    }
}

@MainActor final class DesktopTests: XCTestCase {
    func testEnterKeepsBothSidesAndClipboard() throws {
        let target = NativeFieldFixture("前🌙后",3)
        let destination = Insertion(target:target,original:try XCTUnwrap(target.currentSelection()))
        let c = Composer()
        c.board = NSPasteboard.withUniqueName()
        defer { c.board.releaseGlobally() }
        c.canInsert = true
        c.copied = { value,stamp in
            XCTAssertTrue(destination.commit(value,copiedAt:stamp,clipboard:c.board))
        }
        c.edit("Hello\nworld")
        XCTAssertEqual(c.copyLabel,"插入并复制")
        c.copy(); c.copy()
        XCTAssertEqual(target.view.string,"前🌙Hello\nworld后")
        XCTAssertEqual(c.board.string(forType:.string),"Hello\nworld")
        XCTAssertEqual(target.writes,1)
        c.copied = { _,_ in }
    }
    func testSelectionIsPreserved() throws {
        let target = NativeFieldFixture("abc def",0,3)
        let action = Insertion(target:target,original:try XCTUnwrap(target.currentSelection()))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("123",forType:.string)
        XCTAssertTrue(action.commit("123",copiedAt:board.changeCount,clipboard:board))
        XCTAssertEqual(target.view.string,"abc123 def")
    }
    func testFocusRangeAndClipboardGuards() throws {
        let target = NativeFieldFixture("Before",2,2)
        let action = Insertion(target:target,original:try XCTUnwrap(target.currentSelection()))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("test",forType:.string)
        let stamp = board.changeCount
        target.focused = false
        XCTAssertFalse(action.commit("test",copiedAt:stamp,clipboard:board))
        target.focused = true; target.allowsMove = false
        XCTAssertFalse(action.commit("test",copiedAt:stamp,clipboard:board))
        target.allowsMove = true; target.view.setSelectedRange(NSRange(location:1,length:0))
        XCTAssertFalse(action.commit("test",copiedAt:stamp,clipboard:board))
        target.view.setSelectedRange(NSRange(location:2,length:2))
        board.clearContents()
        XCTAssertFalse(action.commit("test",copiedAt:stamp,clipboard:board))
        XCTAssertEqual(target.view.string,"Before")
        XCTAssertEqual(target.writes,0)
        XCTAssertNil(Selection(start:Int.max,length:1).end)
    }
    func testPlacementOnLeftAndAbovePrimaryScreen() {
        let frame = CGRect(x:-1600,y:900,width:1600,height:1000)
        let cursor = PanelGeometry.appKitRect(.init(x:-600,y:-800,width:0,height:20),primaryTop:900)
        XCTAssertEqual(cursor.minY,1680)
        let below = PanelGeometry.placed(near:cursor,visible:frame,height:230)
        XCTAssertEqual(below.maxY,cursor.minY-8)
        XCTAssertTrue(frame.contains(below))
        let bottom = CGRect(x:-6,y:905,width:2,height:20)
        let above = PanelGeometry.placed(near:bottom,visible:frame,height:450)
        XCTAssertEqual(above.minY,bottom.maxY+8)
        XCTAssertTrue(frame.contains(above))
        let edge = PanelGeometry.placed(near:CGRect(x:-1599,y:1200,width:1,height:16),visible:frame,height:600)
        XCTAssertTrue(frame.contains(edge))
    }
    func testRoundMaskAndInputChoice() {
        let mask = PanelGeometry.mask()
        XCTAssertEqual(mask.capInsets.left,19)
        XCTAssertEqual(mask.capInsets.bottom,19)
        XCTAssertEqual(mask.resizingMode,.stretch)
        let us = "com.apple.keylayout.US", abc = "com.apple.keylayout.ABC"
        XCTAssertEqual(EnglishInput.preferredIDs([us,abc],current:"Pinyin"),abc)
        XCTAssertEqual(EnglishInput.preferredIDs([us,abc],current:us),us)
        XCTAssertNil(EnglishInput.preferredIDs([],current:nil))
    }
}

final class PositionRegressionTests: XCTestCase {
    func testAppKitCaretOneLineTooHigh() {
        let caret = CGRect(x:170.96,y:895,width:0,height:22)
        let glyph = CGRect(x:170.96,y:917,width:11.74,height:22)
        let result = PanelGeometry.verifiedCaret(caret,glyph:glyph,field:nil)
        XCTAssertEqual(result.minY,917)
        XCTAssertEqual(result.minX,caret.minX)
        XCTAssertEqual(PanelGeometry.verifiedCaret(result,glyph:glyph,field:nil),result)
    }
    func testBlankAndEndOfLine() {
        let caret = CGRect(x:253,y:895,width:0,height:22)
        let field = CGRect(x:64,y:905,width:852,height:46)
        let previous = CGRect(x:241,y:917,width:12,height:22)
        XCTAssertEqual(PanelGeometry.verifiedCaret(caret,glyph:nil,field:field).minY,917)
        XCTAssertEqual(PanelGeometry.verifiedCaret(caret,glyph:previous,field:nil).minY,917)
        XCTAssertEqual(PanelGeometry.verifiedCaret(caret,glyph:nil,field:nil),caret)
    }
    func testUnrelatedGlyphAndAccurateEmptyCaretStayPut() {
        let caret = CGRect(x:100,y:200,width:0,height:22)
        let far = CGRect(x:420,y:222,width:12,height:22)
        XCTAssertEqual(PanelGeometry.verifiedCaret(caret,glyph:far,field:nil),caret)
        XCTAssertEqual(PanelGeometry.verifiedCaret(caret,glyph:nil,field:CGRect(x:50,y:180,width:800,height:64)),caret)
    }
}

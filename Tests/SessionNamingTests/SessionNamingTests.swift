// メモ名の抽出とセッションファイル名生成のテスト。
import XCTest
@testable import SessionNaming

final class NoteTitleTests: XCTestCase {
    func testExtractsTitleFromOptionsButtonTitle() {
        XCTAssertEqual(NoteTitle.extract(fromOptionsButtonTitle: "松村 章弘 のメモ のその他のオプション"), "松村 章弘 のメモ")
    }

    func testExtractsRenamedTitle() {
        XCTAssertEqual(NoteTitle.extract(fromOptionsButtonTitle: "定例MTG のその他のオプション"), "定例MTG")
    }

    func testReturnsNilWhenSuffixMissing() {
        XCTAssertNil(NoteTitle.extract(fromOptionsButtonTitle: "文字起こし設定"))
    }

    func testReturnsNilWhenTitleIsBlank() {
        XCTAssertNil(NoteTitle.extract(fromOptionsButtonTitle: " のその他のオプション"))
    }
}

final class SessionFileNameTests: XCTestCase {
    private let tz = TimeZone(identifier: "Asia/Tokyo")!
    // 2026-07-02 11:31:05 JST
    private let start = Date(timeIntervalSince1970: 1_782_959_465)

    func testWithoutTitleKeepsLegacyName() {
        XCTAssertEqual(SessionFileName.make(start: start, title: nil, timeZone: tz),
                       "2026-07-02T113105-transcript.jsonl")
    }

    func testIncludesTitle() {
        XCTAssertEqual(SessionFileName.make(start: start, title: "定例MTG", timeZone: tz),
                       "2026-07-02T113105-定例MTG-transcript.jsonl")
    }

    func testReplacesPathUnsafeCharacters() {
        XCTAssertEqual(SessionFileName.make(start: start, title: "A/B:C\nD", timeZone: tz),
                       "2026-07-02T113105-A_B_C_D-transcript.jsonl")
    }

    func testBlankTitleFallsBackToLegacyName() {
        XCTAssertEqual(SessionFileName.make(start: start, title: "   ", timeZone: tz),
                       "2026-07-02T113105-transcript.jsonl")
    }

    func testTruncatesLongTitle() {
        let name = SessionFileName.make(start: start, title: String(repeating: "あ", count: 300), timeZone: tz)
        XCTAssertEqual(name, "2026-07-02T113105-\(String(repeating: "あ", count: SessionFileName.maxTitleLength))-transcript.jsonl")
        XCTAssertLessThanOrEqual(name.utf8.count, 255)
    }
}

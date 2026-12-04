// セッション単位（自分用メモパネルの検出〜closed）で1ファイルへ cue を JSONL 追記するライタ。
import CaptionDiffer
import Foundation
import SessionNaming

final class JsonlWriter {
    private let outputDir: URL
    private var fileHandle: FileHandle?
    private var sessionStart: Date?
    private var currentTitle: String?

    /// 現在オープン中のセッションファイルパス（未オープン時は nil）。crash.log 用。
    private(set) var currentPath: String?

    init(outputDir: URL) {
        self.outputDir = outputDir
    }

    var isSessionOpen: Bool { fileHandle != nil }

    /// 新規セッションファイルを作成してオープンする。ファイル名はセッション開始時刻とメモ名ベース。
    func startSession(now: Date = Date(), title: String? = nil) {
        guard fileHandle == nil else { return }

        let name = SessionFileName.make(start: now, title: title)
        let fileURL = outputDir.appendingPathComponent(name)

        guard FileManager.default.createFile(atPath: fileURL.path, contents: nil) else {
            SafeIO.logErr("ファイル作成に失敗しました: \(fileURL.path)\n")
            return
        }
        guard let handle = FileHandle(forWritingAtPath: fileURL.path) else {
            SafeIO.logErr("ファイルオープンに失敗しました: \(fileURL.path)\n")
            return
        }
        fileHandle = handle
        sessionStart = now
        currentTitle = title
        currentPath = fileURL.path
        SafeIO.logErr("セッション開始: \(fileURL.path)\n")
    }

    /// メモ名が変わっていればセッションファイルをリネームする。
    /// オープン中の FD はリネーム後も同じファイルを指すので、追記はそのまま継続できる。
    /// nil（名前の編集中などで取得できない）は直前の名前を維持する。
    func updateTitle(_ title: String?) {
        guard let title, title != currentTitle,
              fileHandle != nil, let start = sessionStart, let oldPath = currentPath else { return }

        let newURL = outputDir.appendingPathComponent(SessionFileName.make(start: start, title: title))
        // 前回と同じファイル名に落ちる（サニタイズ後に一致する等）ならリネーム不要。
        guard newURL.path != oldPath else {
            currentTitle = title
            return
        }
        do {
            try FileManager.default.moveItem(atPath: oldPath, toPath: newURL.path)
            currentTitle = title
            currentPath = newURL.path
            SafeIO.logErr("メモ名変更に伴いリネーム: \(newURL.path)\n")
        } catch {
            // 同名ファイルが既にある等。ログが毎ポーリング出続けないよう、この名前は処理済みにする。
            currentTitle = title
            SafeIO.logErr("リネームに失敗しました（\(newURL.path)）: \(error.localizedDescription)\n")
        }
    }

    /// cue を1行 JSON として追記する。セッション未オープンなら何もしない。
    func append(cue: Cue) {
        guard let handle = fileHandle else {
            SafeIO.logErr("警告: セッション未オープンのため cue を破棄しました\n")
            return
        }
        let obj: [String: Any] = [
            "speaker": cue.speaker,
            "text": cue.text,
            "start": cue.start,
            "end": cue.end,
            "seq": cue.seq,
            "revision": cue.revision,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              var line = String(data: data, encoding: .utf8) else { return }
        line += "\n"
        if !SafeIO.write(handle, Data(line.utf8)) {
            // ディスクフル / FD クローズ等で追記に失敗。無限に失敗ログを出さないよう停止する。
            teardown(log: "追記失敗（ディスクフル/FDクローズの可能性）: seq=\(cue.seq)\n")
        }
    }

    /// セッションファイルを閉じる。二重クローズは無視する。
    func closeSession() {
        teardown(log: "セッション終了\n")
    }

    /// FD を閉じてセッション状態をリセットする。未オープンなら何もしない。
    private func teardown(log: String) {
        guard let handle = fileHandle else { return }
        handle.closeFile()
        fileHandle = nil
        sessionStart = nil
        currentTitle = nil
        currentPath = nil
        SafeIO.logErr(log)
    }
}

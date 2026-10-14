// メモ名の抽出とセッションファイル名の生成（AX/AppKit 非依存）。
import Foundation

public enum NoteTitle {
    /// メモ名の右に並ぶオプションボタンの title 末尾（実機 dump で確認済み）。
    ///   AXPopUpButton title="松村 章弘 のメモ のその他のオプション"
    /// 名前変更ボタン（「クリックして名前を変更」）自体はメモ名を持たないため、こちらから取る。
    static let optionsButtonSuffix = " のその他のオプション"

    /// オプションボタンの title からメモ名を取り出す。該当しない/空なら nil。
    public static func extract(fromOptionsButtonTitle title: String) -> String? {
        guard title.hasSuffix(optionsButtonSuffix) else { return nil }
        let name = title.dropLast(optionsButtonSuffix.count)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}

public enum SessionFileName {
    /// ファイル名に含めるメモ名の最大文字数。UTF-8 で 1 文字 3 バイトでも 255 バイトに収まる長さ。
    public static let maxTitleLength = 60

    /// `<開始時刻>[-<メモ名>]-transcript.jsonl` を返す。メモ名が無い/空なら従来の名前。
    public static func make(start: Date, title: String?, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HHmmss"
        formatter.timeZone = timeZone
        let stamp = formatter.string(from: start)
        guard let safe = title.flatMap(sanitize) else { return "\(stamp)-transcript.jsonl" }
        return "\(stamp)-\(safe)-transcript.jsonl"
    }

    /// パス区切り・コロン・制御文字を `_` に置き換え、前後空白を除いて長さを制限する。
    static func sanitize(_ title: String) -> String? {
        let unsafe = CharacterSet(charactersIn: "/:").union(.controlCharacters).union(.newlines)
        let replaced = String(String.UnicodeScalarView(
            title.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars
                .map { unsafe.contains($0) ? "_" : $0 }
        ))
        let truncated = String(replaced.prefix(maxTitleLength))
        return truncated.isEmpty ? nil : truncated
    }
}

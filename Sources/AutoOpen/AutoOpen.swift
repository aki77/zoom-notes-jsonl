// 自分用メモを自動で開く判定（AX/AppKit 非依存）。
//
// 会議の開始から一度も自分用メモを開いていないと、文字起こしの要素が無く記録できない。
// その間も Zoom は小さな表示（AXWindow subrole=AXSystemDialog、title 空）を出しており、
// 「Expand My Notes」ボタンを AXPress すると自分用メモのウィンドウが開く（実機で確認）。
import Foundation

/// 環境変数 ZOOM_NOTES_AUTO_OPEN（1 で有効、0 か未指定で無効）。
public enum AutoOpenSetting {
    /// 不正値は nil（設定ミスに気づけるよう、呼び出し側でエラーにする）。
    public static func parse(_ raw: String?) -> Bool? {
        guard let raw else { return false }
        switch raw.trimmingCharacters(in: .whitespaces) {
        case "1": return true
        case "0": return false
        default: return nil
        }
    }
}

public enum ExpandButton {
    /// 小さな表示の展開ボタンの description（日本語 UI でも英語のまま。実機 dump で確認）。
    static let description = "Expand My Notes"

    public static func matches(description desc: String?) -> Bool {
        desc == description
    }
}

/// いつ展開ボタンを押すかを決める。開いたウィンドウは閉じない（閉じたい場合は利用者が閉じる）。
public struct AutoOpenPolicy {
    public let enabled: Bool
    /// 押しても開かなかった・すぐ閉じられた場合に、押し直すまでの秒数（ウィンドウが何度も開くのを防ぐ）。
    public let retryInterval: Double
    private var lastPressedAt: Double?

    public init(enabled: Bool, retryInterval: Double) {
        self.enabled = enabled
        self.retryInterval = retryInterval
    }

    /// 文字起こしを読めておらず、展開ボタンがあり、前回押してから retryInterval 経っていれば押す。
    /// true を返したら押した扱いにする。
    public mutating func shouldPressExpand(now: Double, reading: Bool, expandButtonFound: Bool) -> Bool {
        guard enabled, !reading, expandButtonFound else { return false }
        if let last = lastPressedAt, now - last < retryInterval { return false }
        lastPressedAt = now
        return true
    }
}

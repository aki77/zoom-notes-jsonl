// 起動時設定の解決。
// 出力先の優先順位: --out <dir> 引数 > 環境変数 ZOOM_NOTES_OUTPUT_DIR > フォールバック（カレントディレクトリ）。
import AutoOpen
import CaptionDiffer
import Foundation

enum Config {
    static func resolveOutputDir() -> URL {
        let args = CommandLine.arguments
        var outDir: String?
        if let idx = args.firstIndex(of: "--out"), idx + 1 < args.count {
            outDir = args[idx + 1]
        } else if let envDir = ProcessInfo.processInfo.environment["ZOOM_NOTES_OUTPUT_DIR"] {
            outDir = envDir
        }

        let path = outDir ?? FileManager.default.currentDirectoryPath
        let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL

        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        SafeIO.logErr("出力先: \(url.path)\n")
        return url
    }

    /// 末尾行の確定待ち秒数。環境変数 ZOOM_NOTES_TAIL_DEBOUNCE_SECONDS で上書きできる。
    /// 不正値を黙って既定値に置き換えると設定ミスに気づけないため、エラー終了する。
    static func resolveTailDebounceSeconds() -> Double {
        guard let raw = ProcessInfo.processInfo.environment["ZOOM_NOTES_TAIL_DEBOUNCE_SECONDS"] else {
            let value = CaptionDiffer.defaultTailDebounceSeconds
            SafeIO.logErr("確定待ち: \(value)秒（既定値）\n")
            return value
        }
        guard let value = Double(raw), value.isFinite, value > 0 else {
            SafeIO.logErr("ZOOM_NOTES_TAIL_DEBOUNCE_SECONDS は正の数で指定してください: \(raw)\n")
            exit(64)
        }
        SafeIO.logErr("確定待ち: \(value)秒\n")
        return value
    }

    /// 自分用メモを自動で開くか。環境変数 ZOOM_NOTES_AUTO_OPEN（1 で有効、0 か未指定で無効）。
    /// 不正値はエラー終了する（確定待ち秒数と同じ方針）。
    static func resolveAutoOpen() -> Bool {
        let raw = ProcessInfo.processInfo.environment["ZOOM_NOTES_AUTO_OPEN"]
        guard let enabled = AutoOpenSetting.parse(raw) else {
            SafeIO.logErr("ZOOM_NOTES_AUTO_OPEN は 1 か 0 で指定してください: \(raw ?? "")\n")
            exit(64)
        }
        SafeIO.logErr("自分用メモの自動オープン: \(enabled ? "有効" : "無効")\n")
        return enabled
    }
}

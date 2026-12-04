// zoom-notes-jsonl — Zoom「自分用メモ」文字起こしを AX で監視し、
// 会議セッションごとに1ファイルへ cue を JSON Lines で追記する常駐ツール。
//
// 出力ファイル（1行1レコード, UTF-8, ensure_ascii なし）:
//   {"speaker":"山田太郎","text":"今日は。","start":1751.., "end":1751.., "seq":1}
//
// 進捗・状態（waiting_panel/active/panel_closed）は stderr にのみログする。

import AppKit
import ApplicationServices
import AutoOpen
import CaptionDiffer
import Foundation

func nowEpoch() -> Double { Date().timeIntervalSince1970 }

// stderr のパイプ相手（fish のジョブ / tee 等）が消えたときの SIGPIPE 即死を防ぐ。
// SIG_IGN にすると write が EPIPE を返し、SafeIO 側の do/catch で吸収できる。
signal(SIGPIPE, SIG_IGN)

guard AX.ensureTrusted() else {
    SafeIO.logErr("アクセシビリティ権限が未許可です。システム設定 > プライバシーとセキュリティ > アクセシビリティ で許可してください。\n")
    exit(2)
}

let outputDir = Config.resolveOutputDir()
let writer = JsonlWriter(outputDir: outputDir)

// クラッシュ直前の状態を crash.log に残すためのハンドラを設置する。
CrashLog.setup(outputDir: outputDir)

// シグナルハンドラ内では async-signal-safe な処理しか許されないため、ここでは
// フラグを立てるだけにして、実際の後始末（closeSession）はメインループで行う。
var terminationRequested: sig_atomic_t = 0
signal(SIGINT) { _ in terminationRequested = 1 }
signal(SIGTERM) { _ in terminationRequested = 1 }

// ポーリング間隔（秒）。AX 読み取りは軽いので、パネル表示中は 0.3s で追記に十分追従する。
// 待機中は毎回の全プロセス走査が常駐時の定常負荷（実測で1コアの約3%）になるため延ばす。
// パネル検出時点で既に表示済みの行は初回スナップショットでまとめて拾えるので、取りこぼしはない。
let activePollInterval = 0.3
let idlePollInterval = 2.0
let differ = CaptionDiffer(tailDebounceSeconds: Config.resolveTailDebounceSeconds())
var lastStatus = ""
// 会議の開始から一度も自分用メモを開いていないと記録できないため、閉じている間の小さな表示の
// 「Expand My Notes」を押して開く（ZOOM_NOTES_AUTO_OPEN=1 のとき）。押し直しは60秒に1回まで。
var autoOpen = AutoOpenPolicy(enabled: Config.resolveAutoOpen(), retryInterval: 60)

func setStatus(_ s: String) {
    guard s != lastStatus else { return }
    lastStatus = s
    SafeIO.logErr("status: \(s)\n")
}

// 自分用メモを最小化するとウィンドウは kAXWindows から消えるが、文字起こしコンテナの要素は
// 有効なまま更新され続ける（実機で確認）。直近に掴んだコンテナを保持し、ウィンドウが無い間はそれを読む。
var heldContentList: AXUIElement?
/// 保持中のコンテナを読んでいる理由（ログを状態の変わり目だけに出すため）。nil はウィンドウから読んでいる状態。
var heldReadingReason: String?

// 最小化から戻した直後などは要素ツリーの再構築が間に合わず、ウィンドウはあるのにコンテナが
// 一時的に見つからないことがある。その間だけ保持中のコンテナを読み、猶予を過ぎたら閉じた扱いにする。
let missingContainerGraceSeconds = 3.0
var containerMissingSince: Double?

func noteHeldReading(_ reason: String?) {
    guard reason != heldReadingReason else { return }
    if let reason {
        SafeIO.logErr("\(reason)。保持中のコンテナから読み取りを続けます\n")
    } else if heldReadingReason != nil {
        SafeIO.logErr("ウィンドウのコンテナからの読み取りに戻りました\n")
    }
    heldReadingReason = reason
}

func releaseHeldContentList(_ reason: String) {
    if heldContentList != nil {
        SafeIO.logErr("保持中のコンテナを手放します（\(reason)）\n")
    }
    heldContentList = nil
    heldReadingReason = nil
}

/// 今回読むべき文字起こしコンテナを返す。ウィンドウがあれば探し直し、無ければ保持中の要素を使う。
func currentContentList(now: Double) -> AXUIElement? {
    if let window = ZoomNotesReader.findNotesWindow() {
        if let list = ZoomNotesReader.findContentList(window) {
            heldContentList = list
            containerMissingSince = nil
            noteHeldReading(nil)
            return list
        }
        let since = containerMissingSince ?? now
        containerMissingSince = since
        if now - since < missingContainerGraceSeconds, let held = heldContentList, AX.isValid(held) {
            noteHeldReading("ウィンドウはあるがコンテナが見つからないため")
            return held
        }
        // 猶予を過ぎても見つからない（文字起こし以外の表示など）場合は、従来どおり閉じた扱いにする。
        releaseHeldContentList("ウィンドウにコンテナが見つからない")
        return nil
    }
    containerMissingSince = nil
    guard let held = heldContentList, AX.isValid(held) else {
        releaseHeldContentList("要素が無効になった")
        return nil
    }
    noteHeldReading("ウィンドウが見つからないため")
    return held
}

setStatus("waiting_panel")

while true {
    // シグナル（SIGINT/SIGTERM）はフラグ経由でここで処理する（ハンドラ内は安全でない）。
    if terminationRequested != 0 {
        writer.closeSession()
        SafeIO.logErr("terminated by signal\n")
        exit(0)
    }

    let tick = nowEpoch()
    if let contentList = currentContentList(now: tick) {
        if lastStatus != "active" {
            setStatus("active")
            writer.startSession()
        }
        let lines = ZoomNotesReader.extractLines(contentList)
        let cues = differ.step(lines: lines, now: tick)
        // 行数が減った＝別の会議の文字起こしに入れ替わった。保持中の要素が会議をまたいで有効なまま
        // 残った場合も、前の会議のファイルへ追記しないようセッションを切り替える。
        if differ.didResetOnLastStep && writer.cueCount > 0 {
            SafeIO.logErr("文字起こしの行数が減ったため、新しいセッションとして記録します\n")
            writer.closeSession()
            writer.startSession()
        }
        for cue in cues {
            writer.append(cue: cue)
            CrashLog.update(lineCount: lines.count, cue: cue, sessionPath: writer.currentPath)
            let tag = cue.revision > 1 ? "[revision \(cue.revision)]" : "[cue]"
            SafeIO.logErr("\(tag) \(cue.speaker): \(cue.text)\n")
        }
    } else {
        if lastStatus == "active" {
            setStatus("panel_closed")
            writer.closeSession()
        } else {
            setStatus("waiting_panel")
        }
        if autoOpen.enabled, let button = ZoomNotesReader.findExpandButton(),
           autoOpen.shouldPressExpand(now: tick, reading: false, expandButtonFound: true) {
            let ok = ZoomNotesReader.press(button)
            SafeIO.logErr("自分用メモが閉じているため開きます（Expand My Notes: \(ok ? "成功" : "失敗")）\n")
        }
    }
    Thread.sleep(forTimeInterval: lastStatus == "active" ? activePollInterval : idlePollInterval)
}

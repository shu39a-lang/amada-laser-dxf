import Foundation
import Observation
import UIKit

enum TileMode: String, Codable, CaseIterable, Identifiable {
    case standard   // 全体 + 2×2拡大
    case detail     // 全体 + 3×3拡大
    var id: String { rawValue }
    var label: String { self == .standard ? "標準(全体+4分割)" : "細部重視(全体+9分割)" }
    var grid: Int { self == .standard ? 2 : 3 }
}

struct AppSettings: Codable {
    var model: String = "claude-opus-5-5"
    var tileMode: TileMode = .standard
    var includeBendLayer: Bool = false
    var asciiFileNames: Bool = true
    /// v5.0.77: 読み取りのとき、写真の全体に加えて4つに分けて拡大した写真もAIに送る(小さな寸法の数字を読みやすくする)。
    ///  古い設定ファイルにも無いので Optional。nil = オン
    var zoomTiles: Bool? = nil
    var zoomTilesOn: Bool { zoomTiles ?? true }
    /// v5.0.6: DXFの出し方(DXFStyle の rawValue)。古い設定ファイルにも無いので Optional。空なら国内大手(今まで通り)
    var dxfStyle: String? = nil
    var dxfStyleValue: DXFStyle { DXFStyle(rawValue: dxfStyle ?? "") ?? .standard }
    var deductions: [DeductionRow] = AppSettings.defaultDeductions
    var tapDrills: [TapDrillRow] = AppSettings.defaultTaps
    /// v4.3.0: 読み取りに使うAI("claude" / "gemini")と Gemini のモデル名。古い設定ファイルにも無いので Optional
    var aiProvider: String? = nil
    var geminiModel: String? = nil
    /// v4.3.1: Gemini の考える量("low" / "medium" / "high")。空なら標準(medium)
    var geminiEffort: String? = nil
    var geminiEffortID: String { geminiEffort ?? "medium" }
    /// v4.4.0: 平板・曲げ板は「数字だけ速く読む」(AIは数字を読むだけ、形はアプリが組み立てる)。空なら使う
    var quickRead: Bool? = nil
    var quickReadOn: Bool { quickRead ?? true }
    /// v4.4.1: 平板・曲げ板の読み方。"quick" 速い(数字だけ) / "chat" 正確(チャットと同じ指示文) / "legacy" 今までの読み方。
    ///  空なら quickRead のスイッチに合わせる
    var readMode: String? = nil
    ///  v4.4.6: "auto" 自動(まず速いで読み、読めない形なら正確で読み直す)を追加。空なら自動
    var readModeID: String { readMode ?? (quickRead == false ? "legacy" : "auto") }
    /// v5.0.48: バーリング下穴表(古い設定ファイルにも無いので Optional。空なら初期値 M4→φ2.5)
    var burringDrills: [TapDrillRow]? = nil
    var burringDrillsValue: [TapDrillRow] { burringDrills ?? AppSettings.defaultBurring }
    /// v5.0.54: 一般的なタップバーリング金型の下穴径(M4 は 2.5 → 2.0 に訂正)
    static let defaultBurring: [TapDrillRow] = [
        TapDrillRow(size: "M2.5", drill: 1.2), TapDrillRow(size: "M3", drill: 1.5),
        TapDrillRow(size: "M4", drill: 2.0), TapDrillRow(size: "M5", drill: 2.4),
        TapDrillRow(size: "M6", drill: 2.8)
    ]
    /// v5.0.37 の「組立品のAI回数」の設定は v5.0.38 で外した(板の枚数で自動。古い設定ファイルに値が残っていても無視される)
    /// v5.0.9: Gemini の欄を外したので、前に Gemini を選んでいても Claude で読む
    var provider: AIProvider { .claude }
    var geminiModelID: String {
        let m = (geminiModel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return m.isEmpty ? "gemini-3-flash-preview" : m
    }

    static let models: [(id: String, label: String)] = [
        ("claude-opus-5-5", "Opus 5.5(高精度・おすすめ)"),
        ("claude-sonnet-5-5", "Sonnet 5.5(速い・安い)")
    ]

    /// v5.0.54: アマダ公表の「伸び補正値表(90°曲げ・ボトミング)」の値に入れ替えた(参考値)。
    ///  公表表は 1つの板厚に複数のV幅があるが、控除表は板厚1つにつき1行なので、標準的なV幅(板厚の約6〜8倍)の値を選んだ。
    ///  公表表に無い板厚(SPCC 4.5/6.0、SUS 1.2/3.0/4.0、AL 3.0)は前の仮値のまま(「仮」マーク付き)
    ///  出典: https://www.sheetmetal.amada.co.jp/column/course02/basis03/
    static let defaultDeductions: [DeductionRow] = {
        // (板厚, V幅, 控除, 仮か)
        let spcc: [(Double, Double, Double, Bool)] = [
            (0.5, 4, 0.94, false), (0.6, 4, 1.08, false), (0.8, 6, 1.48, false), (1.0, 6, 1.74, false),
            (1.2, 8, 2.16, false), (1.6, 10, 2.80, false), (2.0, 12, 3.44, false), (2.3, 14, 3.94, false),
            (3.2, 20, 5.60, false), (4.5, 32, 7.5, true), (6.0, 40, 10.0, true)]
        let sus: [(Double, Double, Double, Bool)] = [
            (0.5, 4, 1.04, false), (0.6, 4, 1.16, false), (0.8, 6, 1.62, false), (1.0, 6, 1.88, false),
            (1.2, 8, 2.3, true), (1.5, 10, 2.90, false), (2.0, 12, 3.70, false),
            (3.0, 20, 5.5, true), (4.0, 25, 7.0, true)]
        let al: [(Double, Double, Double, Bool)] = [
            (0.5, 4, 0.80, false), (1.0, 6, 1.48, false), (1.5, 10, 2.28, false), (2.0, 12, 2.98, false),
            (3.0, 20, 5.0, true)]
        func rows(_ g: String, _ a: [(Double, Double, Double, Bool)]) -> [DeductionRow] {
            a.map { DeductionRow(materialGroup: g, thickness: $0.0, vWidth: $0.1, value90: $0.2, provisional: $0.3) }
        }
        return rows("SPCC", spcc) + rows("SUS", sus) + rows("AL", al)
    }()

    /// v5.0.54 より前の初期値(仮値)。保存済みの表がこれと同じ(=誰も手で直していない)なら、新しい初期値に入れ替える
    static let oldDefaultDeductionKeys: [String] = {
        let spcc: [(Double, Double, Double)] = [(1.0, 6, 1.8), (1.2, 8, 2.1), (1.6, 10, 2.8), (2.0, 12, 3.5),
                                                (2.3, 16, 4.0), (3.2, 20, 5.5), (4.5, 32, 7.5), (6.0, 40, 10.0)]
        let sus: [(Double, Double, Double)] = [(1.0, 6, 2.0), (1.2, 8, 2.3), (1.5, 10, 2.8), (2.0, 12, 3.7),
                                               (3.0, 20, 5.5), (4.0, 25, 7.0)]
        let al: [(Double, Double, Double)] = [(1.0, 6, 1.7), (1.5, 10, 2.5), (2.0, 12, 3.3), (3.0, 20, 5.0)]
        return spcc.map { "SPCC|\($0.0)|\($0.1)|\($0.2)" } + sus.map { "SUS|\($0.0)|\($0.1)|\($0.2)" }
            + al.map { "AL|\($0.0)|\($0.1)|\($0.2)" }
    }()

    static let defaultTaps: [TapDrillRow] = [
        TapDrillRow(size: "M2", drill: 1.6), TapDrillRow(size: "M2.5", drill: 2.1),
        TapDrillRow(size: "M3", drill: 2.5), TapDrillRow(size: "M4", drill: 3.3),
        TapDrillRow(size: "M5", drill: 4.2), TapDrillRow(size: "M6", drill: 5.0),
        TapDrillRow(size: "M8", drill: 6.8), TapDrillRow(size: "M10", drill: 8.5),
        TapDrillRow(size: "M12", drill: 10.2)
    ]

    func deduction(material: String, thickness: Double) -> DeductionRow? {
        let g = materialGroup(material)
        return deductions.first { $0.materialGroup == g && abs($0.thickness - thickness) < 0.05 }
    }
}

@Observable
final class AppStore {
    var drawings: [DrawingRecord] = []
    var settings = AppSettings() { didSet { saveSettings() } }

    var apiKey: String {
        get { Keychain.read("claude_api_key") ?? "" }
        set { Keychain.write("claude_api_key", value: newValue) }
    }

    /// v4.3.0: Google Gemini の APIキー
    var geminiKey: String {
        get { Keychain.read("gemini_api_key") ?? "" }
        set { Keychain.write("gemini_api_key", value: newValue) }
    }

    private let fm = FileManager.default
    private var docs: URL { fm.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    /// v3.5: 「書類」フォルダは「ファイル」アプリに見えるようにしたので、アプリのデータは見えない場所へ移す
    private var dataDir: URL {
        let u = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SheetMasterData", isDirectory: true)
        if !fm.fileExists(atPath: u.path) { try? fm.createDirectory(at: u, withIntermediateDirectories: true) }
        return u
    }
    private var drawingsURL: URL { dataDir.appendingPathComponent("drawings_v24.json") }
    private var settingsURL: URL { dataDir.appendingPathComponent("settings_v24.json") }
    var imagesDir: URL {
        let u = dataDir.appendingPathComponent("images", isDirectory: true)
        if !fm.fileExists(atPath: u.path) { try? fm.createDirectory(at: u, withIntermediateDirectories: true) }
        return u
    }

    init() {
        migrateFromDocuments()
        load()
    }

    /// v3.4以前は「書類」に保存していたデータを、見えない場所へ移す(1回だけ)
    private func migrateFromDocuments() {
        for name in ["drawings_v24.json", "settings_v24.json", "images"] {
            let old = docs.appendingPathComponent(name)
            let new = dataDir.appendingPathComponent(name)
            if fm.fileExists(atPath: old.path) && !fm.fileExists(atPath: new.path) {
                try? fm.moveItem(at: old, to: new)
            }
        }
    }

    func load() {
        let dec = JSONDecoder()
        if let d = try? Data(contentsOf: drawingsURL), let v = try? dec.decode([DrawingRecord].self, from: d) {
            drawings = v
        }
        if let d = try? Data(contentsOf: settingsURL), var v = try? dec.decode(AppSettings.self, from: d) {
            // v5.0.54: 設定画面から外した項目は固定(前に別の値を選んでいても戻す)
            v.model = "claude-opus-5-5"
            v.tileMode = .standard
            v.includeBendLayer = false
            // 控除表が前の仮値のまま(手で直していない)なら、アマダ公表の値に入れ替える
            //  v5.0.55: 「行を追加」で増えた空の行(控除0)は無視して比べる
            let keys = v.deductions.filter { $0.value90 > 0 }
                .map { "\($0.materialGroup)|\($0.thickness)|\($0.vWidth)|\($0.value90)" }
            if keys == AppSettings.oldDefaultDeductionKeys { v.deductions = AppSettings.defaultDeductions }
            // バーリング表が前の「M4 2.5」だけ(空の行は無視)なら、新しい初期値に入れ替える
            if let b = v.burringDrills {
                let filled = b.filter { $0.drill > 0 }
                if filled.isEmpty || (filled.count == 1 && filled[0].size == "M4" && abs(filled[0].drill - 2.5) < 0.001) {
                    v.burringDrills = nil
                }
            }
            settings = v
        }
    }

    func save() {
        if let d = try? JSONEncoder().encode(drawings) { try? d.write(to: drawingsURL, options: .atomic) }
    }

    private func saveSettings() {
        if let d = try? JSONEncoder().encode(settings) { try? d.write(to: settingsURL, options: .atomic) }
    }

    func upsert(_ rec: DrawingRecord) {
        if let i = drawings.firstIndex(where: { $0.id == rec.id }) { drawings[i] = rec } else { drawings.insert(rec, at: 0) }
        save()
    }

    func delete(_ rec: DrawingRecord) {
        drawings.removeAll { $0.id == rec.id }
        for f in rec.imageFiles { try? fm.removeItem(at: imagesDir.appendingPathComponent(f)) }
        for p in rec.parts { if let n = p.importedDXF { ImportedDXF.remove(n) } }   // v4.0
        save()
    }

    func storeImage(_ img: UIImage) -> String? {
        let name = UUID().uuidString + ".jpg"
        guard let data = img.jpegData(compressionQuality: 0.9) else { return nil }
        do { try data.write(to: imagesDir.appendingPathComponent(name)); return name } catch { return nil }
    }

    /// v4.0: 保存しているデータ(図面の記録と写真)の大きさ(MB、整数)
    func storageMB() -> Int {
        var total: Int64 = 0
        if let a = try? fm.attributesOfItem(atPath: drawingsURL.path), let n = a[.size] as? NSNumber { total += n.int64Value }
        if let names = try? fm.contentsOfDirectory(atPath: imagesDir.path) {
            for n in names {
                if let a = try? fm.attributesOfItem(atPath: imagesDir.appendingPathComponent(n).path),
                   let s = a[.size] as? NSNumber { total += s.int64Value }
            }
        }
        return Int(total / 1_000_000)
    }

    func loadImage(_ name: String) -> UIImage? {
        UIImage(contentsOfFile: imagesDir.appendingPathComponent(name).path)
    }
}

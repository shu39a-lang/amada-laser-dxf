import SwiftUI
import UIKit
import MessageUI

// MARK: - 設定(歯車ボタンから)

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var keyText = ""
    @State private var saved = false

    var body: some View {
        @Bindable var store = store
        Form {
            // v5.0.0: プラン(月額・年額)・無料体験の残り
            Section {
                NavigationLink {
                    PlanView()
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Label("プラン", systemImage: "creditcard.fill").font(.headline)
                        Text(PlanStore.shared.statusText).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                SecureField("sk-ant-…", text: $keyText)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(saved ? "保存しました" : "保存") {
                    store.apiKey = keyText.trimmingCharacters(in: .whitespacesAndNewlines)
                    saved = true
                }
                Text(store.apiKey.isEmpty ? "未設定" : "設定済み").font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Claude APIキー")
            } footer: {
                Text("プラン中の自動読み取りに使う、ご自分の Anthropic のキーです(作り方は「プラン」の画面)。無料体験の\(PlanConfig.freeDrawings)件は、キーがなくても読み取れます。\n自動読み取りでは、図面の写真を Anthropic社の Claude に送ります(初めて読み取るときに確認します)。")
            }
            // v5.0.9: Google Gemini の欄は外した(読み取りは Claude だけ)
            // v5.0.10: 「平板・曲げ板の読み方」(自動・速い・正確)は外した。どれも「正確」で読む
            // v5.0.54: 「読み取り」の欄(AIモデル・拡大の細かさ)は外した。AIは Opus 5.5、拡大は標準(全体+4分割)で固定
            // v5.0.9: 「終わったら音で知らせる」は最初の画面にあるので、ここからは外した
            Section {
                NavigationLink("曲げ控除表") { DeductionTableView() }
                NavigationLink("タップ下穴表") { TapTableView() }
                NavigationLink("バーリング下穴表") { BurringTableView() }
            } footer: {
                Text("控除表の初期値は、アマダ公表の伸び補正値(90°曲げ・参考値)です。「仮」の付いた行は公表表に無い板厚の仮の値です。会社の曲げ控除表があれば、その数値に入れ替えてください。\nタップ下穴はJISの推奨値、バーリング下穴は一般的な金型の値です。")
            }
            Section {
                // v5.0.6: 読み込むソフトに合わせたDXFの出し方
                Picker("読み込むソフト", selection: Binding(
                    get: { store.settings.dxfStyleValue },
                    set: { store.settings.dxfStyle = $0.rawValue }
                )) {
                    ForEach(DXFStyle.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                Text(store.settings.dxfStyleValue.detail)
                    .font(.caption).foregroundStyle(.secondary)
                // v5.0.54: 「曲げ線もDXFに入れる」は外した(曲げ線を切断線と間違えて切られるのを防ぐため、常に入れない)
                Toggle("ファイル名を英数字のみにする", isOn: $store.settings.asciiFileNames)
                // v4.5.1: DXFをメールで送る(送り先の設定・オン/オフ)
                NavigationLink {
                    MailSettingsView()
                } label: {
                    Label("メール送信の設定(送り先・オン/オフ)", systemImage: "envelope.fill")
                }
            } header: {
                Text("DXF")
            } footer: {
                Text("どちらを選んでも、古いソフトでも読める形式(R12)・単位はmm・寸法線や文字は入らない・切断線は閉じた形で出します。国内の主なメーカーのソフトは「国内大手」でそのまま読めます。線がつながらない・読み込めないと言われたときは「海外製・その他」を試してください。")
            }
            // v4.0.2: AIの費用の目安
            AICostSettingsSection()

            // v4.0: 保存しているデータの量
            Section {
                LabeledContent("保存している図面", value: "\(store.drawings.count)件")
                LabeledContent("写真・記録の大きさ", value: "約\(store.storageMB())MB")
            } header: {
                Text("保存しているデータ")
            } footer: {
                Text("容量の大半は図面の写真です(1件あたり数MB)。いらない図面は、最初の画面の一覧で行を左へスワイプすると削除できます(写真も一緒に消えます)。")
            }
            Section {
                // v5.0.19: 「会社のパソコンへの送り方」は外した(使い方の画面にまとめた)。バージョンはここだけ
                LabeledContent("バージョン", value: AppInfo.label)
            }
        }
        .smScreen() // v3.9: アマダの赤の背景
        .navigationTitle("設定")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("閉じる") { dismiss() } } }
        .onAppear { keyText = store.apiKey }
    }
}

/// v5.0.55: 行の削除(右端のゴミ箱・左へスワイプ)、板厚の順に自動で並ぶ、追加は入力欄で数値を入れてから
struct DeductionTableView: View {
    @Environment(AppStore.self) private var store
    @State private var addingGroup: String? = nil
    @State private var confirmReset = false

    static let groups = ["SPCC", "SUS", "AL"]

    /// 材質ごとに、板厚→V幅の順に並べる
    static func sorted(_ rows: [DeductionRow]) -> [DeductionRow] {
        rows.sorted { a, b in
            let ga = groups.firstIndex(of: a.materialGroup) ?? 9, gb = groups.firstIndex(of: b.materialGroup) ?? 9
            if ga != gb { return ga < gb }
            if a.thickness != b.thickness { return a.thickness < b.thickness }
            return a.vWidth < b.vWidth
        }
    }

    private func binding(_ id: UUID) -> Binding<DeductionRow>? {
        guard let current = store.settings.deductions.first(where: { $0.id == id }) else { return nil }
        return Binding(get: { store.settings.deductions.first(where: { $0.id == id }) ?? current },
                       set: { v in
                           if let i = store.settings.deductions.firstIndex(where: { $0.id == id }) { store.settings.deductions[i] = v }
                       })
    }

    private func delete(_ id: UUID) {
        store.settings.deductions.removeAll { $0.id == id }
    }

    var body: some View {
        List {
            ForEach(Self.groups, id: \.self) { g in
                Section(g == "SPCC" ? "SPCC / SPHC / SS400" : (g == "SUS" ? "SUS" : "アルミ")) {
                    let ids = Self.sorted(store.settings.deductions).filter { $0.materialGroup == g }.map(\.id)
                    ForEach(ids, id: \.self) { id in
                        if let row = binding(id) {
                            HStack(spacing: 6) {
                                NumField(label: "t", value: row.thickness)
                                NumField(label: "V", value: row.vWidth)
                                NumField(label: "控除", value: row.value90)
                                    .onChange(of: row.wrappedValue.value90) { _, _ in row.provisional.wrappedValue = false }
                                // v4.0: 45°曲げの控除値(空欄・0なら理論式で計算)
                                NumField(label: "45°", value: Binding(
                                    get: { row.wrappedValue.value45 ?? 0 },
                                    set: { row.value45.wrappedValue = $0 > 0 ? $0 : nil }))
                                if row.wrappedValue.provisional { Text("仮").font(.caption2).foregroundStyle(.orange) }
                                Button { delete(id) } label: {
                                    Image(systemName: "trash").foregroundStyle(.red)
                                }
                                .buttonStyle(.borderless)
                            }
                            .swipeActions { Button("削除", role: .destructive) { delete(id) } }
                        }
                    }
                    Button("\(g) の行を追加") { addingGroup = g }
                }
            }
            Section {
                Button("仮マークをすべて外す(会社の表を入力済み)") {
                    for i in store.settings.deductions.indices { store.settings.deductions[i].provisional = false }
                }
                Button("初期値に戻す(アマダ公表の値)", role: .destructive) { confirmReset = true }
            } footer: {
                Text("行は板厚の順に自動で並びます。いらない行は右端のゴミ箱(または左へスワイプ)で消せます。\n控除 = 90°曲げ1回あたりの控除値(mm)。展開長 = 外寸の合計 − 控除値×曲げ回数。\n45° = 45°曲げ1回あたりの控除値(わかれば。例: SUS t1.5 で 0.4)。0のままなら90°の値から理論式で計算します。図面に手書きの控除(「−0.8」など)があれば、そちらを優先します。")
            }
        }
        .smScreen() // v3.9: アマダの赤の背景
        .navigationTitle("曲げ控除表")
        .onAppear { tidy() }
        .onDisappear { tidy() }
        .sheet(item: Binding(get: { addingGroup.map { GroupID(id: $0) } }, set: { addingGroup = $0?.id })) { g in
            AddDeductionSheet(group: g.id) { row in
                store.settings.deductions.append(row)
                tidy()
            }
        }
        .confirmationDialog("控除表を初期値(アマダ公表の値)に戻しますか?入力した値は消えます。", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("初期値に戻す", role: .destructive) { store.settings.deductions = AppSettings.defaultDeductions }
        }
    }

    /// 空の行(板厚も控除も0)を消し、板厚の順に並べ直す
    private func tidy() {
        let cleaned = Self.sorted(store.settings.deductions.filter { !($0.thickness == 0 && $0.value90 == 0) })
        if cleaned.map(\.id) != store.settings.deductions.map(\.id) { store.settings.deductions = cleaned }
    }
}

private struct GroupID: Identifiable { let id: String }

/// v5.0.55: 控除表の行を追加する入力画面(数値を入れてから追加。板厚の順の位置に入る)
struct AddDeductionSheet: View {
    let group: String
    let onAdd: (DeductionRow) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var t: Double = 0
    @State private var v: Double = 0
    @State private var d: Double = 0
    @State private var d45: Double = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NumField(label: "板厚 t", value: $t)
                    NumField(label: "V幅", value: $v)
                    NumField(label: "控除(90°)", value: $d)
                    NumField(label: "45°(わかれば)", value: $d45)
                } footer: {
                    Text("追加すると、板厚の順の位置に自動で入ります。板厚と控除は必ず入れてください。")
                }
            }
            .navigationTitle("\(group) の行を追加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("やめる") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("追加") {
                        onAdd(DeductionRow(materialGroup: group, thickness: t, vWidth: v, value90: d,
                                           provisional: false, value45: d45 > 0 ? d45 : nil))
                        dismiss()
                    }
                    .disabled(t <= 0 || d <= 0)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// v5.0.55: タップ下穴表・バーリング下穴表の共通の画面(削除・ねじの大きさ順・入力してから追加・初期値に戻す)
struct SizeDrillTableView: View {
    let title: String
    let rows: [TapDrillRow]
    let defaults: [TapDrillRow]
    let footer: String
    let save: ([TapDrillRow]) -> Void
    @State private var adding = false
    @State private var confirmReset = false

    /// "M4" → 4、"M2.5" → 2.5(読めないものは最後)
    static func sizeValue(_ s: String) -> Double {
        Double(s.uppercased().replacingOccurrences(of: "M", with: "").trimmingCharacters(in: .whitespaces)) ?? 999
    }
    static func sorted(_ a: [TapDrillRow]) -> [TapDrillRow] {
        a.sorted { sizeValue($0.size) < sizeValue($1.size) }
    }

    private func update(_ id: UUID, _ change: (inout TapDrillRow) -> Void) {
        var a = rows
        if let i = a.firstIndex(where: { $0.id == id }) { change(&a[i]); save(a) }
    }

    var body: some View {
        List {
            Section {
                ForEach(Self.sorted(rows)) { row in
                    HStack(spacing: 8) {
                        TextField("M4", text: Binding(get: { row.size }, set: { v in update(row.id) { $0.size = v } }))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 80)
                        NumField(label: "下穴φ", value: Binding(get: { row.drill }, set: { v in update(row.id) { $0.drill = v } }))
                        Button { save(rows.filter { $0.id != row.id }) } label: {
                            Image(systemName: "trash").foregroundStyle(.red)
                        }
                        .buttonStyle(.borderless)
                    }
                    .swipeActions { Button("削除", role: .destructive) { save(rows.filter { $0.id != row.id }) } }
                }
                Button("行を追加") { adding = true }
            } footer: {
                Text("行はねじの大きさの順に自動で並びます。いらない行は右端のゴミ箱(または左へスワイプ)で消せます。\n" + footer)
            }
            Section {
                Button("初期値に戻す", role: .destructive) { confirmReset = true }
            }
        }
        .smScreen()
        .navigationTitle(title)
        .onAppear { tidy() }
        .onDisappear { tidy() }
        .sheet(isPresented: $adding) {
            AddSizeDrillSheet(title: title) { r in save(Self.sorted(rows + [r])) }
        }
        .confirmationDialog("\(title)を初期値に戻しますか?入力した値は消えます。", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("初期値に戻す", role: .destructive) { save(defaults) }
        }
    }

    /// 空の行(「M」だけ・下穴0)を消し、大きさの順に並べ直す
    private func tidy() {
        let cleaned = Self.sorted(rows.filter { $0.drill > 0 || Self.sizeValue($0.size) < 999 })
        if cleaned.map(\.id) != rows.map(\.id) { save(cleaned) }
    }
}

struct AddSizeDrillSheet: View {
    let title: String
    let onAdd: (TapDrillRow) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var size = "M"
    @State private var drill: Double = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("ねじ").font(.caption2).foregroundStyle(.secondary)
                        TextField("M4", text: $size)
                            .keyboardType(.numbersAndPunctuation)
                            .textFieldStyle(.roundedBorder)
                    }
                    NumField(label: "下穴φ", value: $drill)
                } footer: {
                    Text("例: ねじ「M4」、下穴φ「2.0」。追加すると大きさの順の位置に自動で入ります。")
                }
            }
            .navigationTitle("\(title)に追加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("やめる") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("追加") {
                        var s = size.trimmingCharacters(in: .whitespaces).uppercased()
                        if !s.hasPrefix("M") { s = "M" + s }
                        onAdd(TapDrillRow(size: s, drill: drill))
                        dismiss()
                    }
                    .disabled(SizeDrillTableView.sizeValue(size) >= 999 || drill <= 0)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct TapTableView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        SizeDrillTableView(title: "タップ下穴表", rows: store.settings.tapDrills, defaults: AppSettings.defaultTaps,
                           footer: "初期値はJISの推奨下穴径です。") { store.settings.tapDrills = $0 }
    }
}

/// v5.0.48: バーリングの下穴(「M4裏側凸バーリング」など)。読み取りの指示文に入る
struct BurringTableView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        SizeDrillTableView(title: "バーリング下穴表", rows: store.settings.burringDrillsValue, defaults: AppSettings.defaultBurring,
                           footer: "初期値は一般的なタップバーリング金型の下穴径です。") { store.settings.burringDrills = $0 }
    }
}

struct TransferGuideView: View {
    var body: some View {
        List {
            Section("iPhone → 会社のパソコン") {
                Label("「DXFファイルを作る」→「まとめて送る・保存する」", systemImage: "1.circle")
                Label("OneDrive / Googleドライブ / メール などを選んで保存", systemImage: "2.circle")
                Label("会社のパソコンで同じ場所からDXFを取り出す(USBメモリ経由でも可)", systemImage: "3.circle")
                Label("アマダのソフトでDXFを読み込み、割付・加工条件を設定", systemImage: "4.circle")
            }
            Section("DXFの中身") {
                Text("・形式: AutoCAD R12、単位mm、原点は左下\n・切る線はすべて CUT レイヤー(線・円弧・円)\n・曲げ線は設定でONのときだけ BEND レイヤー\n・勝手違いは _MIRROR 付きの別ファイル\n・ファイル名の _x2 は必要枚数")
                    .font(.footnote)
            }
        }
        .smScreen() // v3.9: アマダの赤の背景
        .navigationTitle("送り方")
    }
}

// MARK: - 共通部品

struct NumField: View {
    let label: String
    @Binding var value: Double

    var body: some View {
        HStack(spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            TextField(label, value: $value, format: .number)
                .keyboardType(.numbersAndPunctuation)
                .textFieldStyle(.roundedBorder)
                .font(.footnote.monospacedDigit())
        }
    }
}

struct ThicknessField: View {
    @Binding var part: Part
    @State private var text = ""

    var body: some View {
        // v4.0: 板厚が無ければ赤(必須)、AIの推定ならオレンジ(要確認)
        let level: Attention = part.thickness == nil ? .required : (part.thicknessSource == "inferred" ? .check : .ok)
        HStack(spacing: 4) {
            TextField("必須", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .onAppear { text = part.thickness.map(Fmt.num) ?? "" }
                .onChange(of: text) { _, t in
                    let v = Double(t.trimmingCharacters(in: .whitespaces))
                    if v != part.thickness {
                        part.thickness = v
                        part.thicknessSource = v == nil ? "unknown" : "user"
                    }
                }
            AttentionTag(level: level)
        }
        .attention(level)
    }
}

// MARK: - v4.0 注意の色分け
//  赤(必須)  : 入れないとDXFを作れない・正しく作れない所(板厚・材質など)
//  オレンジ(要確認): AIの推定・図面に寸法が無かった所。図面と見比べて確かめる所
//  どの画面でも同じ色・同じ札にして、ひと目で分かるようにする

enum Attention {
    case required
    case check
    case ok
}

/// 「必須」「要確認」の小さな札
struct AttentionTag: View {
    let level: Attention

    var body: some View {
        switch level {
        case .required:
            Text("必須")
                .font(.caption2.bold())
                .foregroundStyle(Color.white)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(Color.red))
                .overlay(Capsule().stroke(Color.white, lineWidth: 1))
        case .check:
            Text("要確認")
                .font(.caption2.bold())
                .foregroundStyle(Color.black)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(Color.orange))
        case .ok:
            EmptyView()
        }
    }
}

/// 背景の色分け(赤い画面の上でも見えるよう、白・オレンジの枠を付ける)
struct AttentionBackground: ViewModifier {
    let level: Attention

    @ViewBuilder
    func body(content: Content) -> some View {
        switch level {
        case .required:
            content
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.red.opacity(0.9)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white, lineWidth: 2))
        case .check:
            content
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.35)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.orange, lineWidth: 2))
        case .ok:
            content
        }
    }
}

extension View {
    /// v4.0: 赤(必須)・オレンジ(要確認)の背景を付ける
    func attention(_ level: Attention) -> some View {
        modifier(AttentionBackground(level: level))
    }
}

/// v4.0: 色の意味の説明(②の画面の上に出す)
struct AttentionLegend: View {
    var body: some View {
        HStack(spacing: 8) {
            AttentionTag(level: .required)
            Text("必ず入力").font(.caption)
            AttentionTag(level: .check)
            Text("推定・図面と確認").font(.caption)
        }
    }
}

struct RawTextView: View {
    let title: String
    let text: String

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(.caption2, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: text) { Image(systemName: "square.and.arrow.up") }
            }
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct CameraPicker: UIViewControllerRepresentable {
    let onPick: (UIImage?) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ p: CameraPicker) { parent = p }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            parent.onPick(info[.originalImage] as? UIImage)
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onPick(nil)
            parent.dismiss()
        }
    }
}

/// v4.0.2: AIの費用(今日・今月・図面1枚あたり)と、円への換算
struct AICostSettingsSection: View {
    @State private var rate = CostLedger.yenPerDollar
    @State private var confirmClear = false

    var body: some View {
        let _ = CostBoard.shared.version
        let avg = CostLedger.shared.averagePerDrawing()
        Section {
            LabeledContent("今日", value: CostLedger.text(CostLedger.shared.usdToday()))
            LabeledContent("今月", value: CostLedger.text(CostLedger.shared.usdThisMonth()))
            LabeledContent("図面1枚あたり平均",
                           value: avg.count == 0 ? "まだ記録なし" : CostLedger.text(avg.usd) + "・\(avg.count)枚")
            Stepper("1ドル = \(Int(rate))円", value: $rate, in: 80...250, step: 1)
                .onChange(of: rate) { _, v in
                    CostLedger.yenPerDollar = v
                    CostBoard.shared.version += 1
                }
            Button("費用の記録を消す", role: .destructive) { confirmClear = true }
                .confirmationDialog("費用の記録をすべて消しますか?", isPresented: $confirmClear, titleVisibility: .visible) {
                    Button("消す", role: .destructive) { CostLedger.shared.clear() }
                }
        } header: {
            Text("AIの費用(目安)")
        } footer: {
            Text("AIの答えに付いてくる使用量から、このiPhoneで計算した目安です。読み直し・写真合わせの分も、その図面に足します。正確な請求額は Claude Console の「コスト」で確かめてください(日付は世界標準時)。この版より前の読み取り分は記録されていません。")
        }
    }
}

// MARK: - v4.5.1 DXFをメールで送る(送り先の設定・メール画面)
//
// オンにすると、DXFができたときに「送り先・件名・DXFの添付」が入ったメール画面が開く。
// iPhoneの決まりで、送信は利用者が「送信」を押したときだけ行われる(勝手には送らない)。
// DXFはオン・オフに関係なく、今までどおり「ファイル」アプリ(DXF/会社/素材/板厚)に保存される。

enum MailSettings {
    static let enabledKey = "dxfMailOn"
    static let recipientsKey = "dxfMailRecipients"

    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    static var recipients: [String] { parse(UserDefaults.standard.string(forKey: recipientsKey) ?? "") }

    /// オンで、送り先が1件以上あるとき
    static var isActive: Bool { enabled && !recipients.isEmpty }

    static func parse(_ text: String) -> [String] {
        text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func isValid(_ address: String) -> Bool {
        let a = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.contains(" "), a.filter({ $0 == "@" }).count == 1 else { return false }
        let parts = a.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return false }
        let domain = parts[1]
        return domain.contains(".") && !domain.hasPrefix(".") && !domain.hasSuffix(".")
    }

    @MainActor static var canSendMail: Bool { MFMailComposeViewController.canSendMail() }

    static func resultText(_ result: MFMailComposeResult) -> String {
        switch result {
        case .sent: return "メールを送信しました(DXFはiPhoneにも保存されています)"
        case .saved: return "メールを下書きに保存しました(DXFはiPhoneにも保存されています)"
        case .cancelled: return "メールは送りませんでした(DXFはiPhoneに保存されています)"
        case .failed: return "メールを送れませんでした。電波を確かめて、もう一度「メールで送る」を押してください"
        @unknown default: return "メールの画面を閉じました"
        }
    }

    static let notReadyText = "この iPhone の「メール」アプリにメールアカウントが設定されていないため、メール画面を開けません。「設定」アプリ →「メール」→「アカウント」で追加するか、「まとめて送る・保存する」からGmailなどを選んでください。"
}

/// 送り先の設定(複数登録・オン/オフ)
struct MailSettingsView: View {
    @AppStorage(MailSettings.enabledKey) private var on = false
    @AppStorage(MailSettings.recipientsKey) private var recipientsText = ""
    @State private var newAddress = ""
    @State private var errorText: String?

    private var list: [String] { MailSettings.parse(recipientsText) }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $on) {
                    Label("DXFを作ったら送るか聞く", systemImage: "envelope.fill").font(.headline)
                }
                .tint(.green)
                Text(on ? (list.isEmpty ? "オン(送り先がまだありません。下で追加してください)" : "オン:DXFを作ったら「今送る/今は送らない」を聞きます(\(list.count)件の送り先)") : "オフ:DXFを作っても聞きません(ためてまとめて送れます)")
                    .font(.subheadline.bold())
                    .foregroundStyle(on ? (list.isEmpty ? Color.orange : Color.green) : Color.secondary)
            } footer: {
                Text("オンにすると、DXFができたときに「今送る/今は送らない」を聞きます。「今送る」を選ぶと、送り先・DXFの添付が入ったメール画面が開き、「送信」を押すと送られます。DXFはオン・オフに関係なく「ファイル」アプリ(会社・素材・板厚のフォルダと、作った日のフォルダ)に保存されます。")
            }

            Section {
                if list.isEmpty {
                    Text("まだ登録されていません").foregroundStyle(.secondary)
                }
                ForEach(list, id: \.self) { address in
                    HStack {
                        Image(systemName: "person.crop.circle").foregroundStyle(.secondary)
                        Text(address).textSelection(.enabled)
                        Spacer()
                        Button(role: .destructive) {
                            remove(address)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .onDelete { offsets in
                    var items = list
                    items.remove(atOffsets: offsets)
                    recipientsText = items.joined(separator: "\n")
                }
                HStack {
                    TextField("例: cad@example.co.jp", text: $newAddress)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit(add)
                    Button("追加", action: add)
                        .buttonStyle(.smRaisedProminent)
                        .foregroundStyle(Theme.red)
                        .disabled(newAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let errorText {
                    Text(errorText).font(.footnote).foregroundStyle(.red)
                }
            } header: {
                Text("送り先(いくつでも登録できます)")
            } footer: {
                Text("登録した送り先すべてに、同じメールを作ります。いらない送り先はゴミ箱のボタンか、左へスワイプで消せます。")
            }

            if !MailSettings.canSendMail {
                Section {
                    Text(MailSettings.notReadyText).font(.footnote).foregroundStyle(.orange)
                }
            }

            // v4.5.2: ここから、ためたDXFを日付ごとにまとめて送れる
            Section {
                NavigationLink {
                    DailyDXFMailView()
                } label: {
                    Label("日付ごとにまとめてメールで送る", systemImage: "paperplane.fill").font(.headline)
                }
            } footer: {
                Text("この画面は送り先を登録するところです。送るときは、ここか、ホーム画面の下方の「日付ごとにまとめてメールで送る」を押してください。")
            }
        }
        .smScreen()
        .navigationTitle("メール送信の設定")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func add() {
        let address = newAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { return }
        guard MailSettings.isValid(address) else {
            errorText = "メールアドレスの形が正しくありません(例: name@example.co.jp)"
            return
        }
        guard !list.contains(where: { $0.lowercased() == address.lowercased() }) else {
            errorText = "この送り先は登録済みです"
            return
        }
        recipientsText = (list + [address]).joined(separator: "\n")
        newAddress = ""
        errorText = nil
    }

    private func remove(_ address: String) {
        recipientsText = list.filter { $0 != address }.joined(separator: "\n")
    }
}

/// iPhoneの「メール」の作成画面(送り先・件名・本文・DXFの添付を入れて開く)
struct MailComposer: UIViewControllerRepresentable {
    let recipients: [String]
    let subject: String
    let body: String
    let attachments: [URL]
    let onFinish: (MFMailComposeResult) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let vc = MFMailComposeViewController()
        vc.mailComposeDelegate = context.coordinator
        vc.setToRecipients(recipients)
        vc.setSubject(subject)
        vc.setMessageBody(body, isHTML: false)
        for url in attachments {
            if let data = try? Data(contentsOf: url) {
                vc.addAttachmentData(data, mimeType: "application/dxf", fileName: url.lastPathComponent)
            }
        }
        return vc
    }

    func updateUIViewController(_ vc: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let onFinish: (MFMailComposeResult) -> Void
        init(onFinish: @escaping (MFMailComposeResult) -> Void) { self.onFinish = onFinish }

        func mailComposeController(_ controller: MFMailComposeViewController,
                                   didFinishWith result: MFMailComposeResult, error: Error?) {
            onFinish(result)
        }
    }
}

/// メールの件名と本文
enum DXFMail {
    static func subject(drawing: DrawingRecord?, fileCount: Int) -> String {
        var parts = ["DXF"]
        if let d = drawing {
            if !d.drawingNumber.isEmpty { parts.append(d.drawingNumber) }
            if !d.title.isEmpty { parts.append(d.title) }
            if let c = d.company, !c.trimmingCharacters(in: .whitespaces).isEmpty { parts.append("(" + c + ")") }
        }
        parts.append("\(fileCount)ファイル")
        return parts.joined(separator: " ")
    }

    /// v4.5.2: 日付ごとにまとめて送るときの件名
    static func dailySubject(days: [String], fileCount: Int) -> String {
        let d = days.sorted().map { DailyDXF.short($0) }.joined(separator: "・")
        return "DXF \(d) 作成分 \(fileCount)ファイル"
    }

    /// v4.5.2: 日付ごとにまとめて送るときの本文
    static func dailyBody(days: [String], files: [URL]) -> String {
        var lines = ["作成日: " + days.sorted().map { DailyDXF.title($0) }.joined(separator: "、"), ""]
        lines.append("添付したDXF(単位mm・原点は左下) \(files.count)ファイル:")
        for f in files { lines.append("・" + f.lastPathComponent) }
        lines.append("")
        lines.append("SHEET MASTER " + AppInfo.version + " から送信")
        return lines.joined(separator: "\n")
    }

    static func batchSubject(key: String, fileCount: Int, sheets: Int) -> String {
        "DXF まとめ \(key) \(fileCount)ファイル 合計\(sheets)枚"
    }

    static func body(drawing: DrawingRecord?, files: [Exporter.ExportedFile]) -> String {
        var lines: [String] = []
        if let d = drawing {
            if !d.drawingNumber.isEmpty { lines.append("図番: " + d.drawingNumber) }
            if !d.title.isEmpty { lines.append("品名: " + d.title) }
            if !d.productNumber.isEmpty { lines.append("製番: " + d.productNumber) }
            if let c = d.company, !c.isEmpty { lines.append("会社: " + c) }
            lines.append("")
        }
        lines.append("添付したDXF(単位mm・原点は左下):")
        for f in files {
            lines.append("・" + f.url.lastPathComponent
                         + "  \(Fmt.num(f.built.width))×\(Fmt.num(f.built.height))mm 穴\(f.built.holeLabels.count)個 \(f.quantity)枚")
        }
        let folders = Array(Set(files.compactMap(\.savedFolder))).sorted()
        if !folders.isEmpty {
            lines.append("")
            lines.append("iPhoneの保存先: " + folders.joined(separator: " / "))
        }
        lines.append("")
        lines.append("SHEET MASTER " + AppInfo.version + " から送信")
        return lines.joined(separator: "\n")
    }
}

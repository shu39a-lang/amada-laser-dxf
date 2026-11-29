import SwiftUI
import UIKit

// MARK: - 設定(歯車ボタンから)

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var keyText = ""
    @State private var saved = false
    /// v4.3.0: Gemini のキー
    @State private var geminiText = ""
    @State private var geminiSaved = false
    @AppStorage("doneChimeOn") private var chimeOn = true

    var body: some View {
        @Bindable var store = store
        Form {
            Section("Claude APIキー") {
                SecureField("sk-ant-…", text: $keyText)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(saved ? "保存しました" : "保存") {
                    store.apiKey = keyText.trimmingCharacters(in: .whitespacesAndNewlines)
                    saved = true
                }
                Text(store.apiKey.isEmpty ? "未設定" : "設定済み").font(.caption).foregroundStyle(.secondary)
            }
            // v4.3.0: 読み取りに使うAI(Claude / Google Gemini)
            Section {
                Picker("読み取りに使うAI", selection: Binding(
                    get: { store.settings.provider },
                    set: { store.settings.aiProvider = $0.rawValue })) {
                    ForEach(AIProvider.allCases) { p in Text(p.label).tag(p) }
                }
                SecureField("Gemini APIキー(AIza…)", text: $geminiText)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(geminiSaved ? "保存しました" : "Gemini のキーを保存") {
                    store.geminiKey = geminiText.trimmingCharacters(in: .whitespacesAndNewlines)
                    geminiSaved = true
                }
                Text(store.geminiKey.isEmpty ? "Gemini のキー: 未設定" : "Gemini のキー: 設定済み")
                    .font(.caption).foregroundStyle(.secondary)
                // v4.3.1: Gemini の丁寧さ
                Picker("Gemini の丁寧さ", selection: Binding(
                    get: { store.settings.geminiEffortID },
                    set: { store.settings.geminiEffort = $0 })) {
                    Text("速い(約5秒・約1円)").tag("low")
                    Text("標準(20〜40秒・数円)").tag("medium")
                    Text("丁寧(〜1分・5〜10円)").tag("high")
                }
                TextField("Gemini のモデル", text: Binding(
                    get: { store.settings.geminiModel ?? "" },
                    set: { store.settings.geminiModel = $0 }),
                          prompt: Text("gemini-3-flash-preview"))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: {
                Text("読み取りに使うAI")
            } footer: {
                Text("Google Gemini を選ぶと、平板・曲げ板・組立品のどれも Gemini に1回だけ送って読みます(1図面数円の見込み)。キーは Google AI Studio(aistudio.google.com)で作れます。モデル名は空なら gemini-3-flash-preview。もっと正確にしたいときは gemini-3.1-pro-preview(少し高い)。丁寧さを上げるほど正確になりやすいが、時間と費用が増える。")
            }
            // v4.4.0: 数字だけ速く読む
            Section {
                Picker("平板・曲げ板の読み方", selection: Binding(
                    get: { store.settings.readModeID },
                    set: { store.settings.readMode = $0 })) {
                    Text("自動(おすすめ)").tag("auto")
                    Text("速い(数字だけ・数円)").tag("quick")
                    Text("正確(チャットと同じ指示文・20〜30円)").tag("chat")
                    Text("今までの読み方").tag("legacy")
                }
            } footer: {
                Text("自動: まず「速い」で読み、AIが「長方形でない」「円弧」「斜辺」などで読めないと答えたときだけ、自動で「正確」で読み直します。\n速い: AIには寸法・穴・材質などの数字だけを読ませ、展開の形はアプリが組み立てます(30秒〜1分の見込み)。斜めの辺・円弧の端・円弧長穴などは苦手です。\n正確: Claudeのチャットで読ませるときと同じ指示文で、考える量を決めて読みます(2〜3分の見込み)。AIモデルは上の「読み取り」の設定を使います。\n前提の欄には「曲げは2回」のような短い一言だけを入れてください(指示文を丸ごと入れないでください)。")
            }
            Section("読み取り") {
                Picker("AIモデル", selection: $store.settings.model) {
                    ForEach(AppSettings.models.indices, id: \.self) { i in
                        Text(AppSettings.models[i].label).tag(AppSettings.models[i].id)
                    }
                }
                Picker("拡大の細かさ", selection: $store.settings.tileMode) {
                    ForEach(TileMode.allCases) { Text($0.label).tag($0) }
                }
            }
            // v4.2
            Section {
                Toggle("読み取りが終わったら音で知らせる", isOn: $chimeOn)
                    .onChange(of: chimeOn) { _, on in
                        if on { DoneChime.shared.requestPermission(); DoneChime.shared.preview() }
                    }
                if chimeOn {
                    Button("音を試す") { DoneChime.shared.preview() }
                }
            } footer: {
                Text("控えめなチャイム(約0.5秒)と軽い振動で知らせます。マナーモードでも鳴ります(大きさは本体の音量で調整)。別のアプリを見ているときは通知で知らせます。")
            }
            Section {
                NavigationLink("曲げ控除表") { DeductionTableView() }
                NavigationLink("タップ下穴表") { TapTableView() }
            } footer: {
                Text("控除表の初期値は仮の値です。現場の曲げ控除表の数値に入れ替えてください。")
            }
            Section("DXF") {
                Toggle("曲げ線もDXFに入れる(BENDレイヤー)", isOn: $store.settings.includeBendLayer)
                Toggle("ファイル名を英数字のみにする", isOn: $store.settings.asciiFileNames)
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
                NavigationLink("会社のパソコンへの送り方") { TransferGuideView() }
                LabeledContent("バージョン", value: AppInfo.label)   // v4.0: ビルド番号も出す
            }
        }
        .smScreen() // v3.9: アマダの赤の背景
        .navigationTitle("設定")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("閉じる") { dismiss() } } }
        .onAppear { keyText = store.apiKey; geminiText = store.geminiKey }
    }
}

struct DeductionTableView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        List {
            ForEach(["SPCC", "SUS", "AL"], id: \.self) { g in
                Section(g == "SPCC" ? "SPCC / SPHC / SS400" : (g == "SUS" ? "SUS" : "アルミ")) {
                    ForEach($store.settings.deductions) { $row in
                        if row.materialGroup == g {
                            HStack {
                                NumField(label: "t", value: $row.thickness)
                                NumField(label: "V", value: $row.vWidth)
                                NumField(label: "控除", value: $row.value90)
                                    .onChange(of: row.value90) { _, _ in $row.provisional.wrappedValue = false }
                                // v4.0: 45°曲げの控除値(空欄・0なら理論式で計算)
                                NumField(label: "45°", value: Binding(
                                    get: { row.value45 ?? 0 },
                                    set: { $row.value45.wrappedValue = $0 > 0 ? $0 : nil }))
                                if row.provisional { Text("仮").font(.caption2).foregroundStyle(.orange) }
                            }
                        }
                    }
                    Button("\(g) の行を追加") {
                        store.settings.deductions.append(DeductionRow(materialGroup: g, thickness: 0, vWidth: 0, value90: 0, provisional: false))
                    }
                }
            }
            Section {
                Button("仮マークをすべて外す(会社の表を入力済み)") {
                    for i in store.settings.deductions.indices { store.settings.deductions[i].provisional = false }
                }
                Button("初期値に戻す", role: .destructive) { store.settings.deductions = AppSettings.defaultDeductions }
            } footer: {
                Text("控除 = 90°曲げ1回あたりの控除値(mm)。展開長 = 外寸の合計 − 控除値×曲げ回数。\n45° = 45°曲げ1回あたりの控除値(わかれば。例: SUS t1.5 で 0.4)。0のままなら90°の値から理論式で計算します。図面に手書きの控除(「−0.8」など)があれば、そちらを優先します。")
            }
        }
        .smScreen() // v3.9: アマダの赤の背景
        .navigationTitle("曲げ控除表")
    }
}

struct TapTableView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        List {
            ForEach($store.settings.tapDrills) { $row in
                HStack {
                    TextField("M3", text: $row.size).frame(width: 70)
                    NumField(label: "下穴φ", value: $row.drill)
                }
            }
            .onDelete { store.settings.tapDrills.remove(atOffsets: $0) }
            Button("行を追加") { store.settings.tapDrills.append(TapDrillRow(size: "M", drill: 0)) }
        }
        .smScreen() // v3.9: アマダの赤の背景
        .navigationTitle("タップ下穴表")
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

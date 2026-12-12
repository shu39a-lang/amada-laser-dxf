import SwiftUI
import UIKit
import MessageUI
import UniformTypeIdentifiers

// MARK: - 設定(歯車ボタンから)

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var keyText = ""
    @State private var saved = false
    /// v5.0.88: アプリ内のAI(API)で読むか。初期値オフ
    @AppStorage(InAppAI.key) private var inAppAIOn = false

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
            // v5.0.88: 読み方の切り替え(初期値はClaudeのアプリで読む。AI代なし)
            Section {
                Toggle(isOn: $inAppAIOn) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("アプリの中のAIで読む").font(.headline)
                        Text(inAppAIOn ? "オン: APIで読みます(費用がかかります)" : "オフ: Claudeのアプリで読みます(AI代なし)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("読み方")
            } footer: {
                Text("オフ(おすすめ)のときは、「読み取る」「連続で撮る」の図面を、Claudeのアプリに写真と指示文を送って読みます。答えをコピーして戻り、ペーストすると取り込めます。AI代はかかりません。オンにすると、APIキー(または中継サーバー)でアプリの中で読みます。組立品は1図面あたり100〜200円ほどかかることがあります。")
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

            // v5.0.77: 拡大した写真も送る
            Section {
                Toggle("細かい数字を拡大して読む", isOn: Binding(
                    get: { store.settings.zoomTilesOn },
                    set: { store.settings.zoomTiles = $0 }))
            } footer: {
                Text("写真の全体に加えて、4つに分けて拡大した写真もAIに送り、小さな寸法の数字を読みやすくします。1図面あたりのAI費用が少し(数円〜10円ほど)増えます。写真が3枚のときは全体だけを送ります。")
            }

            // v5.0.64: 直した所をお手本として使う
            Section {
                NavigationLink {
                    LessonsView()
                } label: {
                    Label("お手本(直した所を次の読み取りに活かす)", systemImage: "graduationcap.fill")
                }
            } footer: {
                Text("「確認・変更」で直した所を記録し、次からの読み取りでAIに参考として伝えます。")
            }

            // v4.0: 保存しているデータの量
            Section {
                LabeledContent("保存している図面", value: "\(store.drawings.count)件")
                LabeledContent("写真・記録の大きさ", value: "約\(store.storageMB())MB")
                // v5.0.56: 写真・DXFを USBメモリ・パソコンへ移す
                NavigationLink {
                    DataMoveView()
                } label: {
                    Label("写真・DXFをUSB・パソコンへ移す", systemImage: "externaldrive")
                }
                // v5.0.64: 機種変更・故障に備えて、全部を1つのフォルダに書き出す/戻す
                NavigationLink {
                    BackupView()
                } label: {
                    Label("バックアップと復元", systemImage: "externaldrive.badge.icloud")
                }
            } header: {
                Text("保存しているデータ")
            } footer: {
                Text("容量の大半は図面の写真です(1件あたり数MB)。古い図面の写真は「写真・DXFをUSB・パソコンへ移す」で書き出してから消すと、空きを増やせます。いらない図面は、最初の画面の一覧で行を左へスワイプすると削除できます(写真も一緒に消えます)。")
            }
            Section {
                // v5.0.19: 「会社のパソコンへの送り方」は外した(使い方の画面にまとめた)。バージョンはここだけ
                LabeledContent("バージョン", value: AppInfo.label)
                // v5.0.64: 問い合わせ(アプリの版・端末の情報を自動で入れる)
                SupportButton()
            } footer: {
                Text("困ったときは「問い合わせる」から送ってください。アプリの版と端末の情報が自動で入ります。図面についての問い合わせは、その図面の結果の画面の一番下から送ると、写真と読み取りの記録も付きます。")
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
/// v5.0.63: 色が変わっても中身(入力欄など)を作り直さないよう、形は1つに固定し色と余白だけ変える。
///  以前は switch で別の形になり、会社名などを1文字入れて「空→入力あり」に変わった瞬間に
///  入力欄が作り直され、カーソル(キーボード)が消えていた
struct AttentionBackground: ViewModifier {
    let level: Attention

    private var fill: Color {
        switch level {
        case .required: return Color.red.opacity(0.9)
        case .check: return Color.orange.opacity(0.35)
        case .ok: return Color.clear
        }
    }
    private var stroke: Color {
        switch level {
        case .required: return Color.white
        case .check: return Color.orange
        case .ok: return Color.clear
        }
    }

    func body(content: Content) -> some View {
        content
            .padding(level == .ok ? 0 : 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(stroke, lineWidth: level == .ok ? 0 : 2))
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
            // v5.0.65: 最初の画面から移した、読み取った写真の枚数
            LabeledContent("読み取った写真(今日)", value: "\(PhotoTally.today)枚")
            LabeledContent("読み取った写真(今月)", value: "\(PhotoTally.thisMonth)枚")
            LabeledContent("読み取った写真(先月)", value: "\(PhotoTally.lastMonth)枚")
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
            Text("AIの費用・読み取り枚数(目安)")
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
                // v5.0.64: 問い合わせで写真・文字のファイルも付けるので、種類は拡張子で決める
                let mime: String
                switch url.pathExtension.lowercased() {
                case "jpg", "jpeg": mime = "image/jpeg"
                case "png": mime = "image/png"
                case "txt": mime = "text/plain"
                default: mime = "application/dxf"
                }
                vc.addAttachmentData(data, mimeType: mime, fileName: url.lastPathComponent)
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

// MARK: - v5.0.56 容量が少なくなったときの案内と、写真・DXFの書き出し(USB・パソコンへ移す)

enum StorageCheck {
    struct Status {
        let free: Int64      // 端末の空き
        let total: Int64     // 端末の全体の容量
        let photos: Int64    // このアプリの図面の写真
        let documents: Int64 // このアプリのDXFなど(「ファイル」アプリに見える所)
        var appBytes: Int64 { photos + documents }
    }

    static var deviceName: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }

    static func folderBytes(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        for case let u as URL in en {
            if let v = try? u.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), v.isRegularFile == true {
                total += Int64(v.fileSize ?? 0)
            }
        }
        return total
    }

    static func fileBytes(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }

    static func status(store: AppStore) -> Status? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let v = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
              let free = v.volumeAvailableCapacityForImportantUsage, let total = v.volumeTotalCapacity else { return nil }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return Status(free: free, total: Int64(total), photos: folderBytes(store.imagesDir), documents: folderBytes(docs))
    }

    /// 案内を出す目安: 端末の空きが全体の10%未満(最低でも2GB)、または このアプリのデータが端末の容量の5%以上
    ///  (例: 128GBの端末なら、空きが12.8GBを切るか、アプリのデータが6.4GBを超えたら)
    static func needsWarning(_ s: Status) -> Bool {
        let freeLimit = max(Int64(2_000_000_000), s.total / 10)
        return s.free < freeLimit || s.appBytes > s.total / 20
    }

    static func size(_ b: Int64) -> String {
        if b >= 1_000_000_000 { return String(format: "%.1fGB", Double(b) / 1_000_000_000) }
        return "\(max(0, b / 1_000_000))MB"
    }

    static func warningText(_ s: Status) -> String {
        "\(deviceName)の空きは \(size(s.free))(全体 \(size(s.total)))、SHEET MASTER の写真・データは \(size(s.appBytes)) です。\n古い図面の写真を USBメモリやパソコンへ移すと、空きを増やせます。"
    }
}

/// v5.0.59: 使っている端末(iPhone/iPad・USB-C/Lightning)とiOSの版に合わせた、書き出しの案内
enum ExportGuide {
    /// 機種の識別名(例: "iPhone17,1")。シミュレーターでは元の機種名
    static var modelID: String {
        if let sim = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return sim }
        var info = utsname()
        uname(&info)
        return withUnsafePointer(to: &info.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
    }

    /// USB-Cの端末か(iPhone 15以降・USB-CのiPad)。わからない機種は新しい機種とみなす
    static var hasUSBC: Bool {
        let id = modelID
        let nums = id.drop { !$0.isNumber }.split(separator: ",").compactMap { Int($0) }
        guard let major = nums.first else { return true }
        let minor = nums.count > 1 ? nums[1] : 0
        if id.hasPrefix("iPhone") {
            // iPhone15,4/15,5 = iPhone 15・15 Plus、iPhone16 以降 = 15 Pro・16・17 …(15,2/15,3 は 14 Pro で Lightning)
            return major >= 16 || (major == 15 && minor >= 4)
        }
        if id.hasPrefix("iPad") {
            // iPad8 = iPad Pro(2018〜)、iPad13 以降 = Air 4・mini 6・iPad 10 以降。11・12・7以前は Lightning
            return major == 8 || major >= 13
        }
        return true
    }

    /// iOS 26 以降のファイル画面(左上の「<」で「ブラウズ」に戻る形)
    static var newPicker: Bool { ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 }

    static var inside: String { "この\(StorageCheck.deviceName)内" }

    /// ①を押したときに出す案内
    static var steps: String {
        let dev = StorageCheck.deviceName
        let open = newPicker
            ? "1. 次の画面の左上の「<」を、「ブラウズ」の画面になるまで押します"
            : "1. 次の画面の下の「ブラウズ」を押します(ほかのフォルダの中にいるときは、左上の「<」で戻ります)"
        let usb = hasUSBC
            ? "USBメモリ(挿すと名前が出ます)"
            : "USBメモリ(この\(dev)は「Lightning - USB 3カメラアダプタ」が必要)"
        return """
        \(open)
        2. 「場所」から、\(usb)・OneDrive・Googleドライブのどれかを選びます
        3. 右上の「保存」を押します
        ※「\(inside)」に保存しても空きは増えません。
        ※ OneDrive・Googleドライブが出ないときは、「ブラウズ」の右上の「…」→「編集」でオンにします。
        """
    }

    /// USBメモリへの入れ方(移し方の欄)
    static var usbText: String {
        let dev = StorageCheck.deviceName
        return hasUSBC
            ? "USBメモリへ直接: この\(dev)はUSB-Cです。USB-Cのメモリを挿すと、保存先の「場所」にメモリの名前が出ます"
            : "USBメモリへ直接: この\(dev)はLightningです。「Lightning - USB 3カメラアダプタ」(Apple純正)でメモリをつなぐと、保存先の「場所」にメモリの名前が出ます。アダプタが無いときは OneDrive・Googleドライブを使います"
    }
}

/// 写真・DXFを USBメモリ・パソコンへ移す画面(設定と、容量の案内から開く)
struct DataMoveView: View {
    @Environment(AppStore.self) private var store
    /// 何日より前の図面を移すか(0 = すべて)
    @AppStorage("moveRangeDays") private var range = 30
    @State private var status: StorageCheck.Status?
    @State private var exportURL: URL?
    @State private var working = false
    @State private var askDeleteAfterExport = false
    @State private var askDelete = false
    @State private var message: String?
    /// v5.0.59: ①を押したら、先に保存先の選び方を案内する
    @State private var showGuide = false
    /// v5.0.61: ③ 書き出した写真を戻す
    @State private var showRestoreGuide = false
    @State private var pickRestoreFolder = false

    private var targets: [DrawingRecord] {
        let limit = Date().addingTimeInterval(-Double(range) * 86_400)
        return store.drawings.filter { !$0.imageFiles.isEmpty && (range == 0 || $0.createdAt < limit) }
    }

    private var targetBytes: Int64 {
        targets.reduce(0) { sum, r in
            sum + r.imageFiles.reduce(0) { $0 + StorageCheck.fileBytes(store.imagesDir.appendingPathComponent($1)) }
        }
    }

    var body: some View {
        let dev = StorageCheck.deviceName
        List {
            Section {
                if let s = status {
                    LabeledContent("\(dev)の空き", value: StorageCheck.size(s.free))
                    LabeledContent("\(dev)の全体", value: StorageCheck.size(s.total))
                    LabeledContent("図面の写真", value: StorageCheck.size(s.photos))
                    LabeledContent("DXFなど", value: StorageCheck.size(s.documents))
                    if StorageCheck.needsWarning(s) {
                        Text("空きが少なくなっています。下の手順で古い写真を移してください。")
                            .font(.footnote.bold()).foregroundStyle(.orange)
                    }
                } else {
                    Text("容量を調べられませんでした").foregroundStyle(.secondary)
                }
            } header: {
                Text("今の容量")
            } footer: {
                Text("空きが\(dev)の全体の10%を切るか、このアプリのデータが全体の5%を超えると、最初の画面に移動の案内が出ます(3日に1回まで)。")
            }

            Section {
                Picker("移す図面", selection: $range) {
                    Text("30日より前").tag(30)
                    Text("60日より前").tag(60)
                    Text("90日より前").tag(90)
                    Text("すべて").tag(0)
                }
                LabeledContent("対象", value: "\(targets.count)件・写真 約\(StorageCheck.size(targetBytes))")
                Button {
                    showGuide = true
                } label: {
                    Label(working ? "準備中…" : "① 写真とDXFを書き出す", systemImage: "externaldrive.badge.plus")
                }
                .disabled(working || (targets.isEmpty && !hasDXF))
                Button(role: .destructive) {
                    askDelete = true
                } label: {
                    Label("② 書き出した写真を\(dev)から消す", systemImage: "trash")
                }
                .disabled(targets.isEmpty)
                Button {
                    showRestoreGuide = true
                } label: {
                    Label("③ 書き出した写真を戻す", systemImage: "arrow.uturn.backward.circle")
                }
            } header: {
                Text("写真を移して空きを作る")
            } footer: {
                Text("①を押すと、保存先の選び方の案内のあと、保存先を選ぶ画面が出ます。USBメモリ・OneDrive・Googleドライブを選んで、右上の「保存」を押します(「\(ExportGuide.inside)」に保存しても空きは増えません)。\n「SHEETMASTER_書き出し_日付」のフォルダに、図面ごとの写真(図面写真)・作ったDXF(DXF)・一覧表(一覧.csv、Excelで開けます)が入ります。\n②で消すのは写真だけです。図面の記録(数値・部品)とDXFは残るので、検索やDXFの作り直しはできます。写真を消した図面は「図面と見比べる」が使えなくなります。\n③で、書き出したフォルダから写真を戻せます(写真が消えている図面にだけ戻します)。1件だけ戻すときは、その図面を開いて「写真を戻す」を押します。")
            }

            Section {
                guideRow("1", ExportGuide.usbText)
                guideRow("2", "USBメモリは「exFAT」形式のものを使います(Windowsでよく使う「NTFS」形式には iPhone・iPad から書き込めません。パソコンで exFAT に初期化できます)")
                guideRow("3", "パソコン経由: ①の保存先で OneDrive か Googleドライブを選び、パソコンで同じ場所を開いて保存します。パソコンから USBメモリにも入れられます")
                guideRow("4", "パソコンやUSBメモリで、写真とDXFが入っていることを確かめてから、②で\(dev)の写真を消します")
            } header: {
                Text("移し方")
            }
        }
        .smScreen()
        .navigationTitle("写真・DXFを移す")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { status = StorageCheck.status(store: store) }
        .alert("写真を戻す", isPresented: $showRestoreGuide) {
            Button("フォルダを選ぶ") { pickRestoreFolder = true }
            Button("やめる", role: .cancel) {}
        } message: {
            Text("次の画面で、USBメモリ・OneDrive などに書き出した「SHEETMASTER_書き出し_日付」のフォルダを選び、右上の「開く」を押します。写真が消えている図面にだけ写真を戻します。\n全部戻すと容量がまた増えます。見直したい図面だけなら、その図面を開いて「写真を戻す」を使ってください。")
        }
        .fileImporter(isPresented: $pickRestoreFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            let r = PhotoRestorer.restore(from: url, store: store)
            status = StorageCheck.status(store: store)
            message = r.summary
        }
        .alert("保存先の選び方", isPresented: $showGuide) {
            Button("保存先を選ぶ") { makeExport() }
            Button("やめる", role: .cancel) {}
        } message: {
            Text(ExportGuide.steps)
        }
        .sheet(isPresented: Binding(get: { exportURL != nil }, set: { if !$0 { cleanupExport() } })) {
            if let url = exportURL {
                FolderExporter(url: url) { ok in
                    cleanupExport()
                    if ok {
                        if !targets.isEmpty { askDeleteAfterExport = true } else { message = "書き出しました。" }
                    }
                }
                .ignoresSafeArea()
            }
        }
        .confirmationDialog("書き出しました", isPresented: $askDeleteAfterExport, titleVisibility: .visible) {
            Button("\(dev)から写真を消す(\(targets.count)件)", role: .destructive) { deletePhotos() }
            Button("今は消さない(あとで②で消す)", role: .cancel) {}
        } message: {
            Text("書き出した先に写真が入っていることを確かめてから消すと安心です。")
        }
        .confirmationDialog("\(targets.count)件の図面の写真を\(dev)から消しますか?", isPresented: $askDelete, titleVisibility: .visible) {
            Button("写真を消す", role: .destructive) { deletePhotos() }
            Button("やめる", role: .cancel) {}
        } message: {
            Text("先に①で書き出して、USBメモリやパソコンに入っていることを確かめてください。消した写真は元に戻せません(図面の記録とDXFは残ります)。")
        }
        .alert("お知らせ", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private var hasDXF: Bool {
        FileManager.default.fileExists(atPath: Exporter.dxfRoot.path)
    }

    private func guideRow(_ n: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n).").font(.subheadline.bold().monospacedDigit()).foregroundStyle(Theme.redText)
            Text(text).font(.subheadline)
        }
    }

    /// 書き出す中身を一時フォルダに作る(写真は「ハードリンク」なので、空きが少なくても容量を使わない)
    private func makeExport() {
        working = true
        let fm = FileManager.default
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HHmm"
        let root = fm.temporaryDirectory.appendingPathComponent("SHEETMASTER_書き出し_\(f.string(from: Date()))", isDirectory: true)
        try? fm.removeItem(at: root)
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            let photoRoot = root.appendingPathComponent("図面写真", isDirectory: true)
            let day = DateFormatter()
            day.locale = Locale(identifier: "en_US_POSIX")
            day.dateFormat = "yyyy-MM-dd"
            var csv = "\u{FEFF}作った日,会社,図番,品名,製番,写真の枚数,フォルダ,ID\r\n"
            var used = Set<String>()
            var manifest: [PhotoRestorer.Entry] = []
            for r in targets.sorted(by: { $0.createdAt < $1.createdAt }) {
                let label = [r.drawingNumber, r.title].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "図面"
                var name = Exporter.safe("\(day.string(from: r.createdAt))_\(label)")
                if used.contains(name) { name += "_" + String(r.id.uuidString.prefix(4)) }
                used.insert(name)
                let dir = photoRoot.appendingPathComponent(name, isDirectory: true)
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                var n = 0
                var files: [String] = []
                for file in r.imageFiles {
                    let src = store.imagesDir.appendingPathComponent(file)
                    guard fm.fileExists(atPath: src.path) else { continue }
                    n += 1
                    let dst = dir.appendingPathComponent("写真\(n).jpg")
                    if (try? fm.linkItem(at: src, to: dst)) == nil { try fm.copyItem(at: src, to: dst) }
                    files.append(dst.lastPathComponent)
                }
                manifest.append(PhotoRestorer.Entry(id: r.id, folder: name, files: files,
                                                    drawingNumber: r.drawingNumber, title: r.title, createdAt: r.createdAt))
                func q(_ s: String?) -> String { "\"" + (s ?? "").replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
                csv += [q(day.string(from: r.createdAt)), q(r.company), q(r.drawingNumber), q(r.title), q(r.productNumber),
                        "\(n)", q(name), r.id.uuidString].joined(separator: ",") + "\r\n"
            }
            if !targets.isEmpty {
                try csv.data(using: .utf8)?.write(to: root.appendingPathComponent("一覧.csv"))
                // v5.0.61: 写真を戻すときの目印(どのフォルダがどの図面か)
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                enc.dateEncodingStrategy = .iso8601
                try enc.encode(manifest).write(to: root.appendingPathComponent(PhotoRestorer.manifestName))
            }
            // 作ったDXF(会社・素材・板厚のフォルダのまま)
            if hasDXF {
                try fm.copyItem(at: Exporter.dxfRoot, to: root.appendingPathComponent("DXF", isDirectory: true))
            }
            working = false
            exportURL = root
        } catch {
            working = false
            try? fm.removeItem(at: root)
            message = "書き出しの準備ができませんでした: \(error.localizedDescription)"
        }
    }

    private func cleanupExport() {
        if let u = exportURL { try? FileManager.default.removeItem(at: u) }
        exportURL = nil
    }

    private func deletePhotos() {
        let ids = Set(targets.map(\.id))
        let count = ids.count
        for i in store.drawings.indices where ids.contains(store.drawings[i].id) {
            for f in store.drawings[i].imageFiles {
                try? FileManager.default.removeItem(at: store.imagesDir.appendingPathComponent(f))
            }
            store.drawings[i].imageFiles = []
            store.drawings[i].photosMovedAt = Date()
        }
        store.save()
        status = StorageCheck.status(store: store)
        message = "\(count)件の図面の写真を消しました。図面の記録とDXFは残っています。"
    }
}

/// フォルダを「ファイル」の保存先(USBメモリ・OneDrive など)へコピーして書き出す
struct FolderExporter: UIViewControllerRepresentable {
    let url: URL
    let done: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let vc = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let done: (Bool) -> Void
        init(done: @escaping (Bool) -> Void) { self.done = done }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done(true) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { done(false) }
    }
}


// MARK: - v5.0.61 書き出した写真を戻す

enum PhotoRestorer {
    static let manifestName = "写真の目印.json"

    struct Entry: Codable {
        var id: UUID
        var folder: String
        var files: [String]
        var drawingNumber: String
        var title: String
        var createdAt: Date
    }

    struct Result {
        var restored = 0      // 写真を戻した図面
        var already = 0       // もう写真がある図面(そのまま)
        var notFound = 0      // アプリに図面が無い・どの図面か分からないフォルダ
        var noFolder = false  // 写真のフォルダが見つからない

        var summary: String {
            if noFolder {
                return "写真のフォルダが見つかりませんでした。「SHEETMASTER_書き出し_日付」のフォルダ(または、その中の「図面写真」の図面ごとのフォルダ)を選んでください。"
            }
            var s = "\(restored)件の図面に写真を戻しました。"
            if already > 0 { s += "\nもう写真がある図面 \(already)件は、そのままにしました。" }
            if notFound > 0 { s += "\nどの図面か分からなかったフォルダ \(notFound)件は戻していません(アプリから図面を消した・同じ日に同じ図番が複数ある、など)。" }
            return s
        }
    }

    /// 写真を戻す。`picked` は「SHEETMASTER_書き出し_日付」・「図面写真」・図面ごとのフォルダのどれか。
    /// `only` を渡すとその図面だけ(図面ごとのフォルダを選んだときは、名前が違っても戻す)
    @MainActor static func restore(from picked: URL, store: AppStore, only: UUID? = nil) -> Result {
        let fm = FileManager.default
        let access = picked.startAccessingSecurityScopedResource()
        defer { if access { picked.stopAccessingSecurityScopedResource() } }
        var result = Result()

        func jpgs(in dir: URL) -> [URL] {
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            return items.filter { ["jpg", "jpeg", "png", "heic"].contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
        func subfolders(of dir: URL) -> [URL] {
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        }

        // 1. どの写真をどの図面に戻すかの組み合わせを作る
        var pairs: [(UUID?, String, [URL])] = []   // (図面のID・分からなければ nil, フォルダ名, 写真)
        let manifestURL = picked.appendingPathComponent(manifestName)
        let photoRoot = picked.appendingPathComponent("図面写真", isDirectory: true)
        if let data = try? Data(contentsOf: manifestURL) {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            let entries = (try? dec.decode([Entry].self, from: data)) ?? []
            for e in entries {
                let dir = photoRoot.appendingPathComponent(e.folder, isDirectory: true)
                pairs.append((e.id, e.folder, jpgs(in: dir)))
            }
        } else if fm.fileExists(atPath: photoRoot.path) {
            for dir in subfolders(of: photoRoot) { pairs.append((nil, dir.lastPathComponent, jpgs(in: dir))) }
        } else if !jpgs(in: picked).isEmpty {
            // 図面ごとのフォルダを直接選んだ
            pairs.append((only, picked.lastPathComponent, jpgs(in: picked)))
        } else {
            let subs = subfolders(of: picked)
            if subs.contains(where: { !jpgs(in: $0).isEmpty }) {
                // 「図面写真」のフォルダを選んだ
                for dir in subs { pairs.append((nil, dir.lastPathComponent, jpgs(in: dir))) }
            }
        }
        pairs = pairs.filter { !$0.2.isEmpty }
        if pairs.isEmpty { result.noFolder = true; return result }

        // 2. 目印の無い(古い版で書き出した)フォルダは「日付_図番」で図面を探す
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        func findByName(_ folder: String) -> UUID? {
            let matches = store.drawings.filter { r in
                let label = [r.drawingNumber, r.title].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "図面"
                let base = Exporter.safe("\(day.string(from: r.createdAt))_\(label)")
                return folder == base || folder == base + "_" + String(r.id.uuidString.prefix(4))
            }
            return matches.count == 1 ? matches[0].id : nil
        }

        // 3. 写真を写す(写真が消えている図面にだけ)
        for (id, folder, files) in pairs {
            guard let target = id ?? findByName(folder) else { result.notFound += 1; continue }
            if let only, only != target { continue }
            guard let i = store.drawings.firstIndex(where: { $0.id == target }) else { result.notFound += 1; continue }
            if !store.drawings[i].imageFiles.isEmpty { result.already += 1; continue }
            var names: [String] = []
            for f in files {
                let name = UUID().uuidString + "." + (f.pathExtension.isEmpty ? "jpg" : f.pathExtension.lowercased())
                if (try? fm.copyItem(at: f, to: store.imagesDir.appendingPathComponent(name))) != nil { names.append(name) }
            }
            guard !names.isEmpty else { result.notFound += 1; continue }
            store.drawings[i].imageFiles = names
            store.drawings[i].photosMovedAt = nil
            result.restored += 1
        }
        if let only, result.restored == 0, result.already == 0, result.notFound == 0,
           !store.drawings.contains(where: { $0.id == only && !$0.imageFiles.isEmpty }) {
            result.notFound = 1
        }
        store.save()
        return result
    }
}

/// 図面の画面: 写真をUSB・パソコンへ移して消してあるときに出す「写真を戻す」
struct PhotoRestoreBanner: View {
    @Environment(AppStore.self) private var store
    let drawingID: UUID
    @State private var showGuide = false
    @State private var pick = false
    @State private var message: String?

    var body: some View {
        if let d = store.drawings.first(where: { $0.id == drawingID }), d.imageFiles.isEmpty, let moved = d.photosMovedAt {
            VStack(alignment: .leading, spacing: 8) {
                Label("この図面の写真は、\(moved.formatted(date: .numeric, time: .omitted)) にUSB・パソコンへ移してあります", systemImage: "externaldrive")
                    .font(.footnote.bold())
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    showGuide = true
                } label: {
                    Label("写真を戻す", systemImage: "arrow.uturn.backward.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.smRaised)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.08)))
            .alert("写真を戻す", isPresented: $showGuide) {
                Button("フォルダを選ぶ") { pick = true }
                Button("やめる", role: .cancel) {}
            } message: {
                Text("次の画面で、書き出した「SHEETMASTER_書き出し_日付」のフォルダ(または、その中の「図面写真」にある、この図面のフォルダ)を選んで、右上の「開く」を押します。")
            }
            .fileImporter(isPresented: $pick, allowedContentTypes: [.folder]) { result in
                guard case .success(let url) = result else { return }
                let r = PhotoRestorer.restore(from: url, store: store, only: drawingID)
                message = r.restored > 0 ? "写真を戻しました。「図面と見比べる」が使えます。" : r.summary
            }
            .alert("お知らせ", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") { message = nil }
            } message: {
                Text(message ?? "")
            }
        }
    }
}

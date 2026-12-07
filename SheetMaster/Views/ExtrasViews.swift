import SwiftUI
import UIKit
import MessageUI
import UniformTypeIdentifiers

// v5.0.64: 販売前の仕上げ(画面の部分)。動きは Support/Extras.swift

// MARK: - 1. DXFの自動チェック

/// 「DXFファイルを作る」を押したとき、問題が見つかったら出す画面
struct DXFCheckSheet: View {
    let results: [DXFCheck.PartIssues]
    let onFix: () -> Void
    let onMakeAnyway: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("DXFを作る前に、形を自動で点検しました(AIは使っていません・無料)。下の所を図面と見比べて、「確認・変更」で直してください。")
                        .font(.subheadline)
                }
                ForEach(results) { r in
                    Section(r.part.name.isEmpty ? r.part.partKey : "\(r.part.partKey) \(r.part.name)") {
                        ForEach(r.issues, id: \.self) { DXFIssueRow(issue: $0) }
                    }
                }
                Section {
                    Button {
                        onFix()
                    } label: {
                        Label("戻って直す", systemImage: "pencil").frame(maxWidth: .infinity).font(.headline)
                    }
                    .buttonStyle(.smRaisedProminent)
                    .listRowBackground(Color.clear)
                    Button(role: .destructive) {
                        onMakeAnyway()
                    } label: {
                        Text("問題を承知で、このまま作る").frame(maxWidth: .infinity).font(.subheadline)
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .smScreen()
            .navigationTitle("DXFの自動チェック")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct DXFIssueRow: View {
    let issue: DXFCheck.Issue
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: issue.level == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(issue.level == .error ? Color.red : Color.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.level == .error ? "問題" : "注意").font(.caption.bold())
                    .foregroundStyle(issue.level == .error ? Color.red : Color.orange)
                Text(issue.text).font(.footnote)
            }
        }
    }
}

/// DXFの画面に出す点検の結果(ファイルごと)
struct DXFCheckSection: View {
    struct FileIssues: Identifiable {
        var id: UUID
        var title: String
        var issues: [DXFCheck.Issue]
    }
    let files: [Exporter.ExportedFile]
    let thickness: (Exporter.ExportedFile) -> Double?

    var body: some View {
        let bad: [FileIssues] = files.compactMap { f in
            let i = DXFCheck.check(f.built, thickness: thickness(f))
            return i.isEmpty ? nil : FileIssues(id: f.id, title: f.title, issues: i)
        }
        Section {
            if bad.isEmpty {
                Label("問題は見つかりませんでした", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(Color.green)
                    .font(.subheadline.bold())
            } else {
                ForEach(bad) { r in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(r.title).font(.subheadline.bold())
                        ForEach(r.issues, id: \.self) { DXFIssueRow(issue: $0) }
                    }
                }
            }
        } header: {
            Text("自動チェック(AIなし・無料)")
        } footer: {
            Text("輪郭が閉じているか・穴のはみ出し・穴の重なり・二重の線・縁に近すぎる穴・小さすぎる穴を、DXFの線で点検しています。寸法が図面と合っているかは点検できないので、図面との見比べは必ず行ってください。")
        }
    }
}

// MARK: - 3. 見本の図面

struct SampleDrawingSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// 結果の画面を開く
    let onOpen: (UUID) -> Void
    /// 見本の写真を①に入れる(AIで読み取りを試す)
    let onUsePhoto: (UIImage) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Image(uiImage: SampleDrawing.image())
                        .resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    Text("アプリに入っている見本の図面です(平板・SPCC t2.3・200×120・穴6か所)。撮影しなくても、使い方をひととおり試せます。")
                        .font(.footnote)
                }
                Section {
                    Button {
                        if let rec = SampleDrawing.makeRecord(store: store) {
                            store.upsert(rec)
                            dismiss()
                            onOpen(rec.id)
                        }
                    } label: {
                        Label("結果の画面を開く(AIなし・無料)", systemImage: "doc.text.magnifyingglass")
                            .frame(maxWidth: .infinity).font(.headline)
                    }
                    .buttonStyle(.smRaisedProminent)
                    .listRowBackground(Color.clear)
                } footer: {
                    Text("読み取り済みの結果をすぐに開きます。形の確認 →「確認・変更」→ DXFを作る、の流れを試せます。無料の件数は使いません。")
                }
                Section {
                    Button {
                        onUsePhoto(SampleDrawing.image())
                        dismiss()
                    } label: {
                        Label("この見本をAIで読み取ってみる", systemImage: "sparkles")
                            .frame(maxWidth: .infinity).font(.subheadline.bold())
                    }
                    .buttonStyle(.smRaised)
                    .listRowBackground(Color.clear)
                } footer: {
                    Text("見本の写真を「① 図面を入れる」に入れます。「読み取る」を押すと、本番と同じようにAIで読み取ります(1件として数え、AIの費用がかかります)。")
                }
            }
            .smScreen()
            .navigationTitle("見本の図面で試す")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("閉じる") { dismiss() } } }
        }
    }
}

// MARK: - 4. バックアップと復元

struct BackupView: View {
    @Environment(AppStore.self) private var store
    @State private var exportURL: URL?
    @State private var working = false
    @State private var pickFolder = false
    @State private var settingsToo = true
    @State private var message: String?

    var body: some View {
        List {
            Section {
                LabeledContent("保存している図面", value: "\(store.drawings.count)件")
                Button {
                    makeBackup()
                } label: {
                    Label(working ? "準備中…" : "バックアップを書き出す", systemImage: "externaldrive.badge.icloud")
                        .frame(maxWidth: .infinity).font(.headline)
                }
                .buttonStyle(.smRaisedProminent)
                .disabled(working)
                .listRowBackground(Color.clear)
            } header: {
                Text("バックアップ")
            } footer: {
                Text("図面の記録・写真・取り込んだDXF・作ったDXF・設定(控除表・下穴表・メールの送り先・お手本)を、1つのフォルダ「SHEETMASTER_バックアップ_日付」にまとめて書き出します。保存先は iCloud Drive・OneDrive・Googleドライブ・USBメモリなどを選んでください(「このiPhone内」に保存すると、iPhoneが壊れたときに一緒に失われます)。\n月に1回ほど書き出しておくと安心です。APIキーは安全のため入れていません。")
            }
            Section {
                Toggle("設定もバックアップの内容に戻す", isOn: $settingsToo)
                Button {
                    pickFolder = true
                } label: {
                    Label("バックアップから戻す", systemImage: "arrow.uturn.backward.circle")
                }
            } header: {
                Text("復元(機種変更・入れ直しのとき)")
            } footer: {
                Text("次の画面で「SHEETMASTER_バックアップ_日付」のフォルダを選び、右上の「開く」を押します。図面は「足す」だけで、今ある図面は消したり上書きしたりしません。")
            }
        }
        .smScreen()
        .navigationTitle("バックアップと復元")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: Binding(get: { exportURL != nil }, set: { if !$0 { cleanup() } })) {
            if let url = exportURL {
                FolderExporter(url: url) { ok in
                    cleanup()
                    if ok { message = "バックアップを書き出しました。保存先にフォルダが入っていることを確かめてください。" }
                }
                .ignoresSafeArea()
            }
        }
        .fileImporter(isPresented: $pickFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            message = Backup.restore(from: url, store: store, settingsToo: settingsToo).summary
        }
        .alert("お知らせ", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private func makeBackup() {
        working = true
        do {
            exportURL = try Backup.makeFolder(store: store)
        } catch {
            message = "バックアップの準備ができませんでした: \(error.localizedDescription)"
        }
        working = false
    }

    private func cleanup() {
        if let u = exportURL { try? FileManager.default.removeItem(at: u) }
        exportURL = nil
    }
}

// MARK: - 5. まとめて読み取る順番待ち

struct ReadQueueSection: View {
    @Environment(AppStore.self) private var store
    let onOpen: (UUID) -> Void
    private var queue: ReadQueue { ReadQueue.shared }

    var body: some View {
        if !queue.jobs.isEmpty {
            Section {
                ForEach(Array(queue.jobs.enumerated()), id: \.element.id) { pair in
                    row(number: pair.offset + 1, job: pair.element)
                }
                if queue.jobs.contains(where: { $0.status == .done || $0.status == .failed }) {
                    Button("終わった分を一覧から消す") { queue.removeFinished() }
                        .font(.footnote)
                }
            } header: {
                Text("順番待ち(\(queue.activeCount)件読み取り中・待ち)")
            } footer: {
                Text("1件ずつ順に読み取り、終わるたびに音で知らせます(音がオンのとき)。読み取った図面は下の一覧にも入ります。読み取り中はアプリを閉じないでください(画面は消えないようにしています)。")
            }
        }
    }

    @ViewBuilder
    private func row(number: Int, job: ReadQueue.Job) -> some View {
        HStack(spacing: 10) {
            Text("\(number)").font(.headline.monospacedDigit()).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                switch job.status {
                case .waiting:
                    Text("待ち・\(job.kind.label)・写真\(job.images.count)枚").font(.subheadline)
                case .running:
                    HStack(spacing: 6) {
                        SpinningGear(size: 16, color: Theme.gold)
                        Text(job.progress.isEmpty ? "読み取り中…" : job.progress).font(.subheadline).lineLimit(2)
                    }
                case .done:
                    Text("できました: \(job.title)").font(.subheadline.bold()).foregroundStyle(Color.green)
                case .failed:
                    Text("読み取れませんでした").font(.subheadline.bold()).foregroundStyle(Color.red)
                    Text(job.error ?? "").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if job.status == .done, let id = job.resultID {
                Button("開く") { onOpen(id) }.buttonStyle(.smRaised).font(.footnote.bold())
            } else if job.status == .waiting {
                Button { queue.remove(job.id) } label: { Image(systemName: "xmark.circle") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("順番待ちから外す")
            }
        }
    }
}

// MARK: - 6. お手本

struct LessonsView: View {
    @AppStorage(Lessons.onKey) private var on = true
    @State private var list: [Lessons.Lesson] = []
    @State private var askClear = false

    var body: some View {
        List {
            Section {
                Toggle("直した所をお手本として使う", isOn: $on)
            } footer: {
                Text("DXFを作ったときに、AIが読んだ値と、あなたが「確認・変更」で直した値を比べて、直した所(材質・板厚・数量・外形・穴)を記録します。次からの読み取りで、最近の\(Lessons.promptCount)件をAIへの指示に参考として付け、同じ読み間違いを減らします。付け足す文は短いので、費用はほとんど増えません。")
            }
            if list.isEmpty {
                Section {
                    Text("まだ記録はありません。読み取った図面を直してDXFを作ると、ここに入ります。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Section("記録(新しい順・\(list.count)件)") {
                    ForEach(list) { l in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(l.company.isEmpty ? l.drawing : "\(l.company) \(l.drawing)").font(.subheadline.bold())
                            ForEach(l.lines, id: \.self) { Text("・" + $0).font(.caption) }
                        }
                    }
                    .onDelete { idx in
                        for i in idx { Lessons.remove(list[i].drawingID) }
                        list = Lessons.all
                    }
                }
                Section {
                    Button("記録をすべて消す", role: .destructive) { askClear = true }
                }
            }
        }
        .smScreen()
        .navigationTitle("お手本(直した所)")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { list = Lessons.all }
        .confirmationDialog("お手本の記録をすべて消しますか?", isPresented: $askClear, titleVisibility: .visible) {
            Button("消す", role: .destructive) { Lessons.clear(); list = [] }
            Button("やめる", role: .cancel) {}
        }
    }
}

// MARK: - 7. 今月のAI費用(最初の画面)

struct HomeCostRow: View {
    var body: some View {
        let _ = CostBoard.shared.version   // 費用が増えたら描き直す
        let month = CostLedger.shared.usdThisMonth()
        let avg = CostLedger.shared.averagePerDrawing()
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Image(systemName: "yensign.circle")
                Text("今月のAI費用(目安)")
                Spacer()
                Text(CostLedger.text(month)).font(.subheadline.bold().monospacedDigit())
            }
            if avg.count > 0 {
                Text("1図面あたり平均 \(CostLedger.text(avg.usd))(\(avg.count)件)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
    }
}

// MARK: - 8. 問い合わせ

/// 問い合わせのボタン(押すとメール画面。メールが使えなければ共有の画面)
struct SupportButton: View {
    @Environment(AppStore.self) private var store
    var drawingID: UUID? = nil
    var title = "問い合わせる"
    @State private var draft: SupportMail.Draft?
    @State private var showMail = false
    @State private var showShare = false
    @State private var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                let d = drawingID.flatMap { id in store.drawings.first { $0.id == id } }
                draft = SupportMail.make(drawing: d, store: store)
                if MailSettings.canSendMail { showMail = true } else { showShare = true }
            } label: {
                Label(title, systemImage: "envelope.badge")
            }
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
        .sheet(isPresented: $showMail) {
            if let d = draft {
                MailComposer(recipients: SupportConfig.email.isEmpty ? [] : [SupportConfig.email],
                             subject: d.subject, body: d.body, attachments: d.attachments) { result in
                    showMail = false
                    note = MailSettings.resultText(result)
                }
                .ignoresSafeArea()
            }
        }
        .sheet(isPresented: $showShare) {
            if let d = draft { ShareSheet(items: [d.subject + "\n\n" + d.body] + d.attachments) }
        }
    }
}


// MARK: - 最初の画面の小さな部品(HomeView の式を軽くするため分けた)

struct HomeSampleAndCost: View {
    @Binding var showSample: Bool
    let disabled: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // v5.0.65: 金額(今月のAI費用など)は設定の「AIの費用(目安)」だけに出す
            TodayPhotoRow()
            Button { showSample = true } label: {
                Label("見本の図面で試す(無料)", systemImage: "doc.richtext")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.smRaised)
            .disabled(disabled)
        }
    }
}

struct QueueEnqueueButton: View {
    let message: String?
    let disabled: Bool
    let action: () -> Void
    var body: some View {
        let n = ReadQueue.shared.activeCount
        VStack(alignment: .leading, spacing: 4) {
            // v5.0.65: 「読み取る」と同じ金色・同じ大きさのボタンにして目立たせる
            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: "tray.and.arrow.down.fill")
                        .font(.system(size: 20, weight: .semibold))
                    Text(n > 0 ? "順番待ちに入れる(今 \(n)件)" : "順番待ちに入れる")
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .goldWideButton()
            }
            .buttonStyle(.smPress)
            .disabled(disabled)
            .opacity(disabled ? 0.5 : 1)
            .padding(.vertical, 6)
            Text("読み取りを待たずに、続けて次の図面を撮れます(1件ずつ自動で読みます)")
                .font(.caption).foregroundStyle(.secondary)
            if let message {
                Text(message).font(.caption.bold()).foregroundStyle(Theme.goldText)
            }
        }
    }
}

/// v5.0.65: 読み取った写真の枚数(今日・今月・先月)。最初の画面は「今日」だけ、設定に全部を出す
enum PhotoTally {
    static let dayKey = "photoCountDay"
    static let todayKey = "photoCountToday"
    static let monthKey = "photoCountMonth"
    static let monthCountKey = "photoCount"
    static let prevKey = "photoCountPrev"

    private static var d: UserDefaults { .standard }

    static func dayString(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    static func monthString(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    /// 日・月が変わっていたら数え直す(先月の分は「先月」に残す)
    static func roll() {
        let now = Date()
        let today = dayString(now)
        if d.string(forKey: dayKey) != today {
            d.set(today, forKey: dayKey)
            d.set(0, forKey: todayKey)
        }
        let key = monthString(now)
        let saved = d.string(forKey: monthKey) ?? ""
        if saved != key {
            let prevKeyStr = Calendar.current.date(byAdding: .month, value: -1, to: now).map(monthString) ?? ""
            d.set(saved == prevKeyStr ? d.integer(forKey: monthCountKey) : 0, forKey: prevKey)
            d.set(0, forKey: monthCountKey)
            d.set(key, forKey: monthKey)
        }
    }

    /// 「読み取る」「順番待ちに入れる」を押した写真の枚数を足す
    static func add(_ n: Int) {
        roll()
        d.set(d.integer(forKey: todayKey) + n, forKey: todayKey)
        d.set(d.integer(forKey: monthCountKey) + n, forKey: monthCountKey)
    }

    static var today: Int { d.string(forKey: dayKey) == dayString(Date()) ? d.integer(forKey: todayKey) : 0 }
    static var thisMonth: Int { d.string(forKey: monthKey) == monthString(Date()) ? d.integer(forKey: monthCountKey) : 0 }
    static var lastMonth: Int {
        let now = Date()
        let saved = d.string(forKey: monthKey) ?? ""
        if saved == monthString(now) { return d.integer(forKey: prevKey) }
        let prev = Calendar.current.date(byAdding: .month, value: -1, to: now).map(monthString) ?? ""
        return saved == prev ? d.integer(forKey: monthCountKey) : 0
    }
}

/// v5.0.65: 最初の画面に出す「今日の読み取り枚数」
struct TodayPhotoRow: View {
    @AppStorage(PhotoTally.todayKey) private var todayCount = 0
    @AppStorage(PhotoTally.dayKey) private var day = ""
    var body: some View {
        HStack {
            Image(systemName: "photo.stack")
            Text("今日の読み取り")
            Spacer()
            Text("\(day == PhotoTally.dayString(Date()) ? todayCount : 0)枚").font(.headline.monospacedDigit())
        }
        .font(.footnote)
    }
}

struct HomeExtrasSheets: ViewModifier {
    @Binding var showSample: Bool
    @Binding var askQueueConsent: Bool
    let onOpen: (UUID) -> Void
    let onUsePhoto: (UIImage) -> Void
    let onQueueConsent: () -> Void

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showSample) {
                SampleDrawingSheet(onOpen: { id in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { onOpen(id) }
                }, onUsePhoto: onUsePhoto)
            }
            .alert("図面の写真をAIに送ります", isPresented: $askQueueConsent) {
                Button("同意して順番待ちに入れる") {
                    UserDefaults.standard.set(true, forKey: AIAccess.consentKey)
                    onQueueConsent()
                }
                Button("やめる", role: .cancel) {}
            } message: {
                Text(AIAccess.consentText)
            }
    }
}

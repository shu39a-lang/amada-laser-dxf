import SwiftUI
import PhotosUI

/// ① 図面を入れる
struct HomeView: View {
    @Environment(AppStore.self) private var store
    @State private var picks: [PhotosPickerItem] = []
    @State private var images: [UIImage] = []
    @State private var showCamera = false
    @State private var running = false
    /// v4.2: 読み取りが終わったら音で知らせる(設定と同じスイッチ)
    @AppStorage("doneChimeOn") private var chimeOn = true
    @State private var progressText = ""
    @State private var errorText: String?
    @State private var openID: UUID?
    @State private var showSettings = false
    /// v3.6: 読み取りの前提(わかれば)
    @State private var hints = ""
    /// v3.9: 使い方の画面
    @State private var showHelp = false
    /// v5.0.15: 複数のDXFを選んだとき、まとめるか分けるかを聞く
    @State private var pendingDXF: [URL] = []
    @State private var askDXFGrouping = false
    /// v5.0.35: ZIPの中で読めなかったファイルなどの知らせ(取り込みのあとに出す)
    @State private var zipNote: String?
    /// v5.0.12: Claudeのチャットで読む、くわしい手順
    @State private var showChatGuide = false
    /// v4.2: Claudeの答えを貼り付けて作る
    /// v5.0.7: ペーストで作った図面(写真を付けるか聞いている間だけ持つ)
    @State private var pendingPasted: DrawingRecord?
    @State private var askPastePhoto = false
    @State private var pastePhotoPicker = false
    @State private var pastePhotoPick: PhotosPickerItem?
    @State private var pasteCamera = false
    @State private var pastePhotoLoading = false
    /// v4.2.6: 指示文のコピー・コピーした答えから作る ときの知らせ
    @State private var pasteMessage: String?
    /// v4.2.4: パソコンで作ったDXFを取り込んで図面を作る
    @State private var importingDXF = false
    /// v5.0.28: 日付ごとにまとめてメールで送る(緑のボタン)
    @State private var showDailyMail = false
    /// v5.0.33: DXFを探してまとめて送る(金のボタン)
    @State private var showFinder = false
    @State private var dxfMessage: String?
    /// v4.1: 図面の種類(平板・曲げ板・組立品)。前回選んだものを覚えておく
    @AppStorage("readKind") private var kindRaw = ReadKind.flat.rawValue
    private var kind: ReadKind { ReadKind(rawValue: kindRaw) ?? .flat }
    /// v4.0: これまでの図面の検索と、10件ずつの表示
    @State private var searchText = ""
    @State private var pendingLimit = 10
    @State private var doneLimit = 10
    /// v5.0.0: プランの画面
    @State private var showPlan = false
    /// v5.0.56: 容量が少なくなったときの案内(3日に1回まで)と、写真を移す画面
    @AppStorage("storageWarnAt") private var storageWarnAt: Double = 0
    @State private var storageWarning: String?
    @State private var showDataMove = false
    /// v5.0.0: 図面の写真をAIに送ることへの同意(初回だけ)
    @State private var askConsent = false
    /// v5.0.64: 見本の図面・順番待ち
    @State private var showSample = false
    @State private var askQueueConsent = false
    @State private var queueMessage: String?
    /// v5.0.67: 連続で撮る(1枚 = 図面1件)
    @State private var showContinuous = false
    @State private var pendingContinuous = false
    /// v5.0.88: アプリ内のAI(API)で読むか。初期値オフ = すべてClaudeのアプリで読む
    @AppStorage(InAppAI.key) private var inAppAIOn = false
    /// v5.0.89: 定型文の折りたたみ・⑤のボタンから開く画面
    @State private var showTemplates = false
    @State private var showBatchExport = false
    @State private var showSavedDXF = false
    @State private var showMailSettings = false
    @State private var claudeCenter = ClaudeAutoCenter.shared
    /// v5.0.90: 前提の欄の入力中か(ほかを触ったらキーボードを下げる)
    @FocusState private var hintsFocused: Bool

    var body: some View {
        homeWithSheets
        .modifier(ClaudeShareHost())   // v5.0.88
        .alert("図面の写真をAIに送ります", isPresented: $askConsent) {
            Button("同意して読み取る") {
                UserDefaults.standard.set(true, forKey: AIAccess.consentKey)
                Task { await run() }
            }
            Button("やめる", role: .cancel) {}
        } message: {
            Text(AIAccess.consentText)
        }
        // v5.0.35: ZIPも選べる(中のDXFを全部取り込む)
        .fileImporter(isPresented: $importingDXF, allowedContentTypes: [ImportedDXF.contentType, ZipDXF.contentType],
                      allowsMultipleSelection: true) { result in
            importDXF(result)
        }
        // v5.0.15: 2つ以上選んだときは、まとめるか分けるかを聞く
        .confirmationDialog("取り込み方を選んでください", isPresented: $askDXFGrouping, titleVisibility: .visible) {
            Button("1つの図面にまとめる(同じ製品の部品)") {
                let urls = pendingDXF; pendingDXF = []
                importDXFFiles(urls, separate: false)
            }
            Button("1つずつ別の図面にする(違う製品)") {
                let urls = pendingDXF; pendingDXF = []
                importDXFFiles(urls, separate: true)
            }
            Button("やめる", role: .cancel) { pendingDXF = [] }
        } message: {
            Text("DXFを\(pendingDXF.count)個選びました。")
        }
        // v5.0.15: メールの添付などから「共有 → SHEET MASTER」で開かれたDXFを取り込む
        .onOpenURL { url in
            let ext = url.pathExtension.lowercased()
            if ext == "dxf" {
                importDXFFiles([url], separate: false)
            } else if ext == "zip" {
                // v5.0.35: メールのZIP → 共有 → SHEET MASTER。中のDXFを全部取り込む
                importDXF(.success([url]))
            }
        }
        // v5.0.91: 送った写真も①の写真も無いときだけ、図面の写真を選ぶ・撮る(写真は必ず付ける。付けずに進むは無し)
        .confirmationDialog("図面の写真を付けてください", isPresented: $askPastePhoto, titleVisibility: .visible) {
            // 確認の表示が閉じきってから開く(すぐ開くと出ないことがある)
            Button("写真を選ぶ") {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    pastePhotoPicker = true
                }
            }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("撮る") {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        pasteCamera = true
                    }
                }
            }
            Button("やめる", role: .cancel) { pendingPasted = nil }
        } message: {
            Text("この答えに付ける図面の写真が見つかりません。図面の写真を選ぶか撮ってください(結果の画面で見比べに使います)。")
        }
        .photosPicker(isPresented: $pastePhotoPicker, selection: $pastePhotoPick, matching: .images)
        .onChange(of: pastePhotoPick) { _, item in
            guard let item else { return }
            pastePhotoLoading = true
            pastePhotoPick = nil
            Task { @MainActor in
                var picked: [UIImage] = []
                if let d = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: d) { picked = [img] }
                pastePhotoLoading = false
                finishPasted(with: picked)
            }
        }
        .onChange(of: pastePhotoPicker) { _, shown in
            // 写真を選ばずに閉じたときは、取り込みをやめる(v5.0.91: 写真なしでは作らない)
            guard !shown else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 600_000_000)
                if pendingPasted != nil && pastePhotoPick == nil && !pastePhotoLoading { finishPasted(with: []) }
            }
        }
        .sheet(isPresented: $pasteCamera) {
            CameraPicker { img in
                Task { @MainActor in finishPasted(with: img.map { [$0] } ?? []) }
            }
            .ignoresSafeArea()
        }
        .navigationDestination(isPresented: $showDailyMail) { DailyDXFMailView() }
        .navigationDestination(isPresented: $showFinder) { DXFFinderView() }
        .navigationDestination(isPresented: $showBatchExport) { BatchExportView() }
        .navigationDestination(isPresented: $showSavedDXF) { SavedDXFListView() }
        .navigationDestination(isPresented: $showMailSettings) { MailSettingsView() }
        .navigationDestination(item: $openID) { id in
            ResultView(drawingID: id)
        }
    }

    /// v5.0.100: 最初の画面の式が長すぎてビルドが止まるため、3つに分けた(中身は今まで通り)
    private var homeWithSheets: some View {
        homeList
        .smScreen() // v3.9: アマダの赤の背景
        // v5.0.1: 名前は画面の上の大きな金色の文字で出す(上の帯には出さない。戻るボタンの名前には使う)
        .navigationTitle("SHEET MASTER")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // v3.9: 右上に「使い方」(使う段取り・注意点・送るときの注意)
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
            // v5.0.90: キーボードの上に「完了」(押すとキーボードを下げる)
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完了") { hintsFocused = false }.bold()
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showHelp = true } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "questionmark.circle")
                        Text("使い方").font(.subheadline.bold())
                    }
                }
                .accessibilityLabel("使い方")
                Button { showSettings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("設定")
            }
        }
        .onAppear { PhotoTally.roll(); checkStorage() }
        .alert("\(StorageCheck.deviceName)の空きが少なくなっています", isPresented: Binding(
            get: { storageWarning != nil }, set: { if !$0 { storageWarning = nil } })) {
            Button("写真を移す") { storageWarning = nil; showDataMove = true }
            Button("あとで", role: .cancel) { storageWarning = nil }
        } message: {
            Text(storageWarning ?? "")
        }
        .sheet(isPresented: $showDataMove) {
            NavigationStack {
                DataMoveView()
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("閉じる") { showDataMove = false } } }
            }
        }
        .onChange(of: picks) { _, newValue in
            Task {
                var out: [UIImage] = []
                for item in newValue {
                    if let d = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: d) { out.append(img) }
                }
                images = Array(out.prefix(4))
            }
        }
        .sheet(isPresented: $showCamera) {
            CameraPicker { img in if let img { images.append(img) } }
                .ignoresSafeArea()
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack { SettingsView() }
        }
        .sheet(isPresented: $showChatGuide) {
            NavigationStack { ChatGuideView() }
        }
        .sheet(isPresented: $showHelp) {
            NavigationStack { HelpView() }
        }
        .sheet(isPresented: $showPlan) {
            NavigationStack { PlanView(showsClose: true) }
        }
        // v5.0.64: 見本の図面・順番待ちの同意(別の小さな部品にして、この画面の式を軽くする)
        .modifier(HomeExtrasSheets(showSample: $showSample, askQueueConsent: $askQueueConsent,
                                   onOpen: { id in openID = id },
                                   onUsePhoto: { img in images = [img]; kindRaw = ReadKind.flat.rawValue },
                                   onQueueConsent: {
                                       if pendingContinuous { pendingContinuous = false; showContinuous = true } else { enqueue() }
                                   }))
        .fullScreenCover(isPresented: $showContinuous) {
            ContinuousCameraView()
        }
    }

    /// ② 種類と前提
    private var kindSection: some View {
        Section {
            StepRow(number: 2, title: "種類と前提", help: kindHelp)
            // v4.1: 図面の種類を選ぶ(種類ごとに読み方を分ける)
            ReadKindPicker(kindRaw: $kindRaw)
            // v3.6: 図面の前提を先に伝える(部品の分け方の読み違いを減らす)
            TextField(kind == .assembly
                      ? "前提(空でもOK) 例: 部品は2種類。曲げ板1枚と三角のリブ1枚"
                      : "前提(空でもOK) 例: 板厚は t3。曲げは2回", text: $hints, axis: .vertical)
                .lineLimit(1...8)
                .focused($hintsFocused)
            // v4.1: 定型文・よく使う文・見本(v5.0.89: 折りたたみ)
            DisclosureGroup(isExpanded: $showTemplates) {
                TemplateBar(set: .hints(kind), text: $hints)
            } label: {
                Label("定型文・見本・よく使う文", systemImage: "text.badge.plus")
                    .font(.subheadline.bold())
                    .foregroundStyle(Theme.goldText)
            }
            .tint(Theme.gold)
            // v5.0.102: 組立品を選んだときだけ、伝え方の例を折りたたみで出す
            if kind == .assembly {
                AssemblyGuide(hints: $hints)
            }
        }
        .listRowSeparator(.hidden)
    }

    private var homeList: some View {
        List {
            // v5.0.1: アプリ名(金色のセリフ体)とサブタイトル。版の表示は設定の画面へ移した
            // v5.0.7: 上の余白を詰めた(名前を区切りの見出しに入れ、一覧の上の余白を0にした)。
            //  「使い方・歯車」のすぐ下から「SHEET MASTER」が始まる
            Section {
                // v5.0.0: 無料体験の残り・プランへの入口
                PlanBanner(showPlan: $showPlan)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
            } header: {
                HomeBrandHeader()
                    .textCase(nil)
                    .padding(.top, -18)   // v5.0.94: ロゴを上の帯の線のすぐ下まで上げた
                    .padding(.bottom, 6)
            }
            // v5.0.89: 工程の順(①〜⑤)に詰めて並べた。長い説明は各段の「説明」ボタンで開く(ボタン・文字の見た目は今まで通り)
            // ① 図面を入れる
            Section {
                StepRow(number: 1, title: "図面を入れる", help: inputHelp)
                // 撮る・写真を選ぶ・連続で撮る を1列に3つ(見た目は今までの金の縁のボタン)
                HStack(spacing: 8) {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { showCamera = true } label: {
                            GoldTile(title: "撮 る", systemImage: "camera", step: "1", height: 108)
                        }
                        .buttonStyle(.smPress)
                        .disabled(images.count >= 4)   // v5.0.66: 読み取り中も次の図面を撮れる
                    }
                    PhotosPicker(selection: $picks, maxSelectionCount: 4, matching: .images) {
                        GoldTile(title: "写真を選ぶ", systemImage: "photo", step: "1", height: 108)
                    }
                    .buttonStyle(.smPress)
                    // v5.0.67: 1枚撮るごとに図面1件として順番待ちへ。何枚でも続けて撮れる
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { startContinuous() } label: {
                            GoldTile(title: "連続で撮る", systemImage: "camera.on.rectangle", height: 108)
                        }
                        .buttonStyle(.smPress)
                    }
                }
                .padding(.vertical, 2)
                if !images.isEmpty {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(images.indices, id: \.self) { i in
                                Image(uiImage: images[i]).resizable().scaledToFit().frame(height: 90)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay(alignment: .topTrailing) {
                                        Button { images.remove(at: i) } label: {
                                            Image(systemName: "xmark.circle.fill").font(.title3)
                                                .foregroundStyle(.white, .red)
                                        }
                                    }
                            }
                        }
                    }
                }
                // v5.0.65: 今日の読み取り枚数と、撮らなくても試せる見本の図面(1行に詰めた)
                HomeSampleAndCost(showSample: $showSample, disabled: running)
            }
            .listRowSeparator(.hidden)

            // ② 種類と前提(v5.0.102: 式を軽くするため kindSection に分けた)
            kindSection

            // ③ 読む(初期値: Claudeで読む)
            Section {
                StepRow(number: 3, title: inAppAIOn ? "読み取る" : "Claudeで読む", help: readHelp)
                if running {
                    HStack(spacing: 8) {
                        SpinningGear(size: 36, color: Theme.gold)
                        Text(progressText).font(.subheadline.bold()).foregroundStyle(Theme.goldText)
                            .lineLimit(2).minimumScaleFactor(0.7)
                    }
                }
                HStack(spacing: 8) {
                    // v5.0.66: 「読み取る」は続けて押せる(読み取り中に押すと順番待ちへ)
                    Button {
                        readPressed()
                    } label: {
                        HStack(spacing: 10) {
                            StepBadge(text: "3", style: .onGold)
                            Text(readButtonTitle)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                        }
                        .goldWideButton()
                    }
                    .buttonStyle(.smPress)
                    // v5.0.95: ベル(アプリの音)のボタンは外した。答えができたことは Claude のアプリの通知で知らせる
                }
                .padding(.vertical, 4)
                if let m = queueMessage {
                    Text(m).font(.caption.bold()).foregroundStyle(Theme.goldText)
                }
                if let e = errorText {
                    Text(e).foregroundStyle(.red).font(.footnote)
                }
                // v5.0.85: Claudeへ送った図面の状態(やめる)。答えの取り込みは④の「ペースト」1つにまとめた
                // v5.0.89: 出すものが無いときは、空の行を作らない
                if inAppAIOn || claudeCenter.message != nil {
                ClaudeAutoButton(images: images, hints: hints, kind: kind, showPlan: $showPlan,
                                 showTile: inAppAIOn, showPaste: false,
                                 onSent: { clearInput() },
                                 onImported: { id in openID = id })
                }
            }
            .listRowSeparator(.hidden)

            // ④ 答えを取り込む(Claudeの答えのペースト。前は2か所にあったのを1つにした)
            Section {
                StepRow(number: 4, title: "答えを取り込む", help: pasteHelp,
                        moreTitle: "くわしい手順を見る", onMore: { showChatGuide = true })
                HStack(spacing: 8) {
                    Button { pastePressed() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "doc.on.clipboard")
                            Text("ペースト").lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .goldWideButton()
                    }
                    .buttonStyle(.smPress)
                    // v5.0.93: 「指示文コピー」は外した(③の「Claudeで読む」で写真と指示文が一緒に送られるため)
                }
                .padding(.vertical, 4)
                // v5.0.100: Claudeで答えをコピーして戻ったら、自動でペーストして図面を表示する
                .background(ReturnWatcher(onActive: autoImportOnReturn))
                // v5.0.96: 「最後まで出てからコピー」の案内は、画面ではなく Claude の答えの最初と最後に出す(Prompts.copyNotice)
                if let m = pasteMessage {
                    Text(m).font(.caption.bold()).foregroundStyle(.orange)
                }
            }
            .listRowSeparator(.hidden)

            // v5.0.64: 順番待ち(図面があるときだけ出る)
            ReadQueueSection { id in openID = id }

            // ⑤ DXFを送る・まとめる
            Section {
                StepRow(number: 5, title: "DXFを送る・まとめる", help: dxfHelp)
                // v5.0.92: 緑・金・金の3つを1つの行にまとめ、間を詰めた(見た目は今まで通り)
                VStack(spacing: 12) {
                    // v5.0.28: 日付ごとにまとめてメールで送る(緑のボタン)
                    // v5.0.96: 下の2つと同じ金のボタンにした(前は緑)
                    Button { showDailyMail = true } label: {
                        GoldWideButtonLabel(title: "日付ごとにまとめてメールで送る", systemImage: "paperplane.fill")
                    }
                    .buttonStyle(.smPress)
                    // v5.0.32: 保存したDXFを条件で探して、まとめて送る(金のボタン)
                    Button { showFinder = true } label: {
                        GoldWideButtonLabel(title: "DXFを探してまとめて送る", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.smPress)
                    // v5.0.92: パソコンで作ったDXFの取り込みも、上と同じ金のボタンに
                    Button { importingDXF = true } label: {
                        GoldWideButtonLabel(title: "DXFを取り込む", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.smPress)
                }
                .padding(.vertical, 2)
                // v4.0: 材質・板厚ごとにまとめて出す/保存したDXFを見る(2つ並べた)
                HStack(spacing: 8) {
                    Button { showBatchExport = true } label: {
                        GoldTile(title: "材質・板厚ごと", systemImage: "square.stack.3d.up", height: 84)
                    }
                    .buttonStyle(.smPress)
                    Button { showSavedDXF = true } label: {
                        GoldTile(title: "保存したDXF", systemImage: "doc.viewfinder", height: 84)
                    }
                    .buttonStyle(.smPress)
                }
                .padding(.vertical, 2)
                // v5.0.92: メール設定は今の立体のボタンのまま、真ん中に
                HStack {
                    Spacer()
                    Button { showMailSettings = true } label: {
                        Label("メール設定", systemImage: "envelope.fill")
                            .font(.subheadline.bold())
                            .lineLimit(1)
                            .padding(.horizontal, 20)
                    }
                    .buttonStyle(.smRaised)
                    Spacer()
                }
                .padding(.vertical, 2)
                if let m = dxfMessage {
                    Text(m).font(.caption.bold()).foregroundStyle(.orange)
                }
                if let z = zipNote {
                    Text(z).font(.caption.bold()).foregroundStyle(.orange)
                }
            }
            .listRowSeparator(.hidden)

            // v4.0: これまでの図面(検索・未加工/加工済み・10件ずつ)。別の小さな画面部品にした
            DrawingListSections(searchText: $searchText, pendingLimit: $pendingLimit, doneLimit: $doneLimit)

        }
        .onChange(of: searchText) { _, _ in
            pendingLimit = 10
            doneLimit = 10
        }
        .contentMargins(.top, 0, for: .scrollContent) // v5.0.7: 上の余白を詰める
        .listSectionSpacing(10) // v5.0.89: 段と段の間を詰める(詰めすぎない)
        // v5.0.90: 画面を動かしたら、キーボードを下げる
        .scrollDismissesKeyboard(.immediately)
        // v5.0.90: 前提の欄以外のボタンや種類を選んだら、キーボードを下げる
        .onChange(of: kindRaw) { _, _ in hintsFocused = false }
        .onChange(of: showCamera) { _, _ in hintsFocused = false }
        .onChange(of: showContinuous) { _, _ in hintsFocused = false }
        .onChange(of: showSample) { _, _ in hintsFocused = false }
        .onChange(of: showDailyMail) { _, _ in hintsFocused = false }
        .onChange(of: showFinder) { _, _ in hintsFocused = false }
        .onChange(of: showBatchExport) { _, _ in hintsFocused = false }
        .onChange(of: showSavedDXF) { _, _ in hintsFocused = false }
        .onChange(of: showMailSettings) { _, _ in hintsFocused = false }
        .onChange(of: importingDXF) { _, _ in hintsFocused = false }
        .onChange(of: openID) { _, _ in hintsFocused = false }
        .onChange(of: picks) { _, _ in hintsFocused = false }
    }


    /// v4.4.3: 種類と読み方の目安
    /// v5.0.10: どの種類も「正確」(チャットと同じ指示文)で読む。平板は考える量を減らして速め
    // MARK: v5.0.89 各段の「説明」で開く文(前は画面に出しっぱなしだった説明)

    private var inputHelp: String {
        "図面全体を真上から撮ってください。数字が小さい図面は、部分のアップ写真を足すと精度が上がります(最大4枚)。以前に抜いた実物の板の写真があれば一緒に入れると、板の分け方が正確になります。\n「連続で撮る」は 1枚 = 図面1件。"
        + (inAppAIOn ? "撮った順に自動で読み取ります。" : "撮りためて、3件ずつClaudeで読みます。")
        + "\n「見本で試す」は、撮らなくても見本の図面で試せます。"
    }

    private var kindHelp: String {
        "図面の種類(平板・曲げ板・組立品)を選びます。前回選んだものを覚えています。\n前提の欄には、わかっていること(板厚・曲げの数・部品の数など)を1行に1つずつ書くと、より正確に読み取れます。空でも読めます。「定型文・見本・よく使う文」から選んで入れることもできます。\n組立品を選ぶと、「組立品の伝え方(例つき)」が出ます。"
    }

    private var readHelp: String {
        var t = readHint
        t += "\n読み取りを待たずに、次の図面を撮って押せます(順番待ちに入ります)。"
        if !inAppAIOn {
            t += "\n答えができたことは、Claude のアプリの通知で知らせます(Claude のアプリの設定 → 通知 →「返信」をオン。iPhoneの設定 → 通知 → Claude で「通知を許可」と「サウンド」をオン)。Claude のアプリを開いたまま見ている間は通知が出ないので、送ったら SHEET MASTER に戻って待ちます。マナーモード中は音が出ず、振動だけになります。"
        }
        return t
    }

    private var pasteHelp: String {
        "Claudeの答えをコピーして SHEET MASTER に戻ると、自動でペーストされて図面が作られます(送った写真も自動で付きます)。自動で取り込まれないときは「ペースト」を押してください。\n読み取りが合わないとき:\n1. 結果の画面で、違う部品の「指示して読み直す」に一言添えて読み直す\n2. それでも合わなければ、Claudeの同じチャットで違っている所を書いて送り、新しい答えをコピーしてもう一度「ペースト」を押す"
    }

    private var dxfHelp: String {
        "DXFは作った日ごとのフォルダにも入ります。1日〜2日分をためて、日付を選んで1通のメールでまとめて送れます。「探してまとめて送る」は、会社・材質・板厚・日付・図番などで探して送ります。\nパソコンからDXFの取り込み\n・メールで届いたとき: 添付をタップ → 共有ボタン →「SHEET MASTER」\n・ファイルにあるとき:「DXFを取り込む」で選ぶ(iCloud・OneDrive・Googleドライブも可)\n・複数のDXFはZIPにまとめると、1回で全部取り込めます\n「メール設定」で送り先とオン/オフを決めます。"
    }

    /// v5.0.89: ペーストは1つにまとめた。Claudeへ送った図面があれば、その写真を付けて取り込む
    @MainActor private func pastePressed(given: String? = nil) {
        hintsFocused = false
        pasteMessage = nil
        let center = ClaudeAutoCenter.shared
        if center.hasJob || center.hasBatch {
            guard let text = given ?? PasteGuide.shared.readClipboard() else {
                pasteMessage = "コピーされた文字がありません。Claudeの答え(JSON)をコピーしてから「ペースト」を押してください。"
                return
            }
            // v5.0.97: 送った図面の答えでなければ(前に送ったまま取り込まなかった図面の写真が残っているとき)、
            //  その写真は付けずに、①の写真か、選んだ・撮った写真を付ける
            if !text.contains("sheetmaster-batch"), let job = ClaudeAuto.pendingJob,
               !ClaudeAuto.answerMatches(text, job: job) {
                importFromClipboard(text)
                return
            }
            if let id = center.importAnswer(store: store, text: text) {
                openID = id
            } else {
                if center.message == AIAccessError.needPlan.localizedDescription { showPlan = true }
                // 知らせは④のボタンの下に出す
                pasteMessage = center.message
                center.message = nil
            }
            return
        }
        guard let text = given ?? PasteGuide.shared.readClipboard(),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            pasteMessage = "コピーされた文字がありません。Claudeの答え(JSON)をコピーしてから「ペースト」を押してください。"
            return
        }
        importFromClipboard(text)
    }

    /// v5.0.100: SHEET MASTER に戻ったとき、Claudeへ送った図面の答えがコピーされていれば、自動で取り込んで表示する。
    ///  ・Claudeへ送った図面(1件・まとめて)を待っているときだけ動く
    ///  ・コピーの中身が前と同じ(送ったときの指示文・前に取り込んだ答え)なら何もしない(changeCount で見分ける。確認は出ない)
    ///  ・答えらしくない文字(JSON が無い・指示文)なら何もしない。途中までのコピーは案内を出す
    ///  ・取り込めなかったときの知らせは「ペースト」の下に出す(ペーストのボタンは予備として残す)
    @MainActor private func autoImportOnReturn() {
        let center = ClaudeAutoCenter.shared
        guard center.hasJob || center.hasBatch else { return }
        let pb = UIPasteboard.general
        guard pb.hasStrings else { return }
        let count = pb.changeCount
        guard count != ClaudeAuto.sentChangeCount, count != ClaudeAuto.autoReadChangeCount else { return }
        ClaudeAuto.autoReadChangeCount = count
        guard let text = PasteGuide.shared.readClipboard(), text.contains("{"),
              !text.contains(Prompts.chatPromptMarker), !text.contains(ClaudeCorrection.marker) else { return }
        pastePressed(given: text)
    }

    private var readHint: String {
        if !inAppAIOn {
            return kind == .assembly
                ? "Claudeのアプリで読みます。組立品は1件ずつ送ってください。"
                : "Claudeのアプリで読みます。答えをコピーして SHEET MASTER に戻ると、自動でペーストされて図面が表示されます。"
        }
        switch kind {
        case .flat:
            return "読み取りに1〜2分かかります。"
        case .bent:
            return "読み取りに2〜3分かかります。"
        case .assembly:
            return "読み取りに2〜3分かかります。とても複雑な組立品は読み切れない所が出ることがあります。そのときは設定でアプリ内のAIをオフにし、「Claudeで読む」で読んでください。"
        }
    }

    // MARK: v4.2.6 コピーしたClaudeの答えから、すぐ図面を作る

    @MainActor private func importFromClipboard(_ text: String) {
        if text.contains(Prompts.chatPromptMarker) || text.contains(ClaudeCorrection.marker) {
            pasteMessage = "コピーされているのは指示文(または訂正文)です。Claudeの答えをコピーしてから「ペースト」を押してください。"
            return
        }
        // v5.0.96: 答えが出ている途中でコピーしたとき
        if PasteCheck.isCut(text) {
            pasteMessage = PasteCheck.cutMessage
            return
        }
        // v5.0.0: 無料の件数を使い切っていたら、プランの画面を出す
        guard PlanStore.shared.canCreateDrawing else {
            pasteMessage = AIAccessError.needPlan.localizedDescription
            showPlan = true
            return
        }
        do {
            let rec = try DrawingReader.importPasted(text)
            pasteMessage = nil
            // v5.0.91: 写真は必ず付ける。①に写真があればそれを自動で付け、無いときだけ写真を選ぶ・撮る
            pendingPasted = rec
            if !images.isEmpty {
                let photos = images
                finishPasted(with: photos)
                clearInput()
            } else {
                askPastePhoto = true
            }
        } catch {
            pasteMessage = error.localizedDescription
        }
    }

    /// v5.0.7: ペーストで作った図面を保存して、結果の画面を開く(写真があれば付ける)。2回呼ばれても1回だけ作る
    @MainActor private func finishPasted(with photos: [UIImage]) {
        guard var rec = pendingPasted else { return }
        pendingPasted = nil
        let names = photos.compactMap { store.storeImage($0) }
        // v5.0.91: 写真は必ず付ける。写真が無いまま(選ばずに閉じた・撮らなかった)なら作らない
        guard !names.isEmpty else {
            pasteMessage = "写真が付いていないので、取り込みをやめました。もう一度「ペースト」を押して、図面の写真を選ぶか撮ってください。"
            return
        }
        rec.imageFiles = names
        rec.aiSummary = Lessons.snapshot(rec, settings: store.settings)   // v5.0.64: お手本の比べる元
        store.upsert(rec)
        PlanStore.shared.countNewDrawing()
        openID = rec.id
    }

    /// v5.0.56: 端末の空きが少ない・アプリのデータが多いときに、写真の移動を案内する(3日に1回まで)
    private func checkStorage() {
        let now = Date().timeIntervalSince1970
        guard now - storageWarnAt > 3 * 86_400 else { return }
        guard let s = StorageCheck.status(store: store), StorageCheck.needsWarning(s) else { return }
        storageWarnAt = now
        storageWarning = StorageCheck.warningText(s)
    }


    /// v4.2.4: 選んだDXFファイルで、新しい図面を1件作って開く(材質・板厚はファイル名から分かれば入れる)
    @MainActor private func importDXF(_ result: Result<[URL], Error>) {
        dxfMessage = nil
        zipNote = nil
        // v5.0.0: 無料の件数を使い切っていたら、プランの画面を出す
        guard PlanStore.shared.canCreateDrawing else {
            dxfMessage = AIAccessError.needPlan.localizedDescription
            showPlan = true
            return
        }
        guard case .success(let picked) = result, !picked.isEmpty else {
            dxfMessage = "ファイルを選べませんでした"
            return
        }
        // v5.0.35: ZIPは中のDXFに広げる
        let expanded = ZipDXF.expand(picked)
        let urls = expanded.urls
        guard !urls.isEmpty else {
            dxfMessage = expanded.note ?? "DXFが見つかりませんでした"
            return
        }
        if let n = expanded.note { zipNote = n }
        // v5.0.15: 2つ以上なら、まとめるか分けるかを聞いてから取り込む
        if urls.count > 1 {
            pendingDXF = urls
            askDXFGrouping = true
            return
        }
        importDXFFiles(urls, separate: false)
    }

    /// v5.0.15: DXFを取り込む。separate なら1つずつ別の図面に、そうでなければ1つの図面の部品にまとめる
    @MainActor private func importDXFFiles(_ urls: [URL], separate: Bool) {
        dxfMessage = nil
        if separate {
            var made: [UUID] = []
            var failed: [String] = []
            for u in urls {
                guard PlanStore.shared.canCreateDrawing else {
                    dxfMessage = AIAccessError.needPlan.localizedDescription
                    showPlan = true
                    break
                }
                if let id = makeDXFDrawing([u], failed: &failed) { made.append(id) }
            }
            var msg: [String] = []
            if !made.isEmpty { msg.append("\(made.count)件の図面を取り込みました(下の一覧にあります)") }
            if !failed.isEmpty { msg.append("読み込めなかったファイル: " + failed.joined(separator: "、")) }
            if !msg.isEmpty { dxfMessage = msg.joined(separator: "\n") }
            if made.count == 1 { openID = made[0] }
            return
        }
        guard PlanStore.shared.canCreateDrawing else {
            dxfMessage = AIAccessError.needPlan.localizedDescription
            showPlan = true
            return
        }
        var failed: [String] = []
        if let id = makeDXFDrawing(urls, failed: &failed) {
            if !failed.isEmpty { dxfMessage = "読み込めなかったファイル: " + failed.joined(separator: "、") }
            openID = id
        } else {
            dxfMessage = "読み込めませんでした: " + failed.joined(separator: "、") + "(線・円弧・円・ポリラインのDXFに対応しています)"
        }
    }

    /// v5.0.15: 選んだDXFを部品にして、1件の図面を作る(作れなかったら nil)
    @MainActor private func makeDXFDrawing(_ urls: [URL], failed: inout [String]) -> UUID? {
        var rec = DrawingRecord()
        for u in urls {
            guard let saved = ImportedDXF.copyIn(u) else { failed.append(u.lastPathComponent); continue }
            guard DXFReader.load(ImportedDXF.url(saved)) != nil else {
                ImportedDXF.remove(saved)
                failed.append(u.lastPathComponent)
                continue
            }
            let base = u.deletingPathExtension().lastPathComponent
            let g = ImportedDXF.guess(from: base)
            var p = Part()
            p.partKey = PartOps.newKey(rec)
            p.name = base
            p.material = g.material ?? ""
            p.thickness = g.thickness
            p.thicknessSource = g.thickness == nil ? "unknown" : "user"
            p.quantity = g.quantity ?? 1
            p.process = .laser
            p.include = true
            p.addedBy = "user"
            p.importedDXF = saved
            p.importedName = u.lastPathComponent
            rec.parts.append(p)
        }
        guard !rec.parts.isEmpty else { return nil }
        rec.title = rec.parts.count == 1 ? rec.parts[0].name : "取り込んだDXF(\(rec.parts.count)件)"
        // 写真が無いので、AIで読み直す種類の切り替えは出さない(組立品と同じ扱い)
        rec.readKind = ReadKind.assembly.rawValue
        rec.analysis = "パソコンで作ったDXFを取り込んで作成"
        rec.appVersion = AppInfo.version
        store.upsert(rec)
        PlanStore.shared.countNewDrawing()
        return rec.id
    }

    /// v5.0.66: 「読み取る」の文字(読み取り中・順番待ちがあるときは、押すと順番待ちに入る)
    private var readButtonTitle: String {
        if !inAppAIOn { return "Claudeで読む" }   // v5.0.95:「」は外した
        let n = ReadQueue.shared.activeCount
        if running || n > 0 { return "読み取る(順番待ち \(n + (running ? 1 : 0))件)" }
        return "読み取る"
    }

    /// v5.0.67: 連続で撮る画面を開く(初めてなら、写真をAIに送る同意を先に聞く)
    @MainActor private func startContinuous() {
        errorText = nil
        guard PlanStore.shared.canCreateDrawing else {
            errorText = AIAccessError.needPlan.localizedDescription
            showPlan = true
            return
        }
        // v5.0.88: アプリ内のAIを使わないときは、AIへの送信の同意は要らない
        if !inAppAIOn { showContinuous = true; return }
        if PlanStore.shared.isTestBuild && !AIAccess.hasConsent {
            UserDefaults.standard.set(true, forKey: AIAccess.consentKey)
        }
        guard AIAccess.hasConsent else {
            pendingContinuous = true
            askQueueConsent = true
            return
        }
        showContinuous = true
    }

    /// v5.0.66: 何も読んでいなければすぐ読む。読み取り中なら順番待ちに入れる
    @MainActor private func readPressed() {
        hintsFocused = false
        guard !images.isEmpty else {
            errorText = "先に「① 図面を入れる」で、図面の写真を撮るか選んでください。"
            return
        }
        // v5.0.88: アプリ内のAIがオフ(初期値)なら、Claudeのアプリで読む(共有の画面で写真と指示文を送る)
        if !inAppAIOn {
            errorText = nil
            guard PlanStore.shared.canCreateDrawing else {
                errorText = AIAccessError.needPlan.localizedDescription
                showPlan = true
                return
            }
            PhotoTally.add(images.count)
            ClaudeAutoCenter.shared.prepare(images: images, hints: hints, kind: kind, store: store)
            clearInput()
            return
        }
        if running || ReadQueue.shared.activeCount > 0 {
            enqueue()
        } else {
            queueMessage = nil
            Task { await run() }
        }
    }

    /// v5.0.88: ①の写真・前提を空にする(Claudeに送ったあと、次の図面を撮れるように)
    @MainActor private func clearInput() {
        images = []
        picks = []
        hints = ""
    }

    /// v5.0.64: 今の写真を順番待ちに入れ、①を空にして次の図面を撮れるようにする
    @MainActor private func enqueue() {
        errorText = nil
        guard !images.isEmpty else {
            errorText = "先に「① 図面を入れる」で、図面の写真を撮るか選んでください。"
            return
        }
        // 待っている分も数えて、無料の件数を超えないか
        guard PlanStore.shared.canCreateDrawing else {
            errorText = AIAccessError.needPlan.localizedDescription
            showPlan = true
            return
        }
        if PlanStore.shared.isTestBuild && !AIAccess.hasConsent {
            UserDefaults.standard.set(true, forKey: AIAccess.consentKey)
        }
        guard AIAccess.hasConsent else {
            askQueueConsent = true
            return
        }
        if chimeOn { DoneChime.shared.requestPermission() }
        PhotoTally.add(images.count)   // v5.0.65: 今日・今月の分に足す
        ReadQueue.shared.add(images: images, kind: kind, hints: hints, store: store)
        queueMessage = "順番待ちに入れました。続けて次の図面を撮れます。"
        images = []
        picks = []
        hints = ""
    }

    @MainActor private func run() async {
        errorText = nil
        // v5.0.0: 無料の件数を使い切っていたら、プランの画面を出す
        guard PlanStore.shared.canCreateDrawing else {
            errorText = AIAccessError.needPlan.localizedDescription
            showPlan = true
            return
        }
        running = true
        // v3.9: 「読み取る」を押した写真の枚数を今月の分に足す(読み取りに失敗しても数える)
        PhotoTally.add(images.count)   // v5.0.65: 今日・今月の分に足す
        let keep = KeepAwake()
        keep.begin()
        ReadQueue.shared.directBusy = true   // v5.0.66: この読み取りが終わるまで順番待ちは待つ
        defer { running = false; ReadQueue.shared.directBusy = false; keep.end() }
        // v4.2: 別のアプリを見ている間に終わったとき用に、通知の許可を求めておく(初回だけ確認が出る)
        if chimeOn { DoneChime.shared.requestPermission() }
        // v5.0.0: Gemini はプラン中(またはテスト版)で、自分のキーがあるときだけ使う
        let useGemini = store.settings.provider == .gemini && PlanStore.shared.ownKeysAllowed
        // v5.0.12: テスト版では「図面の写真をAIに送ります」の確認を出さずに、すぐ読む
        //  (販売版は App Store の決まり(5.1.2)で、最初の1回だけ確認を出す)
        if PlanStore.shared.isTestBuild && !AIAccess.hasConsent {
            UserDefaults.standard.set(true, forKey: AIAccess.consentKey)
        }
        // v5.0.0: 自分のキー、または無料体験の受付(作者の中継サーバー)
        let claudeKey: String
        if useGemini {
            claudeKey = store.apiKey
        } else {
            do {
                claudeKey = try await AIAccess.claudeKey(store)
            } catch AIAccessError.needConsent {
                // 初めての読み取り: 同意を確かめてから読み直す
                askConsent = true
                return
            } catch {
                errorText = error.localizedDescription
                // v5.0.11: プランが無い・キーが無いときは、プランの画面(申し込み・キーの入力)を自動で開く
                if case AIAccessError.needPlan = error { showPlan = true }
                if case AIAccessError.needOwnKey = error { showPlan = true }
                DoneChime.shared.done(success: false)
                return
            }
        }
        // v5.0.66: 今の写真・種類・前提を控えて①を空にする(読み取り中に次の図面を撮れるように)
        let images = self.images
        let hints = self.hints
        let kind = self.kind
        self.images = []
        self.picks = []
        self.hints = ""
        var rec = DrawingRecord()
        rec.imageFiles = images.compactMap { store.storeImage($0) }
        // v4.4.7: 読み取りにかかった時間を測る(写真の準備からAIの答えまで)
        let started = Date()
        let reader = DrawingReader(apiKey: claudeKey, settings: store.settings)
        do {
            let result: DrawingRecord
            if useGemini {
                // v4.3.0: Google Gemini に1回だけ送って、全部の部品を読む(答えは sheetmaster-1 の JSON だけ)
                progressText = "Gemini で読み取り中…"
                let gem = GeminiReader(apiKey: store.geminiKey, model: store.settings.geminiModelID,
                                       effort: store.settings.geminiEffortID)
                let prepared = ImagePreprocessor.prepareSimple(images)
                var prompt = Prompts.chatPrompt(tapTable: store.settings.tapDrills, burring: store.settings.burringDrillsValue)
                prompt += "\n\n【作業者が選んだ図面の種類】" + kind.label
                let h = hints.trimmingCharacters(in: .whitespacesAndNewlines)
                if !h.isEmpty { prompt += "\n\n【作業者からの前提(最優先)】\n" + h }
                let id = rec.id
                let text = try await CostLedger.$drawingID.withValue(id) {
                    try await gem.read(images: prepared, prompt: prompt)
                }
                var r = try DrawingReader.importPasted(text)
                r.id = id
                r.imageFiles = rec.imageFiles
                r.hints = h.isEmpty ? nil : h
                r.analysis = "Gemini(\(gem.model))で読み取り"
                result = r
                store.upsert(result)
            } else {
                // v5.0.10: 平板・曲げ板・組立品のどれも「正確」(チャットと同じ指示文)で1回で読む。
                //  不正確なまま速く出すより、正確に出す方を優先(作者の判断)。平板だけ考える量を減らして速め
                result = try await reader.readChatStyle(kind: kind, images: images, into: rec, hints: hints,
                                                        fast: kind == .flat, previous: store.drawings) { text in progressText = text }
                store.upsert(result)
            }
            CostLedger.shared.addSeconds(Date().timeIntervalSince(started), for: result.id)
            PlanStore.shared.countNewDrawing()
            DoneChime.shared.done(success: true, title: result.title)
            // v5.0.66: 次の図面を撮っている途中・順番待ちがあるときは、結果を勝手に開かず一覧に載せる
            if self.images.isEmpty && ReadQueue.shared.activeCount == 0 {
                openID = result.id
            } else {
                ReadQueue.shared.addFinished(resultID: result.id, drawingNumber: result.drawingNumber, title: result.title)
                queueMessage = "1件読み終わりました。下の「順番待ち」の一覧から開けます。"
            }
        } catch {
            errorText = error.localizedDescription
            DoneChime.shared.done(success: false)
            // v5.0.66: 失敗したら、まだ次の写真を入れていなければ写真と前提を①に戻す(そのまま読み直せる)
            if self.images.isEmpty && ReadQueue.shared.activeCount == 0 {
                self.images = images
                if self.hints.isEmpty { self.hints = hints }
            }
            for f in rec.imageFiles { try? FileManager.default.removeItem(at: store.imagesDir.appendingPathComponent(f)) }
        }
    }
}

struct StepHeader: View {
    let number: Int
    let title: String
    var body: some View {
        HStack(spacing: 8) {
            // v3.9: 白い丸に赤い数字(アマダのロゴの色)
            // v5.0.1: 金色の丸にボルドーの数字
            Text("\(number)")
                .font(.system(.headline, design: .serif).weight(.heavy)).foregroundStyle(Theme.red)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Theme.goldGradient))
                .overlay(Circle().strokeBorder(LinearGradient(colors: [Color.white.opacity(0.7), .clear], startPoint: .top, endPoint: .center), lineWidth: 1))
                .shadow(color: .black.opacity(0.45), radius: 2, y: 2)
            Text(title).font(.title3.bold()).foregroundStyle(.white)
        }
    }
}

// MARK: - v5.0.102 組立品の伝え方(折りたたみ)

/// 種類で「組立品」を選んだときだけ、②に出す。使う人は板金に詳しいので、
/// 板の分け方を最初に伝える書き方と、答えが違ったときの直し方を例で見せる
struct AssemblyGuide: View {
    @Binding var hints: String
    @State private var open = false
    @State private var added = false

    /// ひな形の書きこむ所。これが残っている行は Claude に送らない
    static let blank = "＿＿"

    static let template = """
板は全部で＿＿枚
1枚目(曲げでつながる面): ＿＿
2枚目(曲げでつながる面): ＿＿
3枚目(曲げでつながる面): ＿＿
別の板として溶接する所: ＿＿
図面で分かりにくい寸法: ＿＿
入れない物(別図面の板・購入品): ＿＿
"""

    /// 書きこんでいない行を除いた前提
    static func filled(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .filter { !$0.contains(blank) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 14) {
                before
                AssemblyFixGuide()
                ending
            }
            .padding(.vertical, 6)
        } label: {
            Label("組立品の伝え方(例つき)", systemImage: "square.stack.3d.up")
                .font(.subheadline.bold())
                .foregroundStyle(Theme.goldText)
        }
        .tint(Theme.gold)
    }

    private var before: some View {
        VStack(alignment: .leading, spacing: 8) {
            GuideTitle(text: "1. 送る前に、板の分け方を伝える")
            GuideText(text: "組立品は「どの面が1枚の板か」で間違えやすいです。前提の欄に、板の枚数と、曲げでつながる面を書いてください。")
            GuideExample(text: "板は全部で3枚\n1枚目: 前板と左側板。前板の左の辺で曲げてつながる\n2枚目: 右側板。斜めの所も含めて曲げ2回の1枚\n3枚目: 天板。別の板で溶接\n底板は別の図面なので入れない")
            Button {
                let h = hints.trimmingCharacters(in: .whitespacesAndNewlines)
                hints = h.isEmpty ? Self.template : h + "\n" + Self.template
                added = true
            } label: {
                Label("ひな形を前提に入れる", systemImage: "text.badge.plus").font(.footnote.bold())
            }
            .buttonStyle(.smRaised)
            .disabled(hints.contains(Self.blank))
            if added {
                GuideText(text: "前提の欄の「＿＿」を書きかえてください。書かなかった行は送りません。")
            }
        }
    }

    private var ending: some View {
        VStack(alignment: .leading, spacing: 8) {
            GuideTitle(text: "3. Claudeの画面で選ぶAI")
            GuideText(text: "組立品は「Opus」がおすすめです。選べないときは「Sonnet」のままで大丈夫です。平板・曲げ板は「Sonnet」で読めます。")
        }
    }
}

/// 答えが違ったときの直し方(②の組立品の伝え方と、「数字で直す」の画面で使う)
struct AssemblyFixGuide: View {
    var numbered = true

    private struct Pair: Identifiable {
        let bad: String
        let good: String
        var id: String { good }
    }

    private let pairs: [Pair] = [
        Pair(bad: "板の分け方が違う", good: "部品1の前板と部品2の左側板は、曲げでつながった1枚。1つにまとめる"),
        Pair(bad: "板が足りない", good: "奥の上に 550×25 の平板が1枚足りない。足す"),
        Pair(bad: "余計な板がある", good: "部品4は無い。消す"),
        Pair(bad: "曲げがおかしい", good: "部品2の曲げは2回。下から310と451.4の所で、どちらも45°"),
        Pair(bad: "穴の位置が違う", good: "部品3のφ7は、左の端から50・275・500、手前の曲げの外側から25"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GuideTitle(text: (numbered ? "2. " : "") + "答えが違ったときの直し方")
            if numbered {
                GuideText(text: "結果の画面の「数字で直してClaudeに送り直す」を押し、違う所を書いて送ります。新しい答えをコピーして戻り、「出し直した答えをペーストして置き換える」を押します。")
            }
            GuideText(text: "「もう一度確かめて」だけでは直りにくいです。どの部品の、どこを、どうするかを書いてください。")
            ForEach(pairs) { p in
                VStack(alignment: .leading, spacing: 3) {
                    Label(p.bad, systemImage: "xmark").foregroundStyle(.secondary)
                    Label(p.good, systemImage: "checkmark").foregroundStyle(Theme.goldText)
                }
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
            }
            GuideText(text: "・直す順番は、板の分け方 → 大きさと曲げ → 穴\n・気づいた所は、1回にまとめて送る\n・2〜3回で合わなければ、残りは「確認・変更」で直す\n・最後は必ず、元の図面と見比べて確認する")
        }
    }
}

private struct GuideTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.subheadline.bold()).fixedSize(horizontal: false, vertical: true)
    }
}

private struct GuideText: View {
    let text: String
    var body: some View {
        Text(text).font(.footnote).foregroundStyle(Theme.goldText)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct GuideExample: View {
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("書き方の例").font(.caption.bold()).foregroundStyle(.secondary)
            Text(text).font(.footnote).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
    }
}

/// v5.0.89: 段の見出し(今までの番号の丸+題)と、右の「説明」ボタン。押すと説明が開く
struct StepRow: View {
    let number: Int
    let title: String
    let help: String
    var moreTitle: String? = nil
    var onMore: (() -> Void)? = nil
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                StepHeader(number: number, title: title)
                Spacer(minLength: 6)
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { open.toggle() }
                } label: {
                    Label(open ? "閉じる" : "説明", systemImage: open ? "chevron.up" : "info.circle")
                        .font(.caption.bold())
                        .lineLimit(1)
                }
                .buttonStyle(.smRaised)
            }
            if open {
                VStack(alignment: .leading, spacing: 6) {
                    Text(help)
                        .font(.footnote)
                        .foregroundStyle(Theme.goldText)
                        .fixedSize(horizontal: false, vertical: true)
                    if let moreTitle, let onMore {
                        Button(action: onMore) {
                            Label(moreTitle, systemImage: "questionmark.circle").font(.footnote.bold())
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .transition(.opacity)
            }
        }
    }
}

/// v3.5: 読み取り中の歯車。色付きで、常に回り続ける(時計で角度を決めるので、画面の更新に左右されない)
struct SpinningGear: View {
    var size: CGFloat = 24
    var color: Color = .red

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Image(systemName: "gearshape.fill")
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(color)
                .rotationEffect(.degrees((t * 240).truncatingRemainder(dividingBy: 360)))
        }
        .frame(width: size + 4, height: size + 4)
        .accessibilityLabel("読み取り中")
    }
}

// MARK: - v3.9 使い方(最初の画面の右上から開く)

struct HelpView: View {
    @Environment(\.dismiss) private var dismiss

    private struct Topic: Identifiable {
        let id = UUID()
        let title: String
        let icon: String
        let items: [String]
    }

    /// v5.0.8: 今の画面・機能に合わせて書き直した(プラン・2通りの読み方・ペースト後の写真・確認・メール・DXFの出し方)
    private let topics: [Topic] = [
        // v5.0.94: 最初の画面を ①〜⑤ の流れに作り直したのに合わせて書き直した
        Topic(title: "はじめに(最初の1回だけ)", icon: "gearshape", items: [
            "図面は Claude のアプリ(月額のプラン)で読みます。Claude のアプリを iPhone に入れて、ログインしておいてください",
            "図面は無料で\(PlanConfig.freeDrawings)件まで作れます。使い切ると、次に図面を作ろうとしたときにプランの画面が自動で開きます。月額\(PlanConfig.monthlyPriceText)か年額\(PlanConfig.yearlyPriceText)のプランを選んで購入します(右上の歯車 →「プラン」からも開けます)",
            "歯車 →「曲げ控除表」を確かめます。初期値はアマダ公表の伸び補正値(参考値)です。会社の曲げ控除表があれば、その数値に入れ替えて「仮マークをすべて外す」を押します。いらない行は右端のゴミ箱で消せます",
            "歯車 →「タップ下穴表」で下穴の径を確かめます(例: M3 → φ2.5)",
            "DXFをメールで送るときは、最初の画面の「⑤」の「メール設定」で送り先を登録します(いくつでも登録できます)",
            "各段の右の「説明」を押すと、その段の使い方が開きます(もう一度押すと閉じます)",
        ]),
        Topic(title: "最初の画面の流れ(上から順に)", icon: "list.number", items: [
            "① 図面を入れる: 図面を撮るか、写真を選びます",
            "② 種類と前提: 図面の種類(平板・曲げ板・組立品)を選び、わかっていることを書きます(空でもよい)",
            "③ Claudeで読む: 写真と指示文を Claude のアプリへ送ります",
            "④ 答えを取り込む: Claude の答えをコピーして SHEET MASTER に戻ると、自動でペーストされます(取り込まれないときは「ペースト」を押します)",
            "結果の画面で図面と見比べて確かめ、DXFを作ります",
            "⑤ DXFを送る・まとめる: 作ったDXFをメールで送る・探して送る・材質と板厚ごとにまとめる・パソコンのDXFを取り込む",
        ]),
        Topic(title: "① 図面を入れる", icon: "camera", items: [
            "「撮る」か「写真を選ぶ」で図面を入れます(1件の図面に最大4枚)。図面全体を真上から、影や光の反射が入らないように撮ります。数字が小さい所はアップの写真を足します",
            "以前に同じ品物を作ったことがあれば、抜いた実物の板の写真も一緒に入れると、板の分け方と形が正確になります",
            "「連続で撮る」は、1枚撮るごとに図面1件として「順番待ち」に入ります。10〜20枚まとめて撮っておけます(下の「連続で撮ったとき」へ)",
            "「見本で試す」で、撮らなくても見本の図面で試せます。その左に、今日読み取った写真の枚数が出ます",
        ]),
        Topic(title: "② 種類と前提", icon: "square.grid.3x1.below.line.grid.1x2", items: [
            "図面の種類を選びます: 平板(曲げなし・1枚)/曲げ板(曲げ部品・数枚まで)/組立品(部品がたくさん)。前回選んだものを覚えています",
            "前提の欄に、わかっていることを1行に1つずつ書きます(空でもよい)。例:「曲げは2カ所」「部品は2つ」",
            "「定型文・見本・よく使う文」を開くと、書き方の例を選んで入れられます。よく使う文は星を付けて登録できます",
            "入力が終わったら、キーボードの上の「完了」を押すか、画面を動かすとキーボードが下がります",
        ]),
        Topic(title: "③ Claudeで読む → ④ 答えを取り込む", icon: "sparkles", items: [
            "「③ Claudeで読む」を押します。送る先の一覧が出るので、Claude を選びます(写真と指示文が一緒に入っています)",
            "Claude のアプリで送信ボタン(上向きの矢印)を押します。答えが出るまで1〜3分待ちます。Claude は質問をせずに、最初の返事で JSON(データ)を出します",
            "答えが最後まで出終わってから(データの終わりの「```」が出てから)、答えの一番下のコピーのボタン(四角が2つ重なったマーク)を押します。答えが出ている途中で上の方に出るコピーを押すと、途中までしかコピーされず取り込めません。説明文ごとコピーして大丈夫です",
            "SHEET MASTER に戻ると、自動でペーストされて結果の画面が開きます(送った図面の写真も自動で付きます)。取り込まれないときは「④ 答えを取り込む」の「ペースト」を押します",
            "答えができたことを知らせてほしいときは、Claude のアプリの設定 → 通知 →「返信」をオンにし、iPhoneの設定 → 通知 → Claude で「通知を許可」と「サウンド」をオンにします。Claude に送ったら SHEET MASTER などほかの画面に移って待つと、答えができたときに Claude から通知(音)が届きます。Claude のアプリを開いて見ている間は通知が出ません。マナーモード中は音が出ず、振動だけになります",
            "答えが合わないときは、Claude の同じチャットで違っている所を書いて送り(例:「部品2の右の穴は左端から50」「曲げは2カ所」)、新しい答えをコピーしてもう一度「ペースト」を押します。結果の画面の「数字で直してClaudeに送り直す」も使えます",
            "初めて「ペースト」を押すと、iOSの「ペーストを許可」が出ます。iPhoneの「設定」→「アプリ」(一番下の方)→「SHEET MASTER」→「ほかのAppからペースト」→「許可」にすると出なくなります(確認が出たときの案内の「設定を開く」からも開けます)",
        ]),
        Topic(title: "連続で撮ったとき(順番待ち)", icon: "tray.full", items: [
            "「連続で撮る」で撮った図面は、最初の画面の「順番待ち・できた図面」に撮った順に並びます(図面が無いときは出ません)",
            "待っている図面は「変える」で、図面ごとに種類・前提を直せます",
            "「待っている図面をClaudeで読む」を押すと、上から3件ずつ(組立品は1件ずつ)まとめて Claude に送ります。1枚1枚を別の図面として読みます",
            "答えをコピーして戻り、「Claudeの答えをペーストして取り込む」を押すと、送った図面にそれぞれの写真が付いて、まとめて取り込まれます",
            "アプリを閉じると、待っている図面は消えます",
        ]),
        Topic(title: "アプリの中のAIで読む(設定でオンにしたときだけ)", icon: "camera.viewfinder", items: [
            "歯車 →「読み方」の「アプリの中のAIで読む」をオンにすると、③のボタンが「読み取る」に変わり、写真を入れて押すだけで読みます",
            "APIキーは歯車 →「Claude APIキー」に入れます",
            "読み取りには、平板で1〜2分、曲げ板・組立品で2〜3分かかります。終わるとアプリが控えめな音で知らせます。組立品は読み切れない所が出ることがあるので、Claude のアプリで読む方が正確です",
            "組立品のときは、先に部品の一覧が出ます。いらない部品は削除、足りない部品は「形から部品を作る」、1枚の板を曲げて作る部品は2つ以上選んで「1枚にまとめる」。よければ「この部品で展開を読む」を押します",
        ]),
        Topic(title: "パソコンで作ったDXFを取り込む", icon: "square.and.arrow.down", items: [
            "手入力でしか作れない複雑な板などは、パソコンで作ったDXFを取り込みます",
            "最初の画面の「⑤」の「DXFを取り込む」を押し、「ファイル」アプリ・iCloud・OneDrive・Googleドライブから DXF を選びます。2つ以上選ぶと「1つの図面にまとめる(同じ製品の部品)」か「1つずつ別の図面にする(違う製品)」かを聞かれます",
            "メールで届いたDXFは、添付をタップ → 共有ボタン →「SHEET MASTER」を選ぶと、そのまま1件の図面として取り込まれます",
            "取り込んだDXFは、形も中身も変えずにそのまま送られます",
            "複数のDXFは、パソコンでZIPにまとめて送ると1回で取り込めます(Windows 11: DXFを選んで右クリック →「ZIPファイルに圧縮する」/ Windows 10: 右クリック →「送る」→「圧縮(zip形式)フォルダー」)。ZIPはメールの添付をタップ → 共有ボタン →「SHEET MASTER」か、「DXFを取り込む」で選びます。中のDXFが2つ以上なら、まとめるか分けるかを聞かれます",
        ]),
        Topic(title: "結果を確かめてDXFを作る", icon: "checkmark.seal", items: [
            "部品ごとに、形と穴の位置の図が出ます。「図面と見比べる」で、図面の写真と並べて確かめます",
            "組立品の部品(外板など)のように、図面の中に同じ形の図が無い部品は、自動で重ねずに「図面の写真(全体)」と「出したデータ(全体)」を上下に並べて出します。寸法の数字は「確認・変更」で図面と1つずつ確かめます。表題欄など文字の多い所に重なったときは「要確認」になります",
            "オレンジの「確認・変更」を押します。板全体の欄と、穴などの1行ずつに確認のボタンがあります。違っている数値はその場で直します",
            "全部確かめたら、一番下の「すべて確認しました」を押します。全部の部品を確認するまで、DXFは作れません(確かめないまま間違ったDXFを作らないため)",
            "大きく違っているときは、「数字で直してClaudeに送り直す」で直してほしい所を伝えるか、Claude の同じチャットで伝えて、新しい答えをもう一度「ペースト」します",
            "「DXFファイルを作る」を押すと、iPhoneに自動で保存されます(「ファイル」アプリ → このiPhone内 → SHEET MASTER → DXF → 会社 → 素材 → 板厚。作った日ごとのフォルダにも入ります)",
            "メール送信をオンにしていると、「今送る/今は送らない」を聞かれます。「今は送らない」を選んでおけば、あとで日付ごとにまとめて送れます",
            "加工が終わった図面は、結果の画面の「加工済みにする」か、最初の画面の一覧で行を右へスワイプして印を付けます",
        ]),
        Topic(title: "⑤ DXFを送る・まとめる", icon: "tray.full", items: [
            "「日付ごとにまとめてメールで送る」: DXFは作った日ごとのフォルダにも入ります。1〜2日分をためて、日付を選んで1通のメールで送れます",
            "「DXFを探してまとめて送る」: 保存してあるDXFを、会社・素材・板厚・作った日・図番などの条件で探し、選んだものをまとめてメールやOneDrive・LINEなどで送れます。条件を変えて何回でも足せます",
            "「DXFを取り込む」: パソコンで作ったDXFを取り込みます(上の「パソコンで作ったDXFを取り込む」へ)",
            "「材質・板厚ごと」: 材質・板厚を選び、部品を選んで DXF をまとめて作ります。合計枚数も出ます",
            "「保存したDXF」: 作った DXF の形を見られます",
            "「メール設定」: メールの送り先(いくつでも)と、メール送信のオン・オフを決めます",
            "前に読んだ図面は、一番下の一覧の検索欄に図番・製番・品名・会社名のどれか1つ(一部だけでもよい)を入れると探せます。一覧は10件ずつ出て、「さらに10件表示」で続きが出ます",
            "いらない図面は、一覧の行を左へスワイプすると削除できます(写真も一緒に消えます)。加工済みの印は右へスワイプで付けます",
        ]),
        Topic(title: "容量が少なくなったら(写真をUSB・パソコンへ移す)", icon: "externaldrive", items: [
            "図面の写真は1件あたり数MBあり、使い続けると iPhone・iPad の容量を使います。空きが端末の全体の10%を切るか、このアプリのデータが全体の5%を超えると、最初の画面に「空きが少なくなっています」と案内が出ます(3日に1回まで)",
            "案内の「写真を移す」か、歯車 →「保存しているデータ」→「写真・DXFをUSB・パソコンへ移す」を開きます。今の空きと、写真・DXFの量が出ます",
            "「移す図面」で、30日・60日・90日より前、または すべて を選びます",
            "「① 写真とDXFを書き出す」を押すと、お使いの端末に合わせた保存先の選び方が出ます。次の画面で、左上の「<」(古いiOSでは下の「ブラウズ」)で「ブラウズ」の画面を出し、「場所」からUSBメモリ・OneDrive・Googleドライブを選んで、右上の「保存」を押します(「このiPhone内」に保存しても空きは増えません)。「SHEETMASTER_書き出し_日付」のフォルダに、図面ごとの写真・作ったDXF・一覧表(一覧.csv、Excelで開けます)が入ります",
            "USBメモリへ直接入れるとき: USB-Cの iPhone(15以降)・iPad はUSB-Cのメモリを挿して、保存先でUSBメモリを選びます。Lightningの iPhone(14以前)は「Lightning - USB 3カメラアダプタ」(Apple純正)が必要です。USBメモリは exFAT 形式のものを使います(NTFS形式には書き込めません)",
            "パソコンへ移すとき: 保存先で OneDrive か Googleドライブを選び、パソコンで同じ場所を開いて保存します。パソコンからUSBメモリへも入れられます",
            "書き出した先に写真が入っていることを確かめてから、「② 書き出した写真を消す」で iPhone・iPad の写真を消します。消えるのは写真だけで、図面の記録(数値・部品)とDXFは残ります。写真を消した図面は「図面と見比べる」が使えなくなります",
            "写真を戻すとき: 全部なら「③ 書き出した写真を戻す」、1件だけならその図面を開いて「写真を戻す」を押し、書き出した「SHEETMASTER_書き出し_日付」のフォルダを選んで「開く」を押します。写真が消えている図面にだけ戻ります(この版より前に書き出した写真は、日付と図番で探して戻します)",
        ]),
        Topic(title: "注意点", icon: "exclamationmark.triangle", items: [
            "AIの読み取りには推定が入ります。オレンジの「要確認」、赤の「必須」の所は、必ず図面と見比べて直してください",
            "板厚が決まっていない部品は DXF を作れません。「確認・変更」で板厚を入れてから作ります",
            "展開寸法は曲げ控除表の値で決まります。表が仮の値のままだと寸法がずれます",
            "会社名ごとにフォルダを分けて保存します。会社名が違うときや無いときは、DXFを作る画面で会社名を直して「この会社名で保存し直す」を押します",
            "同じ名前のファイルは上書きされます(古いデータは残りません)",
            "加工の前に、加工機のソフトで寸法を確かめ、必要なら試し切りをしてください",
            "今日読み取った写真の枚数は最初の画面の「① 図面を入れる」の下に、今月・先月の枚数は歯車 →「読み取り枚数」に出ます",
        ]),
        Topic(title: "データを送るときの注意", icon: "paperplane", items: [
            "最初の画面の「⑤」の「DXFを探してまとめて送る」から、OneDrive・Googleドライブ・メール・LINEなどを選べます",
            "iPhoneの「メール」アプリなら DXF のまま添付できます。Gmailアプリでは添付できないことがあるので、「ファイル」アプリでファイルかフォルダを長押し →「圧縮」→ できた ZIP を添付します",
            "会社のパソコンでは、送った先(OneDrive・Googleドライブ・メールなど)から DXF を取り出します。USBメモリで運んでもかまいません",
            "会社のパソコンでは、ZIPを右クリック →「すべて展開」してから使います",
            "アマダのソフトで DXF を読み込み、割付と加工条件を設定します",
            "ファイル名は「材質_板厚_図番_部品_x枚数.dxf」。_x2 は2枚必要という意味。_MIRROR 付きは勝手違い(左右反転)",
            "DXFは古いソフトでも読める形式(R12)・単位mm・原点は左下・切る線は CUT レイヤーです。曲げ線は入りません(切る線と間違えて切られないため)",
            "歯車 →「DXF」→「読み込むソフト」は、ふだんは「国内大手」のままにします(アマダ・三菱・トルンプ・マザックなど)。読み込めない・線がつながらないと言われたときだけ「海外製・その他」に切り替えます",
            "図面は取引先の大切な情報です。送り先を間違えないようにしてください",
        ]),
    ]

    /// 番号を付けて順に読む項目(段取り)
    private func numbered(_ t: Topic) -> Bool {
        t.title == "最初の画面の流れ(上から順に)" || t.title.hasPrefix("③") || t.title == "結果を確かめてDXFを作る"
    }

    var body: some View {
        List {
            ForEach(topics) { t in
                Section {
                    ForEach(Array(t.items.enumerated()), id: \.offset) { pair in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(numbered(t) ? "\(pair.offset + 1)." : "・")
                                .font(.subheadline.bold().monospacedDigit())
                                .foregroundStyle(Theme.redText)
                            Text(pair.element).font(.subheadline)
                        }
                    }
                } header: {
                    Label(t.title, systemImage: t.icon).font(.headline).foregroundStyle(.white)
                }
            }
            // v5.0.19: 「会社のパソコンへの送り方」は上の「データを送るときの注意」にまとめ、バージョンは設定の画面だけにした
        }
        .smScreen()
        .navigationTitle("使い方")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("閉じる") { dismiss() }
            }
        }
    }
}


/// v4.0: 最初の画面の「これまでの図面」(検索欄・未加工/加工済み・10件ずつ表示)
struct DrawingListSections: View {
    @Environment(AppStore.self) private var store
    @Binding var searchText: String
    @Binding var pendingLimit: Int
    @Binding var doneLimit: Int

    var body: some View {
        Group {
            // v4.0: これまでの図面の検索(図番・製番・品名・会社名のどれか1つで絞り込む)
            if !store.drawings.isEmpty {
                Section {
                    HStack {
                        Image(systemName: "magnifyingglass")
                        TextField("図番・製番・品名・会社名で検索", text: $searchText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("検索をやめる")
                        }
                    }
                    // v4.0: 図面が100件を超えたら、容量の目安と整理のしかたを知らせる
                    if store.drawings.count > 100 {
                        Text("図面が\(store.drawings.count)件あります(写真など約\(store.storageMB())MB)。いらない図面は行を左へスワイプすると削除できます。")
                            .font(.caption)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .attention(.check)
                    }
                }
            }

            // v4.0: 未加工と加工済みに分けて表示。右へスワイプ(行の左端から)で加工済みの印を付ける/外す
            //  10件ずつ表示し、「さらに10件表示」で続きを出す
            let found = store.drawings.filter { Self.matches($0, searchText) }
            let pending = found.filter { $0.processed != true }
            let done = found.filter { $0.processed == true }
            let pendingShown = Array(pending.prefix(pendingLimit))
            let doneShown = Array(done.prefix(doneLimit))
            if !searchText.isEmpty && found.isEmpty {
                Section { Text("「\(searchText)」に当てはまる図面はありません").font(.footnote) }
            }
            if !pending.isEmpty {
                Section {
                    ForEach(pendingShown) { d in drawingRow(d) }
                        .onDelete { idx in
                            let targets = idx.map { pendingShown[$0] }
                            for d in targets { store.delete(d) }
                        }
                    if pending.count > pendingShown.count || pendingLimit > 10 {
                        moreButtons(rest: pending.count - pendingShown.count, expanded: pendingLimit > 10,
                                    more: { pendingLimit += 10 }, back: { pendingLimit = 10 })
                    }
                } header: {
                    Text("これまでの図面(未加工)\(pending.count)件")
                }
            }
            if !done.isEmpty {
                Section {
                    ForEach(doneShown) { d in drawingRow(d) }
                        .onDelete { idx in
                            let targets = idx.map { doneShown[$0] }
                            for d in targets { store.delete(d) }
                        }
                    if done.count > doneShown.count || doneLimit > 10 {
                        moreButtons(rest: done.count - doneShown.count, expanded: doneLimit > 10,
                                    more: { doneLimit += 10 }, back: { doneLimit = 10 })
                    }
                } header: {
                    Text("加工済み \(done.count)件")
                }
            }
        }
    }

    // MARK: v4.0 これまでの図面の1行(加工済みの印つき)

    @ViewBuilder
    private func drawingRow(_ d: DrawingRecord) -> some View {
        NavigationLink {
            ResultView(drawingID: d.id)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(d.title.isEmpty ? "(品名なし)" : d.title).font(.headline)
                Text(Self.subtitle(d))
                    .font(.caption).foregroundStyle(.secondary)
                if d.reviewPending == true {
                    Text("部品の確認中(展開はまだ)").font(.caption2.bold()).foregroundStyle(.orange)
                }
                if d.processed == true {
                    Text(Self.processedText(d))
                        .font(.caption2.bold()).foregroundStyle(.green)
                }
                AICostLine(drawingID: d.id, compact: true)   // v4.0.2
            }
        }
        .swipeActions(edge: .leading) {
            Button {
                if let i = store.drawings.firstIndex(where: { $0.id == d.id }) {
                    let on = store.drawings[i].processed != true
                    store.drawings[i].processed = on ? true : nil
                    store.drawings[i].processedAt = on ? Date() : nil
                    store.save()
                }
            } label: {
                Label(d.processed == true ? "未加工に戻す" : "加工済み", systemImage: "checkmark.seal")
            }
            .tint(.green)
        }
    }

    /// v4.0: 「さらに10件表示」のボタン
    /// v5.0.14: 隣に「最初の10件に戻る」(続きを出したあと、長くスクロールして戻らなくてよいように)
    private func moreButtons(rest: Int, expanded: Bool,
                             more: @escaping () -> Void, back: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            if rest > 0 {
                Button(action: more) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.down.circle.fill").font(.title3)
                        Text("さらに\(min(10, rest))件(残り\(rest)件)").font(.subheadline.bold())
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderless)
            }
            if expanded {
                Button(action: back) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.up.circle.fill").font(.title3)
                        Text("最初の10件に戻る").font(.subheadline.bold())
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderless)
            }
        }
    }

    /// v4.0: 検索。図番・製番・品名・会社名のどれかに、入れた文字が含まれていれば当てはまる。
    ///  全角・半角、大文字・小文字の違いは無視する。空白で区切ると、すべての言葉を含むものだけ
    static func matches(_ d: DrawingRecord, _ query: String) -> Bool {
        let words = normalize(query).split(whereSeparator: { $0 == " " || $0 == "　" }).map(String.init)
        guard !words.isEmpty else { return true }
        let target = normalize([d.drawingNumber, d.productNumber, d.title, d.company ?? ""].joined(separator: " "))
        return words.allSatisfy { target.contains($0) }
    }

    private static func normalize(_ s: String) -> String {
        let half = s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s
        return half.lowercased()
    }

    /// 行の2段目(図番・板の種類・製番)
    private static func subtitle(_ d: DrawingRecord) -> String {
        let n = d.parts.filter { $0.process == .laser }.count
        var t = "\(d.drawingNumber)  板 \(n)種類"
        if !d.productNumber.isEmpty { t += "  製番 \(d.productNumber)" }
        return t
    }

    /// 「加工済み 11/28」
    private static func processedText(_ d: DrawingRecord) -> String {
        guard let at = d.processedAt else { return "加工済み" }
        return "加工済み " + dayText(at)
    }

    private static func dayText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "M/d"
        return f.string(from: date)
    }

}

/// v4.1: 図面の種類を選ぶ3つのボタン
/// v5.0.20: 押す順の番号「2」付き。選んだものはボルドーに金の縁、選んでいないものは暗い地に細い縁(緑はやめた)
struct ReadKindPicker: View {
    @Binding var kindRaw: String
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(spacing: 8) {
            ForEach(ReadKind.allCases) { k in
                let on = kindRaw == k.rawValue
                Button {
                    kindRaw = k.rawValue
                } label: {
                    VStack(spacing: 4) {
                        StepBadge(text: "2", style: on ? .filled : .outline, size: 22)
                        Image(systemName: k.icon).font(.title3)
                        Text(k.label).font(.subheadline.bold())
                        Text(k.detail).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(on ? Theme.goldLight : Theme.goldText.opacity(0.7))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(on
                                  ? AnyShapeStyle(LinearGradient(colors: [Theme.tileTop, Theme.tileBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
                                  : AnyShapeStyle(Theme.tileDim))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(on ? Theme.gold : Theme.gold.opacity(0.3), lineWidth: on ? 2 : 1)
                    )
                    // v5.0.21: 立体感。選んだものは浮き上がり、選んでいないものは低い
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(LinearGradient(colors: [Color.white.opacity(on ? 0.18 : 0.08), Color.white.opacity(0.0)], startPoint: .top, endPoint: .center))
                            .padding(2)
                            .allowsHitTesting(false)
                    )
                    .smThickness(RoundedRectangle(cornerRadius: 14, style: .continuous),
                                 color: on ? Theme.tileEdge : Color.black.opacity(0.5), depth: on ? 5 : 2)
                    .shadow(color: .black.opacity(on ? 0.5 : 0.3), radius: on ? 6 : 2, y: on ? 5 : 2)
                    .contentShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.smPress)
                .opacity(enabled ? 1 : 0.5)
            }
        }
    }
}

// MARK: - v4.2 Claudeの答えを貼り付けて図面を作る

struct PasteImportSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// 作った図面の id を返す(閉じたあとで結果の画面を開く)
    let onDone: (UUID) -> Void
    @State private var text = ""
    @State private var pick: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var errorText: String?

    var body: some View {
        Form {
            Section {
                Button {
                    text = PasteGuide.shared.readClipboard() ?? ""
                    errorText = text.isEmpty ? "コピーした文字がありません。Claudeの答えをコピーしてから押してください" : nil
                } label: {
                    Label("コピーした答えを貼り付ける", systemImage: "doc.on.clipboard")
                }
                TextEditor(text: $text)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minHeight: 180)
            } header: {
                Text("Claudeの答え")
            } footer: {
                Text("説明文ごと貼り付けて大丈夫です。{ から } までのデータを読み取ります。")
            }
            Section {
                PhotosPicker(selection: $pick, matching: .images) {
                    Label(photo == nil ? "図面の写真を選ぶ(任意)" : "写真を選び直す", systemImage: "photo")
                }
                if let p = photo {
                    Image(uiImage: p).resizable().scaledToFit().frame(maxHeight: 160)
                }
            } footer: {
                Text("写真を付けると「元の図面を見る」で確かめられます。")
            }
            Section {
                Button {
                    make()
                } label: {
                    Text("取り込む").bold().frame(maxWidth: .infinity)
                }
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let e = errorText {
                    Text(e).foregroundStyle(.red).font(.footnote)
                }
            }
        }
        .navigationTitle("答えを貼り付けて作る")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
        }
        .onChange(of: pick) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: d) {
                    photo = img
                }
            }
        }
    }

    @MainActor private func make() {
        // v5.0.0: 無料の件数を使い切っていたら作らない
        guard PlanStore.shared.canCreateDrawing else {
            errorText = AIAccessError.needPlan.localizedDescription
            return
        }
        do {
            var rec = try DrawingReader.importPasted(text)
            if let p = photo, let name = store.storeImage(p) { rec.imageFiles = [name] }
            store.upsert(rec)
            PlanStore.shared.countNewDrawing()
            onDone(rec.id)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}


// MARK: - v5.0.1 トップ画面の名前と大きなボタン(ボルドー × ゴールド)

/// v5.0.21: 立体の金文字(1行)
struct EmbossedTitle: View {
    let text: String

    private func word() -> some View {
        Text(text)
            .font(.system(size: 46, weight: .black, design: .serif))
            .tracking(6)
    }

    var body: some View {
        ZStack {
            // 厚み: 濃い金茶を少しずつ右下へ重ねる(奥ほど暗い)
            ForEach((1...5).reversed(), id: \.self) { i in
                word()
                    .foregroundStyle(i >= 4 ? Theme.titleEdgeDark : Theme.titleEdge)
                    .offset(x: CGFloat(i) * 0.5, y: CGFloat(i) * 1.0)
            }
            // 表の面(金のグラデーション)
            word().foregroundStyle(Theme.goldGradient)
            // 上半分の光
            word().foregroundStyle(LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.0)],
                                                  startPoint: .top, endPoint: .center))
        }
        .shadow(color: .black.opacity(0.6), radius: 6, x: 2, y: 7)
    }
}

/// 「SHEET MASTER」(金色のセリフ体・2段)と、サブタイトル
struct HomeBrandHeader: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // v5.0.21: 金の板を彫り出したような立体の文字(下に厚み・上に光・濃い影)
            VStack(alignment: .leading, spacing: -6) {
                EmbossedTitle(text: "SHEET")
                EmbossedTitle(text: "MASTER")
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("SHEET MASTER")
            Rectangle()
                .fill(LinearGradient(colors: [Theme.gold, Theme.gold.opacity(0)], startPoint: .leading, endPoint: .trailing))
                // v5.0.22: 線を画面の半分くらいまで伸ばした
                .containerRelativeFrame(.horizontal) { w, _ in w * 0.5 }
                .frame(height: 2)
                .padding(.top, 14)
                .padding(.bottom, 12)
            Text("図面を、確かなデータに")
                .font(.system(size: 15, weight: .medium))
                .tracking(4)
                .foregroundStyle(Theme.goldText)
            Text("DRAWING TO PRECISION DXF")
                .font(.system(size: 10, weight: .medium))
                .tracking(4)
                .foregroundStyle(Theme.goldText.opacity(0.6))
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// v5.0.7: 横長の金色のボタンの中身(目立たせたいボタン用)
struct GoldWideButtonLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .semibold))
            Text(title)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .goldWideButton()
    }
}

extension View {
    /// v5.0.12: 金色の横長ボタンの見た目(見本から選ぶ・読み取る・指示文をコピー で同じ形・同じ大きさ)
    func goldWideButton() -> some View {
        self
            .font(.system(size: 18, weight: .heavy))
            .foregroundStyle(Theme.red)
            .frame(maxWidth: .infinity, minHeight: 58)
            .padding(.horizontal, 12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.goldGradient))
            // v5.0.21: 立体感(上半分の光・上の縁の光・下の金の厚み)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [Color.white.opacity(0.45), Color.white.opacity(0.0)], startPoint: .top, endPoint: .center))
                    .padding(2)
                    .allowsHitTesting(false)
            )
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.9), Theme.goldDeep.opacity(0.8)], startPoint: .top, endPoint: .bottom), lineWidth: 1.2))
            .smThickness(RoundedRectangle(cornerRadius: 16, style: .continuous), color: Theme.goldEdge, depth: 5)
            .shadow(color: .black.opacity(0.55), radius: 8, y: 7)
            .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}

extension View {
    /// v5.0.20: 金の縁だけの横長ボタン(見本から選ぶ・Claudeに送る指示文をコピー。本流ではない・任意のボタン)
    func goldOutlineButton() -> some View {
        self
            .font(.system(size: 17, weight: .heavy))
            .foregroundStyle(Theme.gold)
            .frame(maxWidth: .infinity, minHeight: 54)
            .padding(.horizontal, 12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [Theme.tileTop.opacity(0.55), Color.black.opacity(0.35)], startPoint: .top, endPoint: .bottom)))
            // v5.0.21: 立体感(上の縁の光・下の厚み・影)
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(LinearGradient(colors: [Theme.goldLight, Theme.gold, Theme.goldDeep], startPoint: .top, endPoint: .bottom), lineWidth: 1.4))
            .smThickness(RoundedRectangle(cornerRadius: 16, style: .continuous), color: Color.black.opacity(0.6), depth: 4)
            .shadow(color: .black.opacity(0.45), radius: 6, y: 5)
            .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}

/// v5.0.20: 押す順の番号の丸(1・2・3 と、別の方法の A・B)
struct StepBadge: View {
    enum Style { case filled, outline, onGold }
    let text: String
    var style: Style = .filled
    var size: CGFloat = 26

    var body: some View {
        Text(text)
            .font(.system(size: size * 0.55, weight: .heavy, design: .serif))
            .foregroundStyle(style == .filled ? Theme.red : (style == .onGold ? Theme.goldLight : Theme.gold))
            .frame(width: size, height: size)
            .background(
                Circle().fill(style == .filled ? AnyShapeStyle(Theme.goldGradient)
                              : (style == .onGold ? AnyShapeStyle(Theme.red) : AnyShapeStyle(Color.clear)))
            )
            .overlay(Circle().stroke(style == .outline ? Theme.gold : Color.clear, lineWidth: 1.2))
            // v5.0.21: 丸にも上の光と小さな影
            .overlay(Circle().strokeBorder(LinearGradient(colors: [Color.white.opacity(style == .outline ? 0.0 : 0.6), .clear], startPoint: .top, endPoint: .center), lineWidth: 1))
            .shadow(color: .black.opacity(style == .outline ? 0 : 0.4), radius: 1.5, y: 1.5)
    }
}

/// 大きな四角いボタンの中身(アイコンの下に文字。ボルドーに金の縁)
struct GoldTile: View {
    let title: String
    let systemImage: String
    /// v5.0.20: 左上に出す押す順の番号(無ければ出さない)
    var step: String? = nil
    /// v5.0.68: 横長の形(連続で撮る用)。アイコンを左に、説明を文字の下に出す
    var subtitle: String? = nil
    var wide = false
    /// v5.0.89: 縦の大きさ(3つ並べるときは少し低く。見た目は同じ)
    var height: CGFloat? = nil
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Group {
            if wide {
                HStack(spacing: 14) {
                    Image(systemName: systemImage)
                        .font(.system(size: 30, weight: .regular))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.system(size: 18, weight: .heavy))
                            .tracking(1)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        if let subtitle {
                            Text(subtitle)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.goldText)
                                .lineLimit(2)
                                .minimumScaleFactor(0.7)
                        }
                    }
                }
                .padding(.horizontal, 16)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: systemImage)
                        .font(.system(size: 34, weight: .regular))
                    Text(title)
                        .font(.system(size: 18, weight: .heavy))
                        .tracking(1)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        .foregroundStyle(Theme.goldLight)
        .frame(maxWidth: .infinity, minHeight: wide ? 88 : (height ?? 128))
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: [Theme.tileTop, Theme.tileBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Theme.gold, lineWidth: 1.5)
        )
        .overlay(
            // 上の縁に細い光(立体感)
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(LinearGradient(colors: [Theme.goldLight.opacity(0.35), .clear], startPoint: .top, endPoint: .center), lineWidth: 1)
                .padding(1.5)
        )
        .overlay(
            // v5.0.21: 上半分の光(立体感)
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.0)], startPoint: .top, endPoint: .center))
                .padding(2)
                .allowsHitTesting(false)
        )
        .overlay(alignment: .topLeading) {
            if let step { StepBadge(text: step, style: .filled).padding(10) }
        }
        .smThickness(RoundedRectangle(cornerRadius: 22, style: .continuous), color: Theme.tileEdge, depth: 6)
        .shadow(color: .black.opacity(0.55), radius: 12, y: 10)
        .opacity(enabled ? 1 : 0.45)
        .contentShape(RoundedRectangle(cornerRadius: 22))
    }
}


// MARK: - v5.0.12 Claudeのチャットで読む、くわしい手順(コピー・貼り付けに慣れていない人向け)

struct ChatGuideView: View {
    @Environment(\.dismiss) private var dismiss

    private let steps: [(String, String)] = [
        ("図面の写真を入れる", "「① 図面を入れる」で、図面を撮るか写真を選びます。"),
        ("Claudeで読む", "「③ Claudeで読む」を押します。送る先の一覧が出るので、Claude を選びます。写真と指示文が一緒に入ります。"),
        ("送る", "Claude のアプリで送信ボタン(上向きの矢印)を押します。答えが出るまで1〜3分待ちます。"),
        ("答えをコピーする", "答えが出終わったら、答えの下にあるコピーのボタン(四角が2つ重なったマーク)を押します。答えの全体がコピーされます。説明文が混ざっていても大丈夫です。"),
        ("SHEET MASTER に戻る(自動で取り込み)", "SHEET MASTER に戻ると、コピーした答えが自動でペーストされ、結果の画面が開きます。送った図面の写真も自動で付きます。取り込まれないときは「④ 答えを取り込む」の「ペースト」を押します。"),
    ]

    var body: some View {
        List {
            Section {
                ForEach(Array(steps.enumerated()), id: \.offset) { pair in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(pair.offset + 1)")
                            .font(.system(.headline, design: .serif).weight(.heavy))
                            .foregroundStyle(Theme.red)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Theme.goldGradient))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(pair.element.0).font(.headline)
                            Text(pair.element.1).font(.subheadline)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Claudeのチャットで読む手順").textCase(nil)
            }
            Section {
                Text("同じチャットの中で、違っている所を書いて送ります。\n例:「部品2の右の穴は、左端から50の位置です」「曲げは2カ所です」\n新しい答えが出たら、もう一度コピーして SHEET MASTER の「ペースト」を押します(新しい図面として作られます。前のものは一覧から左へスワイプで消せます)。")
                    .font(.subheadline)
            } header: {
                Text("答えが合わないとき").textCase(nil)
            }
        }
        .smScreen()
        .navigationTitle("くわしい手順")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("閉じる") { dismiss() } }
        }
    }
}

// MARK: - v5.0.85 Claudeで読む(写真と指示文を送る → 答えをペースト1回)
//  5.0.84 ではショートカットで全自動にしようとしたが、Claudeのショートカット(Claudeに質問する)は
//  文しか渡せず、図面の写真を渡せなかったため、共有の画面で送る形に作り直した。
//  流れ: 「Claudeで読む」→ 共有の画面で Claude を選ぶ(写真+指示文が入る)→ 送信 → 答えをコピー
//        → SHEET MASTER に戻ると「Claudeの答えをペーストして取り込む」が出ている → 押すだけ(写真は自動で付く)
//  APIを使わないので、AI代はかからない(利用者のClaudeの月額プランで読む)。

/// 送った図面(答えを取り込むまで覚えておく。アプリが裏で終了しても、写真と種類は残る)
struct ClaudeAutoJob: Codable {
    var id: UUID
    var kindRaw: String
    var imageFiles: [String]
    var created: Date
}

enum ClaudeAuto {
    private static let jobKey = "claudeAutoJob"
    /// v5.0.88: まとめてClaudeに送る図面の数の上限(多いと取り違え・後ろの図面の読み落としが増える)
    static let batchMax = 3

    /// v5.0.100: 送ったときにコピーした指示文の changeCount(戻ったときに、指示文を答えと取り違えないため)
    static var sentChangeCount: Int {
        get { UserDefaults.standard.integer(forKey: "claudeSentChangeCount") }
        set { UserDefaults.standard.set(newValue, forKey: "claudeSentChangeCount") }
    }
    /// v5.0.100: 自動で読んだ最後のコピーの changeCount(同じ答えを2回取り込まないため)
    static var autoReadChangeCount: Int {
        get { UserDefaults.standard.integer(forKey: "claudeAutoReadChangeCount") }
        set { UserDefaults.standard.set(newValue, forKey: "claudeAutoReadChangeCount") }
    }

    /// v5.0.97: 送った図面の受付番号(Claude に JSON の "job" へ書き写してもらい、写真を正しい答えに結び付ける)
    static func tag(_ id: UUID) -> String { "SM-" + String(id.uuidString.prefix(6)) }

    /// v5.0.97: この答えが、送った図面(job)の答えか。
    ///  受付番号が書いてあれば一致で判断。番号が無い答えは、送ってから3時間以内なら送った図面の答えとみなす。
    ///  (前に送ったまま取り込まなかった図面の写真が、別の図面の答えに付いてしまったため)
    static func answerMatches(_ text: String, job: ClaudeAutoJob) -> Bool {
        if text.contains(tag(job.id)) { return true }
        if text.range(of: #""job"\s*:\s*"SM-"#, options: .regularExpression) != nil { return false }
        return Date().timeIntervalSince(job.created) < 3 * 3600
    }

    static var pendingJob: ClaudeAutoJob? {
        get {
            guard let d = UserDefaults.standard.data(forKey: jobKey) else { return nil }
            return try? JSONDecoder().decode(ClaudeAutoJob.self, from: d)
        }
        set {
            if let v = newValue, let d = try? JSONEncoder().encode(v) {
                UserDefaults.standard.set(d, forKey: jobKey)
            } else {
                UserDefaults.standard.removeObject(forKey: jobKey)
            }
        }
    }

    /// Claudeに送る写真(長い辺 2400px・JPEG)。大きすぎると送れないことがあるため
    static func sendable(_ img: UIImage) -> UIImage {
        let maxSide: CGFloat = 2400
        let side = max(img.size.width, img.size.height)
        var out = img
        if side > maxSide {
            let scale = maxSide / side
            let size = CGSize(width: (img.size.width * scale).rounded(), height: (img.size.height * scale).rounded())
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            out = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                img.draw(in: CGRect(origin: .zero, size: size))
            }
        }
        if let d = out.jpegData(compressionQuality: 0.85), let j = UIImage(data: d) { return j }
        return out
    }

    /// 指示文(今までの「A 指示文をコピー」と同じ)+前提+返し方
    static func prompt(base: String, hints: String, tag: String? = nil) -> String {
        var p = base
        // v5.0.102: ひな形の、書きこんでいない行は送らない
        let h = AssemblyGuide.filled(hints)
        if !h.isEmpty {
            p += "\n\n【前提(作業者から。図面と合わない所は questions に書く)】\n" + h
        }
        p += "\n\n【返し方】\n答えはアプリに貼り付けて取り込みます。説明は短くし、最後に JSON を1つだけ返してください。"
        if let tag {
            // v5.0.97: 受付番号(写真を正しい答えに結び付ける)
            p += "\n\n【受付番号】\(tag)\nJSON の一番上の項目に \"job\": \"\(tag)\" を必ず書く(この番号で、送った写真と答えを結び付けます)。"
        }
        p += Prompts.copyNotice   // v5.0.96
        return p
    }
}

/// 「Claudeで読む」の状態
@MainActor
@Observable
final class ClaudeAutoCenter {
    static let shared = ClaudeAutoCenter()
    var message: String?
    var isError = false
    /// 答えを待っている図面があるか(ペーストのボタンを出す)
    var hasJob = ClaudeAuto.pendingJob != nil
    /// v5.0.88: まとめて送った順番待ちの図面(送った順)と、写真の番号 → 何件目の図面か
    var batchJobIDs: [UUID] = []
    private var batchPhotoOwner: [Int] = []
    var hasBatch: Bool { !batchJobIDs.isEmpty }
    /// 共有の画面に渡すもの
    var shareItems: [Any] = []
    var showShare = false

    /// 写真と指示文をそろえて、共有の画面を開く
    func prepare(images: [UIImage], hints: String, kind: ReadKind, store: AppStore) {
        message = nil
        isError = false
        // 前に送って取り込まなかった図面の写真は消す(端末の容量のため)
        if let old = ClaudeAuto.pendingJob {
            for f in old.imageFiles { try? FileManager.default.removeItem(at: store.imagesDir.appendingPathComponent(f)) }
        }
        let names = images.compactMap { store.storeImage($0) }
        let jobID = UUID()
        ClaudeAuto.pendingJob = ClaudeAutoJob(id: jobID, kindRaw: kind.rawValue, imageFiles: names, created: Date())
        hasJob = true
        let base = Prompts.chatPrompt(tapTable: store.settings.tapDrills, kind: kind, burring: store.settings.burringDrillsValue)
        let text = ClaudeAuto.prompt(base: base, hints: hints, tag: ClaudeAuto.tag(jobID))
        // 共有の画面で指示文が入らなかったときのために、指示文はコピーもしておく(Claudeの入力欄に貼れる)
        UIPasteboard.general.string = text
        ClaudeAuto.sentChangeCount = UIPasteboard.general.changeCount   // v5.0.100
        shareItems = [text as Any] + images.map { ClaudeAuto.sendable($0) as Any }
        showShare = true
    }

    /// 共有の画面が閉じたとき
    func shareFinished(completed: Bool) {
        showShare = false
        if completed {
            isError = false
            message = "Claudeで送信してください。答えが最後まで出たら答えの下のコピーのボタンを押し、SHEET MASTER に戻ると、自動でペーストされて図面が表示されます。"
        } else {
            isError = false
            message = "共有の画面を閉じました。もう一度「Claudeで読む」を押すか、Claudeのアプリで答えをコピーしてから「④ 答えを取り込む」の「ペースト」を押してください。(指示文はコピーしてあるので、Claudeの入力欄に貼り付けても送れます)"
        }
    }

    /// v5.0.88: 順番待ちの図面をまとめてClaudeに送る(最大3件。組立品は1件ずつ)
    func prepareBatch(store: AppStore) {
        message = nil
        isError = false
        let waiting = ReadQueue.shared.jobs.filter { $0.status == .waiting && !$0.images.isEmpty }
        guard let first = waiting.first else {
            fail("待っている図面がありません。")
            return
        }
        var picked: [ReadQueue.Job] = [first]
        if first.kind != .assembly {
            for j in waiting.dropFirst() where picked.count < ClaudeAuto.batchMax {
                if j.kind == .assembly { break }
                picked.append(j)
            }
        }
        // 前に送って取り込まなかった分は、待ちに戻す
        if !batchJobIDs.isEmpty { ReadQueue.shared.backToWaiting(batchJobIDs, note: nil) }
        var images: [UIImage] = []
        var owner: [Int] = []
        var assign: [(photos: [Int], kind: ReadKind, hints: String)] = []
        for (k, j) in picked.enumerated() {
            var nums: [Int] = []
            for img in j.images {
                images.append(img)
                owner.append(k)
                nums.append(images.count)
            }
            assign.append((nums, j.kind, AssemblyGuide.filled(j.hints)))
        }
        batchJobIDs = picked.map(\.id)
        batchPhotoOwner = owner
        hasJob = true
        let kind: ReadKind = picked.count == 1 ? picked[0].kind : .bent
        let base = Prompts.chatPrompt(tapTable: store.settings.tapDrills, kind: kind, burring: store.settings.burringDrillsValue)
        let text = Prompts.batchPrompt(base: base, drawings: assign) + Prompts.copyNotice   // v5.0.96
        UIPasteboard.general.string = text
        ClaudeAuto.sentChangeCount = UIPasteboard.general.changeCount   // v5.0.100
        ReadQueue.shared.markSentToClaude(batchJobIDs)
        shareItems = [text as Any] + images.map { ClaudeAuto.sendable($0) as Any }
        showShare = true
    }

    /// v5.0.88: まとめて送るのをやめる(図面は待ちに戻す)
    func cancelBatch() {
        ReadQueue.shared.backToWaiting(batchJobIDs, note: nil)
        batchJobIDs = []
        batchPhotoOwner = []
        hasJob = ClaudeAuto.pendingJob != nil
        message = nil
        isError = false
    }

    /// v5.0.88: まとめて読んだ答え(sheetmaster-batch)から、図面を件数分つくる
    private func importBatch(_ text: String, store: AppStore) {
        guard let s = text.firstIndex(of: "{"), let e = text.lastIndex(of: "}"), s < e,
              let data = String(text[s...e]).data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let drawings = root["drawings"] as? [[String: Any]], !drawings.isEmpty else {
            fail("まとめて読んだ答えを読み込めませんでした。答えが途中で切れているときは、Claudeに「続けて」と送り、最後まで出てからコピーしてください。")
            return
        }
        var made = 0
        var used = Set<UUID>()
        var errors: [String] = []
        for (k, d) in drawings.enumerated() {
            var idx = k
            if let photos = d["photos"] as? [Any], let p = photos.first.flatMap({ ($0 as? Int) ?? Int("\($0)") }),
               p >= 1, p <= batchPhotoOwner.count {
                idx = batchPhotoOwner[p - 1]
            }
            guard idx < batchJobIDs.count else { continue }
            let jobID = batchJobIDs[idx]
            guard !used.contains(jobID),
                  let job = ReadQueue.shared.jobs.first(where: { $0.id == jobID }) else { continue }
            guard PlanStore.shared.canCreateDrawing else {
                errors.append(AIAccessError.needPlan.localizedDescription)
                break
            }
            var one = d
            one["format"] = "sheetmaster-1"
            one.removeValue(forKey: "photos")
            guard JSONSerialization.isValidJSONObject(one),
                  let od = try? JSONSerialization.data(withJSONObject: one),
                  let os = String(data: od, encoding: .utf8) else { continue }
            do {
                var rec = try DrawingReader.importPasted(os)
                rec.imageFiles = job.images.compactMap { store.storeImage($0) }
                rec.aiSummary = Lessons.snapshot(rec, settings: store.settings)
                store.upsert(rec)
                PlanStore.shared.countNewDrawing()
                ReadQueue.shared.finishFromClaude(jobID, resultID: rec.id, drawingNumber: rec.drawingNumber, title: rec.title)
                used.insert(jobID)
                made += 1
            } catch {
                errors.append("図面\(k + 1): " + error.localizedDescription)
            }
        }
        let missing = batchJobIDs.filter { !used.contains($0) }
        if !missing.isEmpty {
            ReadQueue.shared.backToWaiting(missing, note: "Claudeの答えに入っていませんでした。もう一度送ってください")
        }
        batchJobIDs = []
        batchPhotoOwner = []
        hasJob = ClaudeAuto.pendingJob != nil
        if made > 0 { DoneChime.shared.done(success: true) }
        if errors.isEmpty && missing.isEmpty {
            isError = false
            message = "\(made)件の図面を作りました。下の「順番待ち・できた図面」から開けます。"
        } else {
            isError = true
            message = "\(made)件の図面を作りました。" + (missing.isEmpty ? "" : "\(missing.count)件は待ちに戻しました。") + errors.joined(separator: "\n")
        }
    }

    /// コピーした答えから図面を作る。作れたら、その図面のIDを返す
    func importAnswer(store: AppStore, text given: String? = nil) -> UUID? {
        guard let text = given ?? PasteGuide.shared.readClipboard(),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            fail("コピーされた文字がありません。Claudeの答えの下のコピーのボタンを押してから、もう一度押してください。")
            return nil
        }
        // v5.0.96: 答えが出ている途中でコピーしたとき
        if !text.contains(Prompts.chatPromptMarker) && !text.contains(ClaudeCorrection.marker) && PasteCheck.isCut(text) {
            fail(PasteCheck.cutMessage)
            return nil
        }
        // v5.0.88: まとめて読んだ答え
        if text.contains("sheetmaster-batch") && !text.contains(Prompts.chatPromptMarker) {
            importBatch(text, store: store)
            return nil
        }
        if text.contains(ClaudeCorrection.marker) || text.contains(Prompts.chatPromptMarker) {
            fail("コピーされているのは指示文(または訂正文)です。Claudeの答えをコピーしてから押してください。")
            return nil
        }
        guard PlanStore.shared.canCreateDrawing else {
            fail(AIAccessError.needPlan.localizedDescription)
            return nil
        }
        do {
            var rec = try DrawingReader.importPasted(text)
            if let job = ClaudeAuto.pendingJob { rec.imageFiles = job.imageFiles }
            rec.aiSummary = Lessons.snapshot(rec, settings: store.settings)
            store.upsert(rec)
            PlanStore.shared.countNewDrawing()
            ClaudeAuto.pendingJob = nil
            hasJob = hasBatch
            isError = false
            message = nil
            DoneChime.shared.done(success: true, title: rec.title)
            return rec.id
        } catch {
            fail(error.localizedDescription)
            return nil
        }
    }

    /// 送った図面を取り消す(写真も消す)
    func cancel(store: AppStore) {
        if let old = ClaudeAuto.pendingJob {
            for f in old.imageFiles { try? FileManager.default.removeItem(at: store.imagesDir.appendingPathComponent(f)) }
        }
        ClaudeAuto.pendingJob = nil
        hasJob = hasBatch
        isError = false
        message = nil
    }

    private func fail(_ text: String) {
        isError = true
        message = text
    }
}

/// 共有の画面(Claudeのアプリを選んで送る)
struct ClaudeShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    let onFinish: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.completionWithItemsHandler = { _, completed, _, _ in onFinish(completed) }
        return vc
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// 最初の画面の①の中に置く「Claudeで読む」のボタンと、答えを取り込むボタン
struct ClaudeAutoButton: View {
    @Environment(AppStore.self) private var store
    let images: [UIImage]
    let hints: String
    let kind: ReadKind
    @Binding var showPlan: Bool
    /// v5.0.88: 「Claudeで読む」の大きなボタンを出すか(アプリ内のAIがオフのときは③が同じ働きなので出さない)
    var showTile = true
    /// v5.0.89: 答えのペーストのボタンを出すか(最初の画面では④の「ペースト」1つにまとめた)
    var showPaste = true
    var onSent: () -> Void = {}
    let onImported: (UUID) -> Void
    @State private var localMessage: String?
    @State private var center = ClaudeAutoCenter.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showTile {
                Button { start() } label: {
                    GoldTile(title: "Claudeで読む", systemImage: "sparkles",
                             subtitle: "写真と指示文をClaudeに送り、答えはペースト1回で取り込みます", wide: true)
                }
                .buttonStyle(.smPress)
            }
            if center.hasJob && showPaste {
                Button {
                    if let id = center.importAnswer(store: store) {
                        onImported(id)
                    } else if center.message == AIAccessError.needPlan.localizedDescription {
                        showPlan = true
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "doc.on.clipboard")
                        Text("Claudeの答えをペーストして取り込む").lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .font(.subheadline.bold())
                    .foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(Capsule().fill(Theme.gold))
                }
                .buttonStyle(.borderless)
            }
            // v5.0.91: 「Claudeの答え待ち … 取り消す」の行は外した(送った写真は必ず自動で付くので、知らせる必要がない)
            if let m = localMessage ?? center.message {
                Text(m).font(.caption.bold())
                    .foregroundStyle(center.isError || localMessage != nil ? Color.orange : Theme.goldText)
            }
        }
        .padding(.vertical, 4)
    }

    private func start() {
        localMessage = nil
        guard !images.isEmpty else {
            localMessage = "先に「撮る」か「写真を選ぶ」で図面を入れてください。"
            return
        }
        guard PlanStore.shared.canCreateDrawing else {
            localMessage = AIAccessError.needPlan.localizedDescription
            showPlan = true
            return
        }
        center.prepare(images: images, hints: hints, kind: kind, store: store)
        onSent()
    }
}


/// v5.0.88: 共有の画面(Claudeへ送る)は、画面全体に付ける(一覧の行に付けると、行が画面の外にあるときに開かないため)
struct ClaudeShareHost: ViewModifier {
    @State private var center = ClaudeAutoCenter.shared
    func body(content: Content) -> some View {
        content.sheet(isPresented: $center.showShare) {
            ClaudeShareSheet(items: center.shareItems) { completed in
                Task { @MainActor in ClaudeAutoCenter.shared.shareFinished(completed: completed) }
            }
            .presentationDetents([.medium, .large])
        }
    }
}


// MARK: - v5.0.100 アプリに戻ったことを知らせる(最初の画面の式が重くなりすぎないよう、小さな部品に分けた)
struct ReturnWatcher: View {
    @Environment(\.scenePhase) private var scenePhase
    let onActive: @MainActor () -> Void
    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { onActive() }
            }
    }
}

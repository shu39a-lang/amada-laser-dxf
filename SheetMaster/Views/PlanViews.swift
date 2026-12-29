import SwiftUI
import AVKit
import StoreKit

// MARK: - v5.1.0 プラン(1週間の無料お試し → 月額・年額)

struct PlanView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var message: String?
    @State private var showManage = false
    /// シートで開いたときは「閉じる」を出す
    var showsClose = false

    private var plan: PlanStore { PlanStore.shared }

    var body: some View {
        List {
            statusSection
            if !plan.isSubscribed { featureSection }
            buySection
            if !plan.isSubscribed { flowSection }
            claudeSection
            Section {
                // v5.0.11: 日本語の利用規約・プライバシーポリシーをアプリの中で表示する
                NavigationLink("利用規約") { LegalTextView(title: "利用規約", sections: LegalText.terms) }
                NavigationLink("プライバシーポリシー") { LegalTextView(title: "プライバシーポリシー", sections: LegalText.privacy) }
                Link("Apple の使用許諾契約(日本語)", destination: PlanConfig.termsURL)
            } footer: {
                Text("Apple のページでは、「App Storeの追加条項」の中の「ライセンスアプリケーションのエンドユーザー使用許諾契約」をご覧ください。")
            }
        }
        .smScreen()
        .navigationTitle("プラン")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsClose {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
            }
        }
        .manageSubscriptionsSheet(isPresented: $showManage)
        .task {
            await plan.refresh()
            await plan.loadProducts()
        }
    }

    private var statusSection: some View {
        Section {
            Label(plan.statusText, systemImage: plan.isSubscribed ? "checkmark.seal.fill" : "gift.fill")
                .font(.headline)
            if let e = plan.expiresAt, plan.isSubscribed, plan.willRenew {
                Text(plan.inTrial
                     ? "無料のお試しは \(Self.dateText(e)) までです。その24時間前までに解約すれば、料金はかかりません。"
                     : "次の更新日: \(Self.dateText(e))")
                    .font(.footnote)
            }
        } header: {
            Text("いまの状態")
        }
    }

    private var featureSection: some View {
        Section {
            Label("図面の写真から、展開したDXFを作れます(件数の制限なし)", systemImage: "camera.viewfinder")
            Label("曲げ控除・タップ下穴の表から、展開寸法と下穴を計算します", systemImage: "ruler")
            Label("図面と見比べて、1か所ずつ確かめてから出せます", systemImage: "checkmark.seal")
            Label("会社・材質・板厚ごとに整理し、メールでまとめて送れます", systemImage: "tray.full")
        } header: {
            Text("プランでできること")
        }
        .font(.subheadline)
    }

    private var buySection: some View {
        Section {
            if plan.products.isEmpty {
                // 料金はいつでも見えるように(App Store から読み込めないときも)
                LabeledContent("月額プラン", value: PlanConfig.monthlyPriceText + " / 月")
                LabeledContent("年額プラン", value: PlanConfig.yearlyPriceText + " / 年")
                if let e = plan.productsError {
                    Text(e).font(.footnote).foregroundStyle(.orange)
                    Button("もう一度読み込む") { Task { await plan.loadProducts() } }
                } else {
                    HStack { ProgressView(); Text("プランを読み込み中…").font(.footnote) }
                }
            }
            ForEach(plan.products, id: \.id) { product in
                productButton(product)
            }
            if plan.purchasing { HStack { ProgressView(); Text("手続き中…").font(.footnote) } }
            if let message { Text(message).font(.footnote.bold()).foregroundStyle(.orange) }
            Button("購入を復元") { Task { message = await plan.restore() } }
            if plan.isSubscribed {
                Button("プランの変更・解約") { showManage = true }
            }
        } header: {
            Text(plan.isSubscribed ? "プラン" : "プランを選ぶ")
        } footer: {
            Text("無料のお試しが終わると、選んだプランの料金が Apple ID に請求され、同じ期間・同じ料金で自動で更新されます。お試しの終わり、または期間の終わりの24時間前までに解約すれば、次の料金はかかりません。解約は「プランの変更・解約」か、iPhone の「設定」→ 自分の名前 →「サブスクリプション」からいつでもできます。無料のお試しは、お一人さま1回です。")
        }
    }

    private func productButton(_ product: Product) -> some View {
        let current = plan.activeProductID == product.id
        let trial = plan.trialPeriodText(product)
        return Button {
            Task { message = await plan.purchase(product) }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(product.id == PlanConfig.yearlyID ? "年額プラン" : "月額プラン").font(.headline)
                    if current {
                        Text("ご利用中").font(.caption.bold()).foregroundStyle(.green)
                    } else if let trial {
                        Text("最初の\(trial)は無料。そのあと \(product.displayPrice) / \(unitText(product))")
                            .font(.caption.bold()).foregroundStyle(Theme.goldText)
                    }
                    if let s = savingText(product) {
                        Text(s).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(periodText(product)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(product.displayPrice).font(.title3.bold())
                    Text("/ " + unitText(product)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
        .disabled(plan.purchasing || current)
    }

    private var flowSection: some View {
        Section {
            if plan.trialAvailable {
                Text("1. 月額か年額のプランを選んで申し込みます。最初の\(PlanConfig.trialText)は無料です。")
                Text("2. \(PlanConfig.trialText)のあいだ、すべての機能を件数の制限なく使えます。")
                Text("3. お試しが終わる2日前に、通知でお知らせします(通知を許可した場合)。")
                Text("4. 合わなければ、お試しが終わる24時間前までに解約します。料金はかかりません。")
            }
            Text("プランがなくても、「見本で試す」と、前に作った図面を見る・直す・DXFを作る・メールで送ることは、いつでもできます。")
        } header: {
            Text("ご利用の流れ")
        }
        .font(.subheadline)
    }

    /// 図面を読むのに Claude のアプリが要ることを、申し込みの前に知らせる
    private var claudeSection: some View {
        Section {
            Text("図面は、Anthropic社の「Claude」のアプリで読みます。iPhone に Claude のアプリを入れて、ログインしておいてください。無料の登録でも読めますが、続けて読める回数には Claude 側の上限があります。")
                .font(.subheadline)
        } header: {
            Text("必要なもの")
        }
    }

    private static func dateText(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "yyyy年M月d日"
        return f.string(from: d)
    }

    /// 月額の12か月分と比べて、年額がいくら安いか(App Store の実際の料金で計算する)
    private func savingText(_ p: Product) -> String? {
        guard p.id == PlanConfig.yearlyID, let m = plan.monthly else { return nil }
        let diff = m.price * 12 - p.price
        guard diff > 0 else { return nil }
        return "月額で1年使うより \(diff.formatted(p.priceFormatStyle)) お得"
    }

    private func unitText(_ p: Product) -> String {
        p.id == PlanConfig.yearlyID ? "年" : "月"
    }

    private func periodText(_ p: Product) -> String {
        p.id == PlanConfig.yearlyID ? "1年ごとに自動更新" : "1か月ごとに自動更新"
    }
}

/// ホーム画面の上に出す、プランの状態(v5.0.1: 金の縁のカプセル)
struct PlanBanner: View {
    @Binding var showPlan: Bool
    private var plan: PlanStore { PlanStore.shared }

    /// 申し込み前と、お試しが終わる2日前から出す(通知を許可していない人にも分かるように)
    private var visible: Bool {
        if !plan.isSubscribed { return true }
        return plan.willRenew && (plan.trialDaysLeft ?? 99) <= TrialReminder.daysBefore
    }

    var body: some View {
        if visible {
            Button { showPlan = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: plan.trialAvailable ? "gift.fill" : "creditcard.fill")
                    Text(plan.statusText).font(.footnote.bold()).multilineTextAlignment(.leading)
                    Image(systemName: "chevron.right").font(.caption2.bold())
                }
                .foregroundStyle(Theme.goldText)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(Capsule().fill(Theme.gold.opacity(0.12)))
                .overlay(Capsule().stroke(Theme.gold.opacity(0.4), lineWidth: 1))
            }
            .buttonStyle(.smPress)
        }
    }
}


// MARK: - v5.1.1 はじめての案内(初めて開いたときに1回だけ。「使い方」からもう一度見られる)

@MainActor
@Observable
final class FirstGuide {
    static let shared = FirstGuide()
    nonisolated static let doneKey = "firstGuideDone"
    /// 案内の「見本で試す」が押された(最初の画面が受け取って、見本の画面を開く)
    var wantsSample = false
}

struct FirstGuideHost: ViewModifier {
    @AppStorage(FirstGuide.doneKey) private var done = false

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: Binding(get: { !done }, set: { if !$0 { done = true } })) {
            FirstGuideView(allowsSample: true) { sample in
                done = true
                guard sample else { return }
                Task { @MainActor in
                    // 案内が閉じきってから、見本の画面を開く(すぐ開くと出ないことがある)
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    FirstGuide.shared.wantsSample = true
                }
            }
        }
    }
}

struct FirstGuideView: View {
    var allowsSample = true
    /// 閉じるとき。true = 見本で試す
    let onClose: (Bool) -> Void
    @State private var page = 0

    private static let claudeURL = URL(string: "https://apps.apple.com/jp/app/claude-by-anthropic/id6473753684")!

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button(allowsSample ? "とばす" : "閉じる") { onClose(false) }
                    .font(.subheadline.bold())
                    .foregroundStyle(Theme.goldText)
                    .padding(16)
            }
            TabView(selection: $page) {
                first.tag(0)
                claude.tag(1)
                steps.tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            bottom
        }
        .background(Theme.backdrop.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    private var first: some View {
        guidePage(icon: "camera.viewfinder", title: "図面の写真から\nDXFを作ります") {
            guideText("板金の図面を撮ると、寸法を読み取って、レーザーやタレパンなどの板金加工で使うDXFファイルにします。")
            guideText("曲げのある板は、曲げ控除表を使って展開した形にします。")
        }
    }

    private var claude: some View {
        guidePage(icon: "sparkles", title: "Claude のアプリを\n用意します") {
            guideText("図面は「Claude」というAIのアプリで読みます。iPhone に入れて、ログインしておいてください。")
            guideText("無料の登録でも読めます。続けて読める回数には、Claude 側の上限があります。")
            Link(destination: Self.claudeURL) {
                Label("App Store で Claude を開く", systemImage: "arrow.down.app.fill")
                    .goldWideButton()
            }
            .padding(.top, 8)
        }
    }

    private var steps: some View {
        guidePage(icon: "list.number", title: "使い方は4つです") {
            stepLine(1, "図面を撮る")
            stepLine(2, "「Claudeで読む」を押して、Claude に送る")
            stepLine(3, "答えをコピーして、SHEET MASTER に戻る")
            stepLine(4, "図面と見比べて、DXFを作る")
            guideText("見本の図面なら、申し込みの前でも試せます。")
        }
    }

    private var bottom: some View {
        VStack(spacing: 12) {
            if page < 2 {
                Button { withAnimation { page += 1 } } label: { Text("次へ").goldWideButton() }
                    .buttonStyle(.smPress)
            } else {
                if allowsSample {
                    Button { onClose(true) } label: { Text("見本で試す").goldWideButton() }
                        .buttonStyle(.smPress)
                }
                Button(allowsSample ? "自分の図面ではじめる" : "閉じる") { onClose(false) }
                    .font(.headline)
                    .foregroundStyle(Theme.goldText)
                    .padding(.vertical, 6)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 20)
    }

    private func guidePage<C: View>(icon: String, title: String, @ViewBuilder content: () -> C) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: icon)
                    .font(.system(size: 60, weight: .light))
                    .foregroundStyle(Theme.goldGradient)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                Text(title)
                    .font(.system(.title, design: .serif).weight(.heavy))
                    .foregroundStyle(Theme.goldLight)
                content()
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 50)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func guideText(_ t: String) -> some View {
        Text(t).font(.body).foregroundStyle(.white.opacity(0.92)).lineSpacing(5)
    }

    private func stepLine(_ n: Int, _ t: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)").font(.title2.bold()).foregroundStyle(Theme.gold)
            Text(t).font(.body.bold()).foregroundStyle(.white)
        }
    }
}

// MARK: - v5.1.3 使い方の動画

enum GuideVideo: String, CaseIterable, Identifiable {
    case first = "guide_first"
    case buttons = "guide_buttons"

    var id: String { rawValue }
    var title: String { self == .first ? "はじめての使い方" : "ボタンの説明" }
    var detail: String { self == .first ? "撮ってからDXFを送るまで(約1分)" : "困ったときに見る(約2分)" }
    var url: URL? { Bundle.main.url(forResource: rawValue, withExtension: "mp4") }
}

struct GuideVideoRow: View {
    let video: GuideVideo

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "play.circle.fill").font(.title).foregroundStyle(Theme.gold)
            VStack(alignment: .leading, spacing: 2) {
                Text(video.title).font(.headline).foregroundStyle(.white)
                Text(video.detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct GuideVideoView: View {
    @Environment(\.dismiss) private var dismiss
    let video: GuideVideo
    @State private var player: AVPlayer?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let player {
                    VideoPlayer(player: player)
                } else {
                    Text("動画を開けませんでした。").foregroundStyle(.white)
                }
            }
            .navigationTitle(video.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("閉じる") { dismiss() } }
            }
        }
        .onAppear {
            guard player == nil, let url = video.url else { return }
            // マナーモードでも説明の声が聞こえるようにする
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            let p = AVPlayer(url: url)
            player = p
            p.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
            // 止めていたほかのアプリの音楽などを戻す
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

// MARK: - v5.0.11 利用規約・プライバシーポリシー(日本語。アプリの中で表示)

struct LegalTextView: View {
    let title: String
    let sections: [(String, String)]

    var body: some View {
        List {
            ForEach(Array(sections.enumerated()), id: \.offset) { pair in
                Section {
                    Text(pair.element.1).font(.subheadline)
                } header: {
                    if !pair.element.0.isEmpty {
                        Text(pair.element.0).font(.headline).foregroundStyle(.white).textCase(nil)
                    }
                }
            }
        }
        .smScreen()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

enum LegalText {
    static let terms: [(String, String)] = [
        ("", "この利用規約(以下「本規約」)は、SHEET MASTER(以下「本アプリ」)をお使いいただく条件を定めるものです。本アプリをダウンロード・利用した方(以下「利用者」)は、本規約に同意したものとみなします。"),
        ("第1条(本アプリの内容)", "本アプリは、板金の図面の写真などから、レーザーやタレパンなどの板金加工で使うDXFファイルを作るためのアプリです。AIによる読み取り、手入力による修正、DXFファイルの保存・送信などの機能があります。"),
        ("第2条(利用の許諾)", "作者は利用者に対し、利用者が所有または管理する Apple 製品の上で、本規約と App Store の利用規約に従って本アプリを使う、譲渡できない権利を許諾します。本アプリの著作権その他の権利は作者に帰属します。"),
        ("第3条(無料のお試し)", "はじめて有料プランに申し込む方は、最初の\(PlanConfig.trialText)を無料でお使いいただけます(お一人さま1回)。お試しが終わる24時間前までに解約すれば、料金はかかりません。解約しない場合は、お試しの終了後に、選んだプランの料金が請求されます。"),
        ("第4条(有料プラン)", "新しい図面を作るには、月額プラン(\(PlanConfig.monthlyPriceText))または年額プラン(\(PlanConfig.yearlyPriceText))へのお申し込みが必要です。料金は App Store に表示される金額(税込)です。\nお支払いは Apple ID に請求されます。期間が終わる24時間前までに解約しない限り、同じ期間・同じ料金で自動で更新されます。解約は iPhone の「設定」→ 自分の名前 →「サブスクリプション」からいつでもできます。期間の途中で解約しても、残りの期間の返金はありません(返金は Apple の定めに従います)。"),
        ("第5条(Claude のアプリの利用)", "図面の読み取りには、Anthropic 社の「Claude」のアプリを使います。利用者は、ご自身で Claude のアプリを用意し、同社の規約に従ってお使いください。Claude の利用回数の上限や料金は同社が定めるもので、本アプリの料金には含まれません。"),
        ("第6条(読み取り結果の確認)", "AIによる読み取りには推定が含まれ、誤りが出ることがあります。利用者は、DXFファイルを作る前に、必ず元の図面と見比べて寸法・形・穴の位置などを確認してください。加工の前には、加工機のソフトで寸法を確かめ、必要に応じて試し切りを行ってください。"),
        ("第7条(禁止事項)", "利用者は、次のことをしてはいけません。\n・法令や公序良俗に反する使い方\n・他人の権利(図面の著作権・秘密情報など)を侵す使い方\n・本アプリの解析・改変・再配布\n・本アプリの運営を妨げる行為"),
        ("第8条(免責)", "作者は、本アプリの読み取り結果やDXFファイルの正確さを保証しません。本アプリを使って作った製品の不良・材料の損失・作業のやり直しなど、本アプリの利用によって生じた損害について、作者の故意または重大な過失による場合を除き、責任を負いません。作者が責任を負う場合でも、その範囲は、損害が生じた月に利用者が本アプリに支払った金額を上限とします。"),
        ("第9条(内容の変更・提供の終了)", "作者は、本アプリの機能・料金・本規約の内容を変えること、または本アプリの提供を終えることがあります。大切な変更は、本アプリまたは App Store のページでお知らせします。"),
        ("第10条(Apple について)", "本規約は利用者と作者との間のものであり、Apple Inc. は本規約の当事者ではなく、本アプリやその内容について責任を負いません。本アプリの保守・サポートの責任は作者にあります。"),
        ("第11条(準拠法・管轄)", "本規約は日本の法律に従って解釈されます。本アプリに関する争いは、作者の所在地を管轄する裁判所を第一審の専属的な合意管轄裁判所とします。"),
        ("お問い合わせ", "App Store の本アプリのページにある「Appサポート」からお願いします。\n\n制定日: 2026年12月4日\n改定日: 2026年12月29日"),
    ]

    static let privacy: [(String, String)] = [
        ("", "SHEET MASTER(以下「本アプリ」)は、板金の図面の写真からレーザーやタレパンなどの板金加工で使うDXFファイルを作るアプリです。本アプリでの情報の扱いを次のとおり定めます。"),
        ("1. 端末の中に保存する情報", "図面の写真、読み取った寸法・部品の情報、作ったDXFファイル、メールの送り先は、お使いの iPhone の中にだけ保存します。作者がこれらを集めることはありません。"),
        ("2. Claude のアプリへの受け渡し", "「Claudeで読む」を押すと、図面の写真と読み取りの指示を、iPhone の共有の画面で「Claude」のアプリ(Anthropic, PBC)に渡します。渡す先を選んで送信するのは利用者です。本アプリや作者が、図面をほかのサーバーに送ることはありません。\n・読み取りの指示には、前提の欄に書いた内容と、「お手本」がオンのときは、前に直した所の記録(会社名・図番・直した寸法など)が入ります。お手本は設定でオフにできます。\nClaude での情報の扱いは、Anthropic のプライバシーポリシーをご覧ください。"),
        ("3. コピーした文字の読み取り", "Claude の答えを取り込むため、コピーした文字を読みます。「ペースト」を押したときと、Claude に図面を送ったあと本アプリに戻ったときだけ読み、作者には送りません。"),
        ("4. 購入", "プランの購入・支払いは Apple の App Store で行われ、作者がクレジットカードなどの支払い情報を受け取ることはありません。"),
        ("5. 通知", "許可いただいた場合、無料のお試しが終わる前に iPhone の通知でお知らせします。通知は iPhone の中で予約し、そのために情報を外に送ることはありません。"),
        ("6. 広告・追跡", "本アプリは広告を表示せず、他社のアプリやウェブサイトをまたいで利用者を追跡しません。"),
        ("7. メール", "DXFをメールで送る機能は、iPhone の「メール」アプリの作成画面を開くだけで、送信は利用者が行います。作者がメールの内容を受け取ることはありません。"),
        ("8. 改定", "このポリシーを変えるときは、本アプリまたはこのページでお知らせします。"),
        ("お問い合わせ", "App Store の本アプリのページにある「Appサポート」からお願いします。\n\n制定日: 2026年12月2日\n改定日: 2026年12月29日"),
    ]
}

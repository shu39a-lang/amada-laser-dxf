import SwiftUI
import StoreKit

// MARK: - v5.0.0 プラン(月額・年額)と、Claude の APIキーの用意のしかた

struct PlanView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppStore.self) private var store
    @State private var message: String?
    /// v5.0.11: この画面でそのまま APIキーを入れられるように
    @State private var keyText = ""
    @State private var keySaved = false
    @State private var showManage = false
    /// シートで開いたときは「閉じる」を出す
    var showsClose = false

    private var plan: PlanStore { PlanStore.shared }

    var body: some View {
        List {
            Section {
                Label(plan.statusText, systemImage: plan.ownKeysAllowed ? "checkmark.seal.fill" : "gift.fill")
                    .font(.headline)
                if !plan.ownKeysAllowed, let r = plan.trialServerRemaining {
                    Text("無料の自動読み取り(読み直しを含む)の残り: \(r)回").font(.footnote)
                }
                // v5.0.11: プランに入ったのにキーがまだ無いとき
                if plan.isSubscribed && store.apiKey.isEmpty {
                    Text("お申し込みありがとうございます。続けて、下の「③ Claude のAPIキー」を用意して入れると、自動読み取りが使えます。")
                        .font(.footnote.bold()).foregroundStyle(.orange)
                }
                // テスト版は今まで通り、プランなしで使える(販売版の動きは App Store に出す前に確かめる)
            } header: {
                Text("いまの状態")
            }

            // v5.0.11: ご利用の流れ(無料 → プランの購入 → APIキーの購入)
            Section {
                Text("① ダウンロードは無料。最初の\(PlanConfig.freeDrawings)件の図面は無料で作れます(キーも不要)。")
                Text("② \(PlanConfig.freeDrawings)件を使い切ると、次に読み取ろうとしたときに、この画面が自動で開きます。")
                Text("③ 月額\(PlanConfig.monthlyPriceText)か年額\(PlanConfig.yearlyPriceText)のプランを選んで購入します。")
                Text("④ そのあと、Claude のAPIキーを購入して(Anthropic で前払い)、この画面の下に入れます。これで自動読み取りを件数の制限なく使えます。")
            } header: {
                Text("ご利用の流れ")
            } footer: {
                Text("Claudeのチャットで読む方法(「Claudeに送る指示文をコピー」)は、APIキーがなくてもプランの中で使えます。")
            }

            Section {
                if plan.products.isEmpty {
                    // v5.0.11: 料金はいつでも見えるように(App Store から読み込めないときも)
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
                    Button {
                        Task { message = await plan.purchase(product) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(product.displayName).font(.headline)
                                Text(periodText(product)).font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(product.displayPrice).font(.title3.bold())
                        }
                        .padding(.vertical, 4)
                    }
                    .disabled(plan.purchasing || plan.activeProductID == product.id)
                }
                if plan.purchasing { HStack { ProgressView(); Text("手続き中…").font(.footnote) } }
                if let message { Text(message).font(.footnote.bold()).foregroundStyle(.orange) }
                Button("購入を復元") { Task { message = await plan.restore() } }
                if plan.isSubscribed {
                    Button("プランの変更・解約") { showManage = true }
                }
            } header: {
                Text("② プランを選ぶ(月額\(PlanConfig.monthlyPriceText)・年額\(PlanConfig.yearlyPriceText))")
            } footer: {
                Text("プランに入ると、図面の取り込みと自動読み取りを件数の制限なく使えます。\nお支払いは Apple ID に請求されます。期間が終わる24時間前までに解約しない限り、同じ期間・同じ料金で自動で更新されます。解約は iPhone の「設定」→ 自分の名前 →「サブスクリプション」からいつでもできます。")
            }

            Section {
                Text("① パソコンかiPhoneで Anthropic のサイト(Claude Console)を開き、アカウントを作ります。")
                Text("② 「Billing(支払い)」でクレジットを入れます(使った分だけ減る前払いです)。")
                Text("③ 「API Keys」で新しいキーを作り、表示された sk-ant- で始まる文字をコピーします。")
                Text("④ 下の欄に貼り付けて「保存」を押します(設定の「Claude APIキー」と同じです)。")
                Link(destination: PlanConfig.anthropicConsoleURL) {
                    Label("Claude Console を開く", systemImage: "safari")
                }
                SecureField("sk-ant-…", text: $keyText)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(keySaved ? "保存しました" : "保存") {
                    store.apiKey = keyText.trimmingCharacters(in: .whitespacesAndNewlines)
                    keySaved = true
                }
                .disabled(keyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Text(store.apiKey.isEmpty ? "APIキー: 未設定" : "APIキー: 設定済み")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("③ 自動読み取りに使う Claude の APIキー")
            } footer: {
                Text("プラン中の自動読み取りは、ご自分の Anthropic アカウントのキーで行います。AIの利用料(1図面あたり数円〜数十円が目安)は Anthropic から直接請求され、このアプリの料金には含まれません。キーを入れなくても、「Claudeに送る指示文をコピー」でClaudeのチャットに読ませる方法や、手入力・パソコンで作ったDXFの取り込みは使えます。")
            }

            Section {
                Text("・無料で図面を\(PlanConfig.freeDrawings)件まで作れます(自動読み取り・チャットの答えの貼り付け・DXFの取り込みのどれでも1件)。")
                Text("・無料の間の自動読み取りは、ご自分のキーがなくても使えます。")
                Text("・プランがなくても、作った図面を見る・直す・DXFを作る・メールで送ることは、いつでもできます。")
            } header: {
                Text("無料でできること")
            }

            Section {
                // v5.0.11: 日本語の利用規約・プライバシーポリシーをアプリの中で表示する
                NavigationLink("利用規約") { LegalTextView(title: "利用規約", sections: LegalText.terms) }
                NavigationLink("プライバシーポリシー") { LegalTextView(title: "プライバシーポリシー", sections: LegalText.privacy) }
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
        .onAppear { keyText = store.apiKey }
        .task {
            await plan.refresh()
            if plan.products.isEmpty { await plan.loadProducts() }
        }
    }

    private func periodText(_ p: Product) -> String {
        guard let period = p.subscription?.subscriptionPeriod else { return "" }
        let unit: String
        switch period.unit {
        case .day: unit = "日"
        case .week: unit = "週"
        case .month: unit = "か月"
        case .year: unit = "年"
        @unknown default: unit = ""
        }
        return period.value == 1 && period.unit == .month ? "1か月ごとに自動更新"
            : period.value == 1 && period.unit == .year ? "1年ごとに自動更新"
            : "\(period.value)\(unit)ごとに自動更新"
    }
}

/// ホーム画面の上に出す、プランの状態(v5.0.1: 金の縁のカプセル)
struct PlanBanner: View {
    @Binding var showPlan: Bool
    private var plan: PlanStore { PlanStore.shared }

    var body: some View {
        if !plan.isSubscribed {
            Button { showPlan = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: plan.canCreateDrawing ? "gift.fill" : "exclamationmark.circle.fill")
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
        ("第1条(本アプリの内容)", "本アプリは、板金の図面の写真などから、レーザー加工用のDXFファイルを作るためのアプリです。AIによる読み取り、手入力による修正、DXFファイルの保存・送信などの機能があります。"),
        ("第2条(利用の許諾)", "作者は利用者に対し、利用者が所有または管理する Apple 製品の上で、本規約と App Store の利用規約に従って本アプリを使う、譲渡できない権利を許諾します。本アプリの著作権その他の権利は作者に帰属します。"),
        ("第3条(無料体験)", "最初の\(PlanConfig.freeDrawings)件の図面は無料で作れます。無料体験の内容・件数は、予告なく変えることがあります。"),
        ("第4条(有料プラン)", "無料の分を使い切ったあとは、月額プラン(\(PlanConfig.monthlyPriceText))または年額プラン(\(PlanConfig.yearlyPriceText))にお申し込みいただくことで、引き続きお使いいただけます。料金は App Store に表示される金額(税込)です。\nお支払いは Apple ID に請求されます。期間が終わる24時間前までに解約しない限り、同じ期間・同じ料金で自動で更新されます。解約は iPhone の「設定」→ 自分の名前 →「サブスクリプション」からいつでもできます。期間の途中で解約しても、残りの期間の返金はありません(返金は Apple の定めに従います)。"),
        ("第5条(AIの利用料とAPIキー)", "有料プランでの自動読み取りには、利用者ご自身が Anthropic 社から取得した Claude の APIキーが必要です。AIの利用料は Anthropic 社から利用者に直接請求され、本アプリの料金には含まれません。APIキーの取得・管理・利用料の支払いは、利用者の責任で行ってください。Anthropic 社のサービスの利用には、同社の規約が適用されます。"),
        ("第6条(読み取り結果の確認)", "AIによる読み取りには推定が含まれ、誤りが出ることがあります。利用者は、DXFファイルを作る前に、必ず元の図面と見比べて寸法・形・穴の位置などを確認してください。加工の前には、加工機のソフトで寸法を確かめ、必要に応じて試し切りを行ってください。"),
        ("第7条(禁止事項)", "利用者は、次のことをしてはいけません。\n・法令や公序良俗に反する使い方\n・他人の権利(図面の著作権・秘密情報など)を侵す使い方\n・本アプリの解析・改変・再配布\n・本アプリや中継サーバーに過度な負担をかける行為"),
        ("第8条(免責)", "作者は、本アプリの読み取り結果やDXFファイルの正確さを保証しません。本アプリを使って作った製品の不良・材料の損失・作業のやり直しなど、本アプリの利用によって生じた損害について、作者の故意または重大な過失による場合を除き、責任を負いません。作者が責任を負う場合でも、その範囲は、損害が生じた月に利用者が本アプリに支払った金額を上限とします。"),
        ("第9条(内容の変更・提供の終了)", "作者は、本アプリの機能・料金・本規約の内容を変えること、または本アプリの提供を終えることがあります。大切な変更は、本アプリまたは App Store のページでお知らせします。"),
        ("第10条(Apple について)", "本規約は利用者と作者との間のものであり、Apple Inc. は本規約の当事者ではなく、本アプリやその内容について責任を負いません。本アプリの保守・サポートの責任は作者にあります。"),
        ("第11条(準拠法・管轄)", "本規約は日本の法律に従って解釈されます。本アプリに関する争いは、作者の所在地を管轄する裁判所を第一審の専属的な合意管轄裁判所とします。"),
        ("お問い合わせ", "App Store の本アプリのページにある「Appサポート」からお願いします。\n\n制定日: 2026年12月4日"),
    ]

    static let privacy: [(String, String)] = [
        ("", "SHEET MASTER(以下「本アプリ」)は、板金の図面の写真からレーザー加工用のDXFファイルを作るアプリです。本アプリでの情報の扱いを次のとおり定めます。"),
        ("1. 端末の中に保存する情報", "図面の写真、読み取った寸法・部品の情報、作ったDXFファイル、メールの送り先、Claude のAPIキーは、お使いの iPhone の中にだけ保存します(APIキーは iPhone のキーチェーンに保存します)。作者がこれらを集めることはありません。"),
        ("2. AIへの送信(自動読み取り)", "自動読み取りを使うと、選んだ図面の写真と読み取りの指示を、Anthropic, PBC が提供するAI「Claude」に送ります。初めて読み取るときに確認し、同意いただいた場合だけ送ります。\n・無料体験の間は、作者が管理する中継サーバー(Google Cloud)を通して Claude に送ります。中継サーバーは写真や読み取り結果を保存しません。\n・プランをご利用の間は、利用者ご自身の APIキーで、iPhone から Anthropic に直接送ります。\nAnthropic での情報の扱いは、Anthropic のプライバシーポリシーをご覧ください。"),
        ("3. 無料体験の回数の記録", "無料体験の回数を数えるため、中継サーバーに、アプリが作った端末ごとの番号(個人を特定しない乱数)と使った回数を記録します。また、無料分を使い切った端末を見分けるため、Apple の DeviceCheck を使います。DeviceCheck は端末そのものの識別子を作者に渡しません。"),
        ("4. 購入", "プランの購入・支払いは Apple の App Store で行われ、作者がクレジットカードなどの支払い情報を受け取ることはありません。"),
        ("5. 広告・追跡", "本アプリは広告を表示せず、他社のアプリやウェブサイトをまたいで利用者を追跡しません。"),
        ("6. メール", "DXFをメールで送る機能は、iPhone の「メール」アプリの作成画面を開くだけで、送信は利用者が行います。作者がメールの内容を受け取ることはありません。"),
        ("7. 改定", "このポリシーを変えるときは、本アプリまたはこのページでお知らせします。"),
        ("お問い合わせ", "App Store の本アプリのページにある「Appサポート」からお願いします。\n\n制定日: 2026年12月2日"),
    ]
}

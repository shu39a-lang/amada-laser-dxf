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
                // v5.0.11: テスト版だけ。販売版と同じ動きを試す
                if plan.isTestBuild {
                    Toggle("販売版と同じ動きで試す(テスト版だけ)", isOn: Binding(
                        get: { plan.simulateSale }, set: { plan.simulateSale = $0 }))
                        .font(.footnote)
                    if plan.simulateSale {
                        Text("無料\(PlanConfig.freeDrawings)件 → 使い切ると次の読み取りでこの画面が開く、という販売版の動きになります。購入はテスト用(お金はかかりません)。無料の間は、設定に入れたキーで読みます。")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("無料の件数を0件に戻す(試し直す)") { plan.resetFreeForTest() }
                            .font(.footnote)
                    }
                }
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
                Link("利用規約(Apple 標準)", destination: PlanConfig.termsURL)
                Link("プライバシーポリシー", destination: PlanConfig.privacyURL)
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
            .buttonStyle(.plain)
        }
    }
}

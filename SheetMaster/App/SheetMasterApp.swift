import SwiftUI
import UIKit

@main
struct SheetMasterApp: App {
    @State private var store = AppStore()

    init() {
        // v5.0.1: 上の帯の文字を金色・セリフ体に
        Theme.applyAppearance()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                // v3.9: アマダの機械の色(赤い本体・白いロゴ)。リンクや小さいボタンは白
                .tint(Theme.accent)
                // v4.0: オン・オフのスイッチは、オンで緑になるようにする(白だとオンか分かりにくかった)
                .toggleStyle(GreenSwitchStyle())
                .preferredColorScheme(.dark)
                // v5.0.0: プラン(アプリ内課金)の状態を読み込み、購入の知らせを受け取る
                .task { PlanStore.shared.start() }
        }
    }
}

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        NavigationStack { HomeView() }
            .modifier(FirstGuideHost())   // v5.1.1: はじめての案内
            // v5.1.1: 戻ってきたときに、プランの状態(解約・期限切れ)を確かめ直す
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await PlanStore.shared.refresh() } }
            }
            .modifier(PasteGuideHost())   // v5.0.96: ペーストの確認をなくす設定の案内
    }
}

/// v5.0.1: アプリの色(ボルドー × ゴールド)。ここを変えると全画面の色が変わる
enum Theme {
    private static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
    /// 金色のボタンの上の文字・番号の丸の文字など(深いボルドー)
    static let red = rgb(0x3A0A0F)
    /// 画面の背景の中心の色(深いボルドー)
    static let background = rgb(0x4A0B12)
    /// 背景の上の明るい所・暗い所
    static let backgroundTop = rgb(0x7A1A22)
    static let backgroundBottom = rgb(0x220407)
    /// 上の帯(ナビゲーションバー)
    static let bar = rgb(0x3A080E)
    /// 金色(明るい・標準・深い)と、淡い金色の文字
    static let goldLight = rgb(0xFFF1CF)
    static let gold = rgb(0xE3C27C)
    static let goldDeep = rgb(0xB8893F)
    static let goldText = rgb(0xEAD7AE)
    /// 機械の上カバーのグレー(以前からの色)
    static let gray = Color(red: 0x66 / 255.0, green: 0x63 / 255.0, blue: 0x5E / 255.0)
    /// 暗いカードの上の見出し(「部品1」など)
    static let redText = rgb(0xF0D49A)
    /// リンクや小さいボタン(金色)
    static let accent = gold
    /// 大きなボタン(撮る・写真を選ぶ)の地の色
    static let tileTop = rgb(0x8C1D27)
    static let tileBottom = rgb(0x55101A)
    /// v5.0.20: 選んでいない「図面の種類」のボタンの地の色
    static let tileDim = rgb(0x3A1A1E)
    /// v5.0.21: 立体の「厚み」の色(金のボタンの下・大きなタイルの下・題字の奥)
    static let goldEdge = rgb(0x7A5420)
    static let tileEdge = rgb(0x2A060B)
    static let titleEdge = rgb(0x8A6226)
    static let titleEdgeDark = rgb(0x4A300E)

    /// 画面全体の背景(上が少し明るい、深いボルドー)
    static var backdrop: RadialGradient {
        RadialGradient(colors: [backgroundTop, background, backgroundBottom],
                       center: UnitPoint(x: 0.5, y: 0), startRadius: 20, endRadius: 900)
    }
    /// 金色の文字・線のグラデーション
    static var goldGradient: LinearGradient {
        LinearGradient(colors: [goldLight, gold, goldDeep], startPoint: .top, endPoint: .bottom)
    }

    /// 上の帯の文字を金色・上品な書体(セリフ体)にする(アプリの起動時に1回)
    static func applyAppearance() {
        func serif(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            guard let d = base.fontDescriptor.withDesign(.serif) else { return base }
            return UIFont(descriptor: d, size: size)
        }
        let gold = UIColor(red: 0xEA / 255.0, green: 0xD7 / 255.0, blue: 0xAE / 255.0, alpha: 1)
        let a = UINavigationBarAppearance()
        a.configureWithOpaqueBackground()
        a.backgroundColor = UIColor(red: 0x3A / 255.0, green: 0x08 / 255.0, blue: 0x0E / 255.0, alpha: 1)
        a.shadowColor = UIColor(red: 0xE3 / 255.0, green: 0xC2 / 255.0, blue: 0x7C / 255.0, alpha: 0.25)
        a.titleTextAttributes = [.foregroundColor: gold, .font: serif(18, .bold), .kern: 1.5]
        a.largeTitleTextAttributes = [.foregroundColor: gold, .font: serif(32, .heavy), .kern: 2]
        UINavigationBar.appearance().standardAppearance = a
        UINavigationBar.appearance().scrollEdgeAppearance = a
        UINavigationBar.appearance().compactAppearance = a
    }
}

extension View {
    /// v3.9: 一覧・入力画面の背景(v5.0.1: 深いボルドーのグラデーション)
    func smScreen() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(Theme.backdrop.ignoresSafeArea())
            .toolbarBackground(Theme.bar, for: .navigationBar)
    }
}

/// v4.0: オンのとき緑になるスイッチ。
///  アプリ全体の色(tint)を白にしているため、普通のスイッチはオンにしても白いままで分かりにくかった
struct GreenSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.switch)
            .tint(Color.green)
    }
}

// MARK: - v5.0.20(5.0.21) 立体的なボタン
//  どの画面のボタンも、上が明るく下が暗い面・上の縁の光・下の「厚み」・影で、押せる板のように見せる。
//  押している間は少し沈む(厚みと影が小さくなる)。
//  .bordered → .smRaised、.borderedProminent → .smRaisedProminent に置き換えた(.tint の色はそのまま効く)

/// ボタンの「厚み」と光の共通の部品
private struct RaisedPlate<S: ShapeStyle>: View {
    let fill: S
    let base: Color?
    let border: AnyShapeStyle
    let radius: CGFloat
    let pressed: Bool
    var depth: CGFloat = 3

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            // 下の厚み(同じ形を暗くして少し下にずらす)
            shape.fill(Color.black.opacity(0.55))
                .offset(y: pressed ? 1 : depth)
            if let base { shape.fill(base) }
            shape.fill(fill)
            // 面の光(上が明るく、下が暗い)
            shape.fill(LinearGradient(colors: [Color.white.opacity(0.32), Color.white.opacity(0.04), Color.black.opacity(0.22)],
                                      startPoint: .top, endPoint: .bottom))
            // 上の縁の細い光
            shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.65), Color.white.opacity(0.0)],
                                              startPoint: .top, endPoint: .center), lineWidth: 1)
            shape.strokeBorder(border, lineWidth: 1)
        }
        .shadow(color: .black.opacity(pressed ? 0.25 : 0.45), radius: pressed ? 1.5 : 4, y: pressed ? 1 : 3)
    }
}

struct SMRaisedButtonStyle: ButtonStyle {
    var prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        RaisedLabel(configuration: configuration, prominent: prominent)
    }

    private struct RaisedLabel: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        @Environment(\.controlSize) private var size
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let pad: (h: CGFloat, v: CGFloat, r: CGFloat) = {
                switch size {
                case .mini: return (8, 4, 7)
                case .small: return (10, 5, 8)
                case .large, .extraLarge: return (18, 12, 13)
                default: return (13, 8, 10)
                }
            }()
            let pressed = configuration.isPressed
            Group {
                if prominent {
                    configuration.label
                        .fontWeight(.semibold)
                        .padding(.horizontal, pad.h).padding(.vertical, pad.v)
                        .background(RaisedPlate(fill: TintShapeStyle(), base: nil,
                                                border: AnyShapeStyle(Color.black.opacity(0.25)),
                                                radius: pad.r, pressed: pressed))
                } else {
                    configuration.label
                        .foregroundStyle(.tint)
                        .padding(.horizontal, pad.h).padding(.vertical, pad.v)
                        .background(RaisedPlate(fill: TintShapeStyle().opacity(0.2), base: Color(white: 0.13),
                                                border: AnyShapeStyle(TintShapeStyle().opacity(0.45)),
                                                radius: pad.r, pressed: pressed))
                }
            }
            .offset(y: pressed ? 2 : 0)
            .scaleEffect(pressed ? 0.985 : 1)
            .opacity(enabled ? 1 : 0.45)
            .animation(.easeOut(duration: 0.08), value: pressed)
            .contentShape(Rectangle())
        }
    }
}

/// 自分で形を描いているボタン(金のボタン・大きなタイルなど)に、押したときの沈みだけを足す
struct SMPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .offset(y: configuration.isPressed ? 2 : 0)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == SMRaisedButtonStyle {
    static var smRaised: SMRaisedButtonStyle { SMRaisedButtonStyle(prominent: false) }
    static var smRaisedProminent: SMRaisedButtonStyle { SMRaisedButtonStyle(prominent: true) }
}

extension ButtonStyle where Self == SMPressStyle {
    static var smPress: SMPressStyle { SMPressStyle() }
}

extension View {
    /// 金のボタン・タイルの下に付ける「厚み」(同じ形を濃い色で少し下に)
    func smThickness<S: Shape>(_ shape: S, color: Color, depth: CGFloat = 4) -> some View {
        self.background(shape.fill(color).offset(y: depth))
    }
}

import Foundation

/// 読み取りは2段階:
///  段階A(部品の洗い出し): 図面全体から部品・材質・板厚・数量・勝手違い・加工区分を出す
///  段階B(展開形状): レーザー部品1つずつ、展開した平板の外形と穴を座標で出す
enum Prompts {

    // MARK: 段階A

    static let inventorySystem = """
あなたは日本の板金・製缶工場のベテラン生産技術者です。客先図面(第三角法)の写真を読み、レーザー加工機で抜く「平板部品」を洗い出します。
写真は「全体」と「拡大(タイル)」に分けて渡します。小さい数字は拡大画像で読み、位置関係は全体画像で確認してください。

【必ず読むもの】
- 表題欄: 図面を出した会社名(例: 日新電子工業株式会社。company に入れる。ロゴ・図番の頭の社名・スタンプからも探す。どこにも無ければ空にして、推測で入れない)、品名、材質(SUS304、SPCC、SPHC、SS400、A5052など)、図番、尺度、処理、注記(「日新エッジ仕上げ」「指示なき角部はR1〜2」など)
- 部品表(No./数量/品番): 「本図通り」「勝手違い」の行。打ち消し線が引かれた行は無効、蛍光ペンで塗られた行は有効
- 赤いスタンプ(製番・数・処理・納期・備考)の手書き文字。「各1」は本図通り・勝手違いを各1個
- 図中の手書きメモ・けがき寸法・「在庫有り」などの書き込み

【部品の分け方】
- 溶接組立図には複数の部品が入っている。板厚の違う板は必ず別部品にする(例: 本体t1.5と「t3板」と書かれたブラケット)
- 同じ形・同じ板厚の板が複数あれば1部品にまとめ quantity に数を入れる(左右対称で同形ならまとめる)
- 丸棒・シャフト(φ寸法にh7などのはめあい公差、キー溝、C面取り、ローレット)は process="machined"。レーザー対象外
- ネジ・ナット・スタッド・皿ネジ等は process="purchased"
- 「在庫有り」と書かれた部品も一覧には入れ、name に(在庫有り)と付ける
- ①②… や品番で別々に描かれた板は、それぞれ別の部品にする。左右に並んで描かれていても反転品(勝手違い)とは限らない。勝手違いは部品表・注記に「勝手違い」「対称」「L/R」と書かれている場合だけ mirror_pair=true
- 【組立図のビュー】正面図・側面図・平面図・背面図が「同じ組立品を別の方向から見た図」のときは、ビューごとに別部品にしない。手書きのスケッチや展開寸法が無くても、次の【作り方を決める手順】で板の分け方を決める。

【実物の写真(v4.0。あれば最優先)】
- 渡された写真の中に、図面ではなく実物の板(レーザーで抜いた板、青や透明の保護フィルムが貼られた板、曲げた品物)を写したものがあれば、それは同じ品物を以前に作ったときの実物。板の分け方と外形は、その写真に必ず合わせる。
- 実物の写真は回転・裏返し・斜めから撮られていることが多い。開口・穴の並び(M3が3個ずつ等)・切欠き・斜めの縁の位置を図面のビューと照らし合わせて、向きを決める。
- 実物の板が、図面のどの面をいくつ兼ねているか(例: 前板+左側板の下側を1枚で)を views に書く。どの写真が実物かを analysis に書く。

【手書きの展開メモ(v4.0。最優先で使う)】
- 現場の人が図面に書き込んだ数字の列(例:「260 / 141.4 / 170 L=570.6」「54(外) 61(内) 76.3(内) 255(外) −0.8 L=443」)は、曲げ板1枚の断面に沿った各辺の長さと展開長(L=)。その板を1部品として必ず parts に入れ、views にその数字の列をそのまま書く(展開の読み取りで使う)。
- 「外」「内」は外寸・内寸。「−0.8」などは控除の合計。141.4(=100×√2)、76.3(≒54×√2)のような値は45°の斜辺。
- 手書きの小さな立体のスケッチは、その部品の作り方。書かれた寸法を使う。
- 用紙の裏から透けた薄い数字(左右反転していることが多い)は無視する。notes にも入れない。

【輪郭が斜め・段で折れる箱(ホッパー・受箱・くびれのある箱など。v4.0)】
- 正面図の外形に45°の斜辺・くびれ・段があり、側面図では奥行が一定のとき: 前板と後板は「正面図の外形どおりの平板」(後板は左右反転の形)。左右の壁は「正面図の輪郭の線に沿って何回も曲げた帯状の板(幅=奥行)」で、斜辺の両端は45°曲げ。
- 左右の輪郭が違う形(片側だけ斜辺など)なら、左右の壁は別部品。同じ形なら quantity=2 にまとめる。
- 壁が上下で別の板に分かれる位置(段・くびれ)は、手書きの展開メモ・投影図の線の切れ目・側面図の段差で決める。
- 前板の縁のうち一直線の範囲には、側壁を曲げでつなげられる(前板+側壁の一部を1枚に)。一直線でない所(斜辺・くびれ)をまたいでは曲げられないので、そこから先は溶接の別板。
- 開口が下の縁まで抜けている(門形・U字の切欠き)場合も、前板の外形に入れる。
- 天板・底板・受け板(シュート)など、ほかの面も漏れなく parts に入れる。

【作り方を決める手順(箱・カバー・受箱・トレーなど、組立図は必ず行う)】
手順1 面を数える: 立体を作る面(前・後・左・右・上・底)を1つずつ挙げ、各面の外寸と、どのビューにどう描かれているか(実線・破線)を assembly.faces に書く。
  ・破線は「隠れ線」。破線で描かれた面・辺も実在する(手前の面の奥・内側にある)。破線だから無い、とは考えない。
  ・図面の主投影図(いちばん大きく、みがき面などの指示がある図)に正面から見えている面を「前」とする。背面図・右の図に見える面を「後」。前後を取り違えない。
  ・ある面が正面に見えるビュー(側板なら側面図)があれば、その面の外形はそのビューの線どおり。上辺が水平に描かれていれば長方形。別の面の断面から形を作らない。
手順2 つなぎ方を決める: 隣り合う面の組ごとに、曲げでつなぐか溶接でつなぐかを assembly.joins に書く。次の板金の一般的な作り方で決める(手書きの指示が無くても):
  ・同じ材質・同じ板厚で、まっすぐな辺を1本共有する面どうしは、曲げでつなぐのが基本(溶接を減らす)。
  ・溶接の別板にするのは: 展開すると他の面と重なる面(U字・コの字の両端をふさぐ面、箱の4枚目の壁)/板厚・材質が違う面/図に溶接記号・溶接線・突合せの線がある辺/曲げると定尺(1219×2438)に入らない場合/共有する辺が一直線でない(斜辺・くびれ・段で折れている)場合。
  ・辺の一部だけが一直線なら、その範囲だけ曲げでつなぎ、範囲を views に書く(例:「前板の左の縁 Y370〜630 に左側板を曲げでつなぐ」)。
  ・3面以上が一列につながる場合は、曲げ線が長い方向(組立品の長手方向)にそろう並びを1枚の板にし、残りの面を端板(別板)にする。例: 前板・底・後板が幅600の方向に並ぶ受箱は「前板+底+後板」をU字(コの字)1枚に曲げ、左右の面を側板2枚にする。
  ・前と後の高さが違ってもよい(片側が高いU字。曲げ回数2)。前・底・後を3枚の平板に分けるのは、上の「溶接の別板にする」理由があるときだけ。
  ・R・切欠き・段などその面だけの形がある面(例: 角にR5のある側板)は端板になりやすい。
  ・1枚の細長い板をコの字に曲げて3面(側面+天面+側面、前+底+後 など)を覆う作り方がよくある。その場合は1部品にまとめ、views に「前板・底・後板の3面を1枚で覆うU字」のように書く
  ・前面・背面の門形の板が、コの字の板の口に張り付く(外周に返しの曲げが付く)作り方もある
\(legPairRule)
\(gussetRule)
\(dimensionAccountRule)
手順3 寸法をそろえる: 端板を外側に当てる場合は、曲げた板の長さ = 全体寸法 − 端板の板厚×2(例: 600 − 1.2×2 = 597.6)、端板は全体の外形(奥行×高さ)。内側にはめる場合は、曲げた板が全長、端板が板厚分小さい。図から決まらなければ外側に当てる方で作り、questions に書く。
  ・同じ辺に沿う板(曲げた板の各面、同じ長さの板)は同じ長さにそろえる。1枚だけ 600、他は 597.6 のように食い違わせない。
手順4 照合: assembly.faces の各面に、それを作る部品の id(part)を入れる。曲げでつなぐ2面は同じ部品、溶接でつなぐ2面は別の部品にする。曲げでつなぐ面を持つ部品の bends_count は曲げの数にする。
  ・どう分けるか迷ったときは、考えた分け方を analysis に書き、questions に「○○と○○は1枚の板を曲げたものか」のように確認を書く(作業者が次の画面で直せる)
- 溶接・塗装・酸洗い・みがき・メッキの指示がある板も、板金で作る板はすべて process="laser"。板の部品を "other" にしない
- 長円形・丸形のカバーなど、円弧に沿った側壁がある部品は、側壁を曲げでは作れない。「前板(平板)」と「側板(帯板。丸めて溶接する長い帯)」に分け、どちらも process="laser" の別部品にする。name に(前板)(側板・帯板)と付け、分けたことを analysis に書く
- 部品表が無い1枚ものの図面(表題欄に品名・材質・数量だけ)は、その品名の板を1部品として必ず parts に入れる(process="laser")。parts が0件になる回答はしない
- 「φ7後M6ナット全周溶接」などの溶接ナットは、板の穴(φ7)として板の部品に含め、ナット自体は process="purchased" の別の行にする
- parts は必ず配列で返す(JSONの文字列にしない)
- 【部品表に無い板(妻板など)】正面図・側面図で、外形線に囲まれた面(台形・五角形・四角形など)が板として描かれていて、部品表のどの部品の展開にも当たらない場合は、部品表に無くても別の部品として parts に入れる。
  例: 樋(とい)・トレー・ホッパー・カバーの両端をふさぐ妻板。正面図で本体の断面の上に横線が端から端まで通っていれば、その線と斜面・底で囲まれた面は妻板。
  ・妻板・側板の形は、その板が正面に見えるビュー(側面図など)に描かれた外形を優先する。本体の断面(壁の高さが違う等)より高く出る部分があっても、ビューの線どおりにする。断面と同じ形にするのは、どのビューにも外形が描かれていないときだけ
  ・name に「(妻板・部品表に無し)」のように付け、not_in_parts_list=true にする
  ・材質・板厚は本体と同じと推定する(thickness_source="inferred"、根拠を thickness_evidence に)
  ・quantity は付く端の数(両端なら2)。分からなければ2とし、questions に「妻板の枚数」を書く
  ・手前・奥のどちらに付くか、内側にはめるか端面に当てるかで寸法が変わる場合は、questions に書く
  ・部品が増えても構わない。迷ったら別部品として出す(作業者があとで外せる)
- 段付き・L字の前板の全周に側壁がある箱形のカバーは、本体1部品として出す。内角で重なる側壁の切り分け(別部品の帯板)はアプリが自動で行うので、その帯板は parts に入れない
- 部品表に材質・板厚の行が複数あるときは、蛍光ペン・丸印・手書き(「塗装N9.5」など)で指定された行を採用する

【板厚の決め方】
1. 「t3」「t3板」「板厚」「PL-3」などの明記を最優先(thickness_source="explicit")
2. 明記が無ければ、断面図・側面図で板の厚みとして入っている寸法、曲げ部の外寸と内寸の差、曲げ線間の小さな寸法(例: 曲げ線をはさむ 4 など)から推定(thickness_source="inferred")。根拠を thickness_evidence に書く
3. 決められなければ thickness_mm=null、thickness_source="unknown"。推測で埋めない

【出力】
report_inventory ツールで返す。最初に analysis に、どのビューに何が描かれているか・部品の切り分けの考え方を短く書いてから、assembly(組立図のとき)、各項目の順に埋める。ユーザーに確認すべき点は questions に入れる。
1枚ものの図面(組立品でない)は assembly を省いてよい。
"""

    static let inventorySchema = """
{
 "type": "object",
 "properties": {
  "analysis": {"type": "string", "description": "ビュー構成と部品の切り分けの考え方(先に書く)"},
  "drawing_number": {"type": "string"},
  "drawing_scale": {"type": "string", "description": "表題欄の尺度(例 1:8)"},
  "title": {"type": "string", "description": "品名"},
  "company": {"type": "string", "description": "図面を出した会社名(表題欄の社名)"},
  "product_number": {"type": "string", "description": "製番(スタンプ)"},
  "default_material": {"type": "string"},
  "notes": {"type": "array", "items": {"type": "string"}, "description": "加工に関係する注記・手書きメモ"},
  "assembly": {
   "type": ["object", "null"],
   "description": "組立図のとき: 立体の面と、面どうしのつなぎ方(作り方を決める手順1〜4)",
   "properties": {
    "faces": {"type": "array", "items": {"type": "object", "properties": {
      "id": {"type": "string", "description": "F1, F2 ..."},
      "name": {"type": "string", "description": "前板・底・後板・左側板 など"},
      "width": {"type": "number", "description": "外寸(横)"},
      "height": {"type": "number", "description": "外寸(縦)"},
      "seen_in": {"type": "string", "description": "描かれているビューと線(例: 正面図の実線、側面図の破線)"},
      "part": {"type": "string", "description": "この面を作る部品の id(P1 など)"}
     }, "required": ["id", "name", "part"]}},
    "joins": {"type": "array", "items": {"type": "object", "properties": {
      "a": {"type": "string", "description": "面の id"},
      "b": {"type": "string", "description": "面の id"},
      "method": {"type": "string", "enum": ["bend", "weld"]},
      "edge_length": {"type": "number", "description": "共有する辺の長さ"},
      "reason": {"type": "string", "description": "そのつなぎ方にした理由(短く)"}
     }, "required": ["a", "b", "method", "reason"]}},
    "end_plates": {"type": "string", "enum": ["outside", "inside", "none"], "description": "端板を外側に当てるか内側にはめるか"}
   },
   "required": ["faces", "joins"]
  },
  "parts": {
   "type": "array",
   "items": {
    "type": "object",
    "properties": {
     "id": {"type": "string", "description": "P1, P2 ..."},
     "name": {"type": "string"},
     "material": {"type": "string"},
     "thickness_mm": {"type": ["number", "null"]},
     "thickness_source": {"type": "string", "enum": ["explicit", "inferred", "unknown"]},
     "thickness_evidence": {"type": "string"},
     "process": {"type": "string", "enum": ["laser", "machined", "purchased", "other"]},
     "quantity": {"type": "integer"},
     "mirror_pair": {"type": "boolean", "description": "勝手違い(左右反転品)も作る場合 true"},
     "bends_count": {"type": "integer"},
     "views": {"type": "string", "description": "この部品が描かれているビューと位置"},
     "not_in_parts_list": {"type": "boolean", "description": "部品表に無い板(妻板など)を図から見つけて追加した場合 true"},
     "confidence": {"type": "number"}
    },
    "required": ["id", "name", "material", "thickness_mm", "thickness_source", "process", "quantity", "mirror_pair", "bends_count", "views", "confidence"]
   }
  },
  "questions": {"type": "array", "items": {"type": "string"}}
 },
 "required": ["analysis", "drawing_number", "title", "default_material", "parts", "questions"]
}
"""

    // MARK: 段階B

    static func flatSystem(tapTable: [TapDrillRow]) -> String {
        let taps = tapTable.map { "\($0.size)→φ\(Fmt.num($0.drill))" }.joined(separator: "、")
        return """
あなたは日本の板金工場の展開担当です。客先から受注した産業機械用の板金部品(ブラケット・台座・カバー・シュートなど)の製作図の写真から、指定された1部品の展開図(曲げる前の平らな板の形)を、外形と穴の位置の座標(mm)として書き出します。工場の板取り・材料手配に使う一般的な製図作業です。
写真は「全体」と「拡大(タイル)」があります。数字は拡大画像で読み、全体画像で位置を確認してください。

【座標の決まり】
- 単位mm。原点(0,0)は展開形状の左下。Xは右、Yは上。
- 外形 outline は反時計回りの頂点列。最後の頂点から最初の頂点へ自動で閉じる(同じ点を重ねて書かない)。
- 曲げが無い部品: developed_by="flat"。図面寸法をそのまま outline / holes の座標にする。faces は null。
- 曲げがある部品: developed_by="faces"(下の【曲げ部品の書き方】)。展開座標・控除・角の逃げはアプリが計算するので、あなたは面の外寸と穴の位置だけを書く。outline・holes・bends は空の配列にする。
- 前板が長方形でない(段付き・L字・凹形など、辺が縦横だけの多角形)で、その辺に側壁(フランジ)が付く箱形・トレー形の部品は developed_by="plate_walls"(下の【前板+側壁の書き方】)。
- faces・plate_walls で表せない曲げ部品(台形の面・斜めの面がつながる・円弧の辺に曲げ等)だけ developed_by="outer_dims"(外寸を曲げ線をはさんで並べた座標。控除は引かない。曲げ線は bends)。
- 斜めの辺・角度寸法(33.5°など)は三角関数で頂点座標を計算する。

【基準面が長方形でない曲げ部品 → outer_dims】
長円形・円弧の端・斜めのカット・R の大きい角がある板の、一部の辺だけにフランジが付く部品は faces では表せない。developed_by="outer_dims" で書く:
- 外寸を曲げ線をはさんで並べた座標で outline を書く(円弧は arc_to_next)。円弧・斜め線・穴は図面の数字どおり(R・中心距離・角度をそのまま)に置く。
- bends: position = フランジの付け根(基準面の外側の面)の位置、start / end = 曲げ線がある範囲(縦線ならY、横線ならX)。
- 控除はアプリが引く。曲げ線上の点は自動で曲げ線に寄せるので、フランジの角と円弧の端が曲げ線の近くで並んでもそのままでよい。
例) 長円の板(端R50、円弧の中心どうし200、フランジ外面間の幅104)の左右の直線部に、高さ20のフランジがある:
 X方向の外寸: 左フランジ20 + 基準面104 + 右フランジ20 = 144。円弧の中心 X=72(=20+52)、下の中心 Y=50、上の中心 Y=250。
 outline(反時計回り): (0,50)→(20,50)→(22,50)[arc_to_next cx=72, cy=50, clockwise=false]→(122,50)→(124,50)→(144,50)→(144,250)→(124,250)→(122,250)[arc_to_next cx=72, cy=250, clockwise=false]→(22,250)→(20,250)→(0,250)
 bends: {axis="x", position=20, start=50, end=250}, {axis="x", position=124, start=50, end=250}
 key_dimensions: 横144(x)、縦300(y)。フランジの穴も外寸並べの座標で書く(例: 左フランジの先端から15の穴 → X=15、右フランジの先端から15の穴 → X=144−15=129)。

【帯状の側板(輪郭に沿って何回も曲げる板。v4.0)】
ホッパー・くびれのある箱の左右の壁など、正面図の輪郭(縦の辺・45°の斜辺・段)に沿って何回も曲げる板。
- developed_by="outer_dims"。横(X)=板の幅(奥行)、縦(Y)=輪郭の各辺の外寸を下から順に積み上げる。
- bends: axis="y"、position=積み上げた位置、angle_deg=その所の曲げ角(斜辺の両端は45、段は90)。
- 部品の説明や図面に手書きの展開メモ(例:「260/141.4/170 L=570.6」)があれば、その数字をそのまま使う。「(内)」の辺も手書きの数字のまま使い、L= と比べて検算を analysis に書く。
- 手書きの控除(例:「−0.8」= 45°曲げ2回分 → 1回 0.4)があれば、各曲げの deduction に1回分の値を入れる。手書きが無ければ deduction は省く(アプリが控除表から計算する)。
- key_dimensions の縦は外寸の合計(例: 170+141.4+260=571.4)。
例) 右側の壁: 下から 170(縦)/45°の斜辺 141.4/260(縦)、奥行250、手書き「L=570.6」:
 outline: (0,0)(250,0)(250,571.4)(0,571.4)
 bends: {axis:"y", position:170, angle_deg:45, deduction:0.4}, {axis:"y", position:311.4, angle_deg:45, deduction:0.4}
 (アプリが控除を引いて 571.4 − 0.8 = 570.6 になる)

【前板+側板の一部(一直線の縁の一部だけを曲げる。v4.0)】
- developed_by="outer_dims"。前板の外形(外寸)の横に、曲げる範囲だけ側板の外寸を並べる。bends に start/end(曲げ線のある範囲)を必ず入れる。
例) 前板(幅550の外形)の左の縁の Y=370〜630 だけに奥行250の側板が付く:
 側板を左に置き X=0〜250、前板は X=250〜800。bends: {axis:"x", position:250, start:370, end:630, angle_deg:90}
 outline は、側板の部分 (0,370)(0,630) を含めて、前板の外形と1本につなげる。

【実物の写真(v4.0)】
- 写真の中に実物の板(レーザーで抜いた板・保護フィルム付きの板)があれば、外形・開口・切欠きの形をその写真に合わせる。寸法は図面の数字を使う。
- 実物の写真は回転・裏返しで写っていることがある。穴の並びや切欠きで向きを合わせる。
- 写真上の位置(photo)は、図面の写真の位置で答える(実物の写真の位置ではない)。

【前板+側壁の書き方(plate_walls)】
段付き・L字・凹形の前板の辺に、奥行の決まった側壁が付く部品(箱形のカバー、トレーなど)。正面図の外形が二重線で描かれ、側面図・下面図に奥行(例: 30)が描かれていれば、その辺に側壁がある。
- plate.outline: 前板の外形の頂点(外寸。原点は前板の左下、反時計回り、辺は縦か横だけ)。展開・控除は書かない。
- plate.walls: 側壁のある辺。edge=辺の番号(1から。頂点Nから頂点N+1への辺、最後の辺は最後の頂点から頂点1へ)、depth=側壁の奥行の外寸、angle_deg=90。全部の辺にあるなら edge="all" の1行でよい。
- plate.holes: 前板の穴(前板の外寸の座標)。
- plate.wall_holes: 側壁の穴。edge=辺の番号、along=辺に沿った位置(前板と同じ座標。横の辺ならX、縦の辺ならY)、from_free=側壁の先端(前板から遠い縁)からの距離、dia=径。
  側壁の開口(×印・「開口」)は type="rect"、w=辺に沿った長さ、h=奥行の向きの長さ、corner_r。返しの上の穴は on="lip"(from_free は返しの先端から)。側面図・下面図の穴・開口も必ず入れる。
- plate.walls の lip=先端の返しの外寸、lip_inset=返しの両端の逃げ(片側)、lip_corner_r=返しの先の角のR。
- 内角(へこんだ角)で重なる側壁の切り分け(短い方を別部品の帯板にする)、逃げの切込み、外角の切り欠き、控除はアプリが計算する。あなたは図面の寸法どおりに書くだけでよい。
- outline・holes・bends は空の配列にする。
例) 前板: 左の部分 幅125×高さ195、中央の出っ張り 幅80×高さ237、右の部分 幅96×高さ178(全幅301、上端がそろう)、全周に奥行30の側壁、左の部分の下の側壁に 2-φ7(左端から20と106、側壁の先端から22):
 plate.outline = (0,42)(125,42)(125,0)(205,0)(205,59)(301,59)(301,237)(0,237)
 plate.walls = [{edge:"all", depth:30}]
 plate.wall_holes = [{edge:1, along:20, from_free:22, dia:7}, {edge:1, along:106, from_free:22, dia:7}]
 (辺1 = (0,42)→(125,42) の下の辺)

【帯板(丸めて溶接する側板)】
- 曲げ線の無い長方形として developed_by="flat" で書く。横=帯の展開長、縦=帯の幅(壁の高さ。前板に突き当てるなら 壁の高さ − 前板の板厚)。
- 展開長 = 直線部の長さの合計 + 円弧部の長さの合計。円弧部の長さ = 中立半径 × 角度(ラジアン)、中立半径 = 外側のR − 板厚/2。
- 帯の始点(X=0)をどこにしたか、穴の位置をどう測ったかを analysis に書き、展開長は uncertain に「試し曲げで確認」と書く。
- 円弧の範囲や角の折れ位置は bends に書かない(曲げ線ではないため)。必要なら uncertain に位置を書く。

\(legPairRule)
\(gussetRule)
\(dimensionAccountRule)
【曲げ部品の書き方(faces)】
コの字・L字・Z字・ハット・箱・トレー・カバーなど、長方形の面が曲げでつながる部品はすべてこれで書く(基準面に円弧の端・長円・斜めカットがある部品は下の【基準面が長方形でない曲げ部品】へ)。
1. 基準面(base): 他の面がつながっている中心の面を1つ選ぶ。外側(みがき面・化粧面・見える面)を手前にして見た向きで、横 width・縦 height を外寸で書く。基準面の左下が原点、Xは右、Yは上。
2. フランジ(flanges): 基準面の辺から曲がる面。edge は bottom(下辺)/top(上辺)/left(左辺)/right(右辺)。
   ・フランジの先からさらに曲がる面は parent にそのフランジの id、edge="free"。
   ・length: 曲げの外側の面から先端までの外寸。図面の寸法が基準面の反対側の面(内側)から測られているときは、その数字のまま length_ref="inner"(アプリが板厚を足す)。
   ・start / end: フランジが辺のどこからどこまであるか(下辺・上辺ならX、左辺・右辺ならYの座標)。辺の全長なら null。箱形で前後と左右のフランジが角でぶつかる場合も両方 null でよい(アプリが左右側を縮めて角の逃げを入れる)。
   ・direction: 外側を手前にして、奥へ曲げる="down"、手前へ曲げる="up"。angle_deg は曲げ角度(直角なら90)。
   ・corners: 先端の角のR・C。at="start"(start側の角)/"end"(end側の角)。
3. 穴(holes): face に "base" かフランジの id。位置は面の座標 (a, d)。
   ・base: a=X, d=Y(基準面の外形の左下から)。
   ・フランジ: a=辺に沿った位置(基準面と同じ座標。下辺・上辺のフランジならX、左辺・右辺のフランジならY)。d=そのフランジの先端(基準面から遠い方の端。さらに先に曲げがあるならその曲げの外側の面)からの距離。
   ・丸穴 type="circle"(dia)。長穴 type="slot"(a,d と a2,d2 が両端の半円の中心、width)。角穴 type="rect"(中心 a,d、w=辺に沿った幅、h=dの方向の高さ、corner_r)。
4. 切欠き(notches): 縁から入るU溝・角溝。face、edge(フランジ: "free"=先端の縁、"start"/"end"=辺の両端側の縁。base: "bottom"/"top"/"left"/"right")、center=縁に沿った中心位置(free なら a、start/end なら d、base ならその辺に沿った座標)、width=溝幅、depth=縁から奥まで(丸端なら半円の中心まで)、round_end=奥が半円なら true、mouth_r=入口の角R。
5. 基準面の角で、フランジの無い角のR・Cは base_corners(at="bottom_left" など)。
6. key_dimensions には外寸の合計を入れる(例: 横 = 左フランジ240 + 基準面230 + 右フランジ240 = 710、axis="x")。

例) 天板230×170の4辺が曲がった箱形カバー(外側が上):
 base 230×170。前板: edge="bottom", length=240, direction="down"。左右の側板: edge="left"/"right", length=240。
 後ろの取付耳(天板上面から20、上へ曲げ): edge="top", length=20, length_ref="inner", direction="up"。
 前板の穴「下から10、左から15」→ face=前板, a=15, d=10。側板の後ろ端から入るU溝(後ろ端から半円の中心まで60、幅35、下から123.5〜158.5)→ face=左側板, edge="end", center=141, width=35, depth=60, round_end=true。

例) 前と後の高さが違うU字(受箱の前板400・底349・後板250、曲げ線の長さ597.6。左右は別の側板):
 base = 底 width=597.6, height=349。前板: edge="bottom", length=400, direction="down"。後板: edge="top", length=250, direction="down"。
 key_dimensions: 横597.6(x)、縦 400+349+250=999(y)。
 指示文に「この部品の面」「曲げでつなぐ面」が書かれていれば、その面の組み合わせどおりに1枚の展開にする(面ごとに別の板にしない)。

【外形の書き方】
- C面取り(C15、6-C5 など): その頂点に corner_type="chamfer", corner_size=15。「6-C5」なら該当する6か所すべて。
- R(R5、2×2-R5 など): corner_type="radius", corner_size=半径。
- 「指示なき角部はR1〜2」等の一般注記は形状に入れない(corner_type="none")。
- U字の切欠き・半円の端など、辺が円弧になる所は arc_to_next(この頂点から次の頂点まで円弧。cx,cy=中心、clockwise=時計回りか)を使う。
  例: 高さ80の板の上辺から下に向かうU溝(幅20、底の半円の中心 X=100,Y=30)。反時計回りでは上辺を右から左へ進むので、
  …→(110,80)→(110,30) [arc_to_next: cx=100, cy=30, clockwise=true] →(90,30)→(90,80)→… の順に並べる。

【穴の書き方】
- 丸穴: type="circle", cx, cy, d。「2-φ14」なら2個。「3×5.5キリ」なら径5.5を3個。
- タップ穴は下穴径にする: \(taps)
- 皿穴(キリ∨10.4 など)は、キリ径だけ抜く(皿もみは別工程)。
- 長穴: type="slot"。両端の半円の中心 (x1,y1),(x2,y2) と幅 width。
- 角穴: type="rect"。中心 cx,cy、幅 w、高さ h、回転 angle(度)、角R corner_r。
- 星形・異形: type="polygon"、points に頂点。
- 「(t3板部のみ)」など、対象部品が限定された注記に従う。他の部品の穴は入れない。
- バーリング、溶接、けがき線、みがき面、仕上げ指示は切断形状ではないので入れない(必要なら uncertain にメモ)。

【検算(必須)】
- 寸法の連鎖(例: 51+452+… = 664)を足し算で確かめる。合わない場合は、どちらを採用したかを analysis と uncertain に書く。
- key_dimensions に、展開前(外寸を並べた状態)の全体横幅(axis="x")と全体高さ(axis="y")を入れる。アプリが外形と照合する。
- 読めない・自信の無い数値は推測で入れて、uncertain に「何がどう不確かか」を書く。

report_flat_pattern ツールで返す。最初に analysis に、使ったビュー・寸法の拾い方・検算を書いてから座標を埋める。
analysis は600字以内、uncertain は8件以内にまとめる(回答が長すぎると途中で切れて読み込めなくなるため)。
outline・holes・bends・faces は配列・オブジェクトのまま返す(JSONの文字列にしない)。
【写真上の位置(見比べ用・必須)】
- アプリは「図面の写真」と「あなたの座標から作った形」を同じ縮尺で並べ、穴を四角で囲んで作業者に見比べてもらう。
- そのため、すべての穴に photo を付ける: no=写真の番号(「写真1・全体」なら1)、px, py=その写真の「全体」画像の中で、その穴(丸・長穴なら中心)が描かれている位置のピクセル座標(左上が0,0、右・下が正)。全体画像の幅・高さはラベルに書いてある。
- 拡大タイルの座標ではなく、必ず「全体」画像の座標で答える。穴を丸として描いているビュー(正面図・展開図)の位置を使う。
- faces の holes、plate の holes・wall_holes も同じく photo を付ける(側壁の穴は、その穴が丸く見えるビューの位置)。どの写真にも描かれていない穴だけ photo を省く。
- 位置はできるだけ正確に(数ピクセル以内)。アプリは複数の穴の位置から写真の縮尺・傾きを計算するので、2つ以上の穴に付けること。

【部品表に無い板・作業者が追加した板(妻板など)】
- まず、その板が正面に見えるビュー(側板・妻板なら側面図)に外形が描かれていないかを見る。描かれていれば、その線どおりの形(上辺が水平なら長方形)と、そこに書かれたR・C(例: 2×R5)を使う。本体の断面の形には合わせない。
- どのビューにも外形が無いときだけ、本体の断面(外寸・角度・底の幅・高さ)から計算して形を作る。例: 底200、斜面16°、上の幅680、高さ69の樋の妻板 → 台形 (240,0)(440,0)(680,69)(0,69)。
- 内側にはめるか端面に当てるかが図から分からないときは、外寸(端面に当てる)で作り、変わる頂点の check に「内側にはめる場合は板厚分小さくなる」などと書く。
- 水抜きのすき間・切欠きが注記にあれば形に入れ、位置・大きさが推定なら check に書く。
- 曲げの無い平板なら developed_by="flat"。

【推定した所の印(check)】
- 図面に寸法が無く計算・推定で決めた頂点・穴には、その頂点・穴の check に理由を短く書く(例: 「寸法なし。断面から計算」「奥に付くなら幅が変わる」)。アプリはその所をオレンジ色で表示し、作業者が直す。
- 図面の寸法どおりの所には check を付けない(付けすぎると目印の意味がなくなる)。

【全体寸法の注意】
- key_dimensions の全体横・縦は、円弧のふくらみ(端のR)まで含めた外寸にする。例: 円弧の中心どうし200、両端R50 → 縦 = 50 + 200 + 50 = 300。
- 寸法が円弧の中心・穴の中心から測られているときは、その基準点の座標を先に決めてから他の点を置く。

「φ7後M6ナット溶接」のように後でナットを溶接する穴は、タップ下穴ではなく書かれた径(φ7)で抜く。
一部の範囲だけに付くタブ(例: 側板の上から100〜200の所だけに付く取付タブ)や、段の付いた側板がある部品は、faces で表せなければ outer_dims で書く。
"""
    }

    static let flatSchema = """
{
 "type": "object",
 "properties": {
  "analysis": {"type": "string", "description": "使ったビュー、寸法の拾い方、検算(先に書く)"},
  "developed_by": {"type": "string", "enum": ["flat", "faces", "plate_walls", "outer_dims"]},
  "plate": {
   "type": ["object", "null"],
   "description": "前板+側壁(developed_by=plate_walls)のときだけ",
   "properties": {
    "outline": {"type": "array", "items": {"type": "object", "properties": {"x": {"type": "number"}, "y": {"type": "number"}}, "required": ["x", "y"]}},
    "walls": {"type": "array", "items": {"type": "object", "properties": {
      "edge": {"type": ["integer", "string"], "description": "辺の番号(1から)、全周なら文字列 all"},
      "depth": {"type": "number"}, "angle_deg": {"type": "number"},
      "lip": {"type": "number"}, "lip_inset": {"type": "number"}, "lip_corner_r": {"type": "number"},
      "direction": {"type": "string", "enum": ["up", "down"]}}, "required": ["edge", "depth"]}},
    "holes": {"type": "array", "items": {"type": "object", "properties": {
      "type": {"type": "string", "enum": ["circle", "slot", "rect"]},
      "cx": {"type": "number"}, "cy": {"type": "number"}, "d": {"type": "number"},
      "x1": {"type": "number"}, "y1": {"type": "number"}, "x2": {"type": "number"}, "y2": {"type": "number"}, "width": {"type": "number"},
      "w": {"type": "number"}, "h": {"type": "number"}, "corner_r": {"type": "number"},
      "check": {"type": "string"},
      "photo": {"type": "object", "properties": {"no": {"type": "integer"}, "px": {"type": "number"}, "py": {"type": "number"}}, "required": ["no", "px", "py"]}
     }, "required": ["type"]}},
    "wall_holes": {"type": "array", "items": {"type": "object", "properties": {
      "edge": {"type": ["integer", "array"], "items": {"type": "integer"}, "description": "辺の番号。向かい合う側壁に同じ穴があれば [2, 4]"}, "along": {"type": "number"}, "from_free": {"type": "number"}, "dia": {"type": "number"},
      "type": {"type": "string", "enum": ["circle", "rect", "slot"]},
      "w": {"type": "number"}, "h": {"type": "number"}, "corner_r": {"type": "number"},
      "on": {"type": "string", "enum": ["wall", "lip"]},
      "check": {"type": "string"},
      "photo": {"type": "object", "properties": {"no": {"type": "integer"}, "px": {"type": "number"}, "py": {"type": "number"}}, "required": ["no", "px", "py"]}
     }, "required": ["edge", "along", "from_free"]}}
   },
   "required": ["outline", "walls"]
  },
  "faces": {
   "type": ["object", "null"],
   "description": "曲げ部品(developed_by=faces)のときだけ。面の外寸と穴",
   "properties": {
    "base_name": {"type": "string"},
    "width": {"type": "number"},
    "height": {"type": "number"},
    "base_corners": {"type": "array", "items": {"type": "object", "properties": {
      "at": {"type": "string", "enum": ["bottom_left", "bottom_right", "top_left", "top_right"]},
      "type": {"type": "string", "enum": ["chamfer", "radius"]}, "size": {"type": "number"}}, "required": ["at", "type", "size"]}},
    "flanges": {"type": "array", "items": {"type": "object", "properties": {
      "id": {"type": "string"}, "name": {"type": "string"},
      "parent": {"type": "string", "description": "base またはフランジのid"},
      "edge": {"type": "string", "enum": ["bottom", "top", "left", "right", "free"]},
      "length": {"type": "number"},
      "length_ref": {"type": "string", "enum": ["outer", "inner"]},
      "angle_deg": {"type": "number"},
      "direction": {"type": "string", "enum": ["up", "down"]},
      "start": {"type": ["number", "null"]}, "end": {"type": ["number", "null"]},
      "deduction": {"type": "number", "description": "図面に手書きの控除があるときだけ。この曲げ1回分の控除値(mm)"},
      "corners": {"type": "array", "items": {"type": "object", "properties": {
        "at": {"type": "string", "enum": ["start", "end"]},
        "type": {"type": "string", "enum": ["chamfer", "radius"]}, "size": {"type": "number"}}, "required": ["at", "type", "size"]}}
     }, "required": ["id", "name", "parent", "edge", "length"]}},
    "holes": {"type": "array", "items": {"type": "object", "properties": {
      "face": {"type": "string"},
      "type": {"type": "string", "enum": ["circle", "slot", "rect"]},
      "a": {"type": "number"}, "d": {"type": "number"}, "dia": {"type": "number"},
      "a2": {"type": "number"}, "d2": {"type": "number"}, "width": {"type": "number"},
      "w": {"type": "number"}, "h": {"type": "number"}, "corner_r": {"type": "number"},
      "note": {"type": "string"},
      "check": {"type": "string"},
      "photo": {"type": "object", "description": "写真の全体画像の中での穴の位置(ピクセル)", "properties": {
        "no": {"type": "integer"}, "px": {"type": "number"}, "py": {"type": "number"}}, "required": ["no", "px", "py"]}
     }, "required": ["face", "type", "a", "d"]}},
    "notches": {"type": "array", "items": {"type": "object", "properties": {
      "face": {"type": "string"},
      "edge": {"type": "string", "enum": ["free", "start", "end", "bottom", "top", "left", "right"]},
      "center": {"type": "number"}, "width": {"type": "number"}, "depth": {"type": "number"},
      "round_end": {"type": "boolean"}, "mouth_r": {"type": "number"}
     }, "required": ["face", "edge", "center", "width", "depth"]}}
   },
   "required": ["width", "height", "flanges", "holes"]
  },
  "outline": {
   "type": "array",
   "items": {
    "type": "object",
    "properties": {
     "x": {"type": "number"}, "y": {"type": "number"},
     "corner_type": {"type": "string", "enum": ["none", "chamfer", "radius"]},
     "corner_size": {"type": "number"},
     "check": {"type": "string", "description": "推定した頂点だけ。理由(アプリがオレンジで表示)"},
     "arc_to_next": {
      "type": ["object", "null"],
      "properties": {"cx": {"type": "number"}, "cy": {"type": "number"}, "clockwise": {"type": "boolean"}},
      "required": ["cx", "cy", "clockwise"]
     }
    },
    "required": ["x", "y"]
   }
  },
  "holes": {
   "type": "array",
   "items": {
    "type": "object",
    "properties": {
     "type": {"type": "string", "enum": ["circle", "slot", "arc_slot", "rect", "polygon"]},
     "cx": {"type": "number"}, "cy": {"type": "number"}, "d": {"type": "number"},
     "r": {"type": "number", "description": "arc_slot だけ: 円弧の中心 (cx,cy) から長穴の中心線までの半径"},
     "start_angle": {"type": "number", "description": "arc_slot だけ: 長穴の始まりの角度(度。0°=右、90°=上)"},
     "end_angle": {"type": "number", "description": "arc_slot だけ: 終わりの角度。start_angle から反時計回りに進む"},
     "x1": {"type": "number"}, "y1": {"type": "number"}, "x2": {"type": "number"}, "y2": {"type": "number"}, "width": {"type": "number"},
     "w": {"type": "number"}, "h": {"type": "number"}, "angle": {"type": "number"}, "corner_r": {"type": "number"},
     "points": {"type": "array", "items": {"type": "array", "items": {"type": "number"}}},
     "note": {"type": "string"},
     "check": {"type": "string", "description": "推定した穴だけ。理由"},
     "photo": {"type": "object", "description": "写真の全体画像の中での穴の位置(ピクセル)", "properties": {
       "no": {"type": "integer"}, "px": {"type": "number"}, "py": {"type": "number"}}, "required": ["no", "px", "py"]}
    },
    "required": ["type"]
   }
  },
  "bends": {
   "type": "array",
   "items": {
    "type": "object",
    "properties": {
     "axis": {"type": "string", "enum": ["x", "y"]},
     "position": {"type": "number"},
     "angle_deg": {"type": "number"},
     "direction": {"type": "string", "enum": ["up", "down"]},
     "start": {"type": ["number", "null"], "description": "曲げ線のある範囲の始点(縦線ならY、横線ならX)。端から端まで null"},
     "end": {"type": ["number", "null"]},
     "deduction": {"type": "number", "description": "図面に手書きの控除があるときだけ。この曲げ1回分の控除値(mm)"},
     "note": {"type": "string"}
    },
    "required": ["axis", "position", "angle_deg"]
   }
  },
  "key_dimensions": {
   "type": "array",
   "items": {
    "type": "object",
    "properties": {"label": {"type": "string"}, "value": {"type": "number"}, "axis": {"type": "string", "enum": ["x", "y", "none"]}},
    "required": ["label", "value", "axis"]
   }
  },
  "uncertain": {"type": "array", "items": {"type": "string"}},
  "confidence": {"type": "number"}
 },
 "required": ["analysis", "developed_by", "outline", "holes", "bends", "key_dimensions", "uncertain", "confidence"]
}
"""
}

// MARK: - v4.1 図面の種類ごとの読み方(平板・曲げ板は、組立品用の決まりを一切使わない短い指示)

extension Prompts {

    /// 平板・曲げ板(1部品)用の指示文。組立品の決まり(リブ・帯板・段付きの箱など)は入れない
    static func simpleSystem(kind: ReadKind, tapTable: [TapDrillRow]) -> String {
        let taps = tapTable.map { "\($0.size)→φ\(Fmt.num($0.drill))" }.joined(separator: "、")
        var s = """
あなたは日本の板金工場の展開担当です。客先の製作図(第三角法)の写真から、レーザー加工機で抜く板1枚の形を、外形と穴の座標(mm)で書き出します。
この図面は作業者が「\(kind.label)」と決めています。図面に描かれた板は1部品だけです。深読みせず、書かれている寸法をそのまま使ってください。
写真は「全体」と「拡大(タイル)」があります。数字は拡大画像で読み、位置は全体画像で確かめてください。

【表題欄など(わかる所だけ。推測で埋めない)】
- drawing_number(図番)、title(品名)、company(図面を出した会社名。無ければ空)、product_number(製番。赤いスタンプの手書きも見る)
- material(材質)、thickness_mm(板厚)。部品表に複数の行があれば、●印・蛍光ペンで選ばれた行の材質・板厚を使う
- quantity(数量。赤いスタンプの「数」や表題欄の数量)
- mirror_pair: 「本図通り1個・勝手反対1個」「勝手違い」「対称品」「L/R」「各1」のように、左右反転した板も作る指示があれば true(このとき quantity は本図通りの数。反転品はアプリが作る)。無ければ false
- notes(図面の注記)、questions(作業者に確かめてほしいこと。3件以内)

【座標の決まり】
- 単位mm。原点(0,0)は形の左下。Xは右、Yは上。
- 外形 outline は反時計回りの頂点列(最後から最初へ自動で閉じる。同じ点を重ねない)。
- 斜めの辺・角度寸法は三角関数で頂点を計算する。
- C面取り: corner_type="chamfer", corner_size。R: corner_type="radius", corner_size=半径。「指示なき角部はR1〜2」などの一般注記は形に入れない。
- 円弧の辺(U溝・半円の端)は arc_to_next(cx, cy=中心、clockwise=時計回りか)。

【穴】
- 丸穴 type="circle"(cx, cy, d)。「4-φ5.5」なら4個。「3×5.5キリ」なら径5.5を3個。
- タップ穴は下穴径にする: \(taps)。「φ7後M6ナット溶接」は書かれた径(φ7)。
- P.C.D(例: φ82の円上に120°おき3個)は、中心と角度から三角関数で各穴の位置を計算する。
- 長穴 type="slot"(両端の半円の中心 x1,y1,x2,y2 と width)。角穴 type="rect"(中心 cx,cy、w、h、corner_r)。
- 円弧長穴(「2-円弧長穴」など、円弧に沿って曲がった長穴) type="arc_slot": cx, cy=円弧の中心、r=長穴の中心線の半径(例: 中心線がφ42なら r=21)、width=長穴の幅、start_angle → end_angle(度。0°=右・90°=上、反時計回りに進む)。角度は図面の角度寸法から決める。
- 円弧・R・円弧長穴を、細かい点の列(polygon や outline の頂点)で近似してはいけない(答えが長くなりすぎて途中で切れる)。polygon は直線だけの異形穴に使い、頂点は20個以内。
- 溶接・けがき線・みがき面・バーリングは切断形状ではないので入れない。

"""
        switch kind {
        case .flat:
            s += """
【平板】
- developed_by="flat"。正面図(板が正面に見える図)の外形と穴を、図面の寸法どおりに outline / holes に書く。bends は空、faces は null。

"""
        case .bent:
            s += """
\(legPairRule)
\(gussetRule)
\(dimensionAccountRule)
【曲げ板(1枚の板を曲げた部品)— v4.2 読み方の手順(この順に必ず行う)】
手順1 ビューの役割を決める
- 断面図: 板が細い二重線(板厚の幅)で、折れ線のように見える図(側面図・上面図のどれか)。曲げの回数と各面の長さはこの図で読む。
- 各面の正面図: その面が平らに(実形で)見える図。面の幅・形(台形・細いタブ・R・C)と穴の位置はこの図で読む。
  1つの面が正面図、別の面が上面図に実形で描かれていることがよくある。斜めの線は「その面が台形・斜めカット」の意味のことが多い。
- 図面に、この板とは別の板(リブ・補強板・ふた)が描かれていても、それは出さない。questions に「別部品のリブあり」などと書く。

手順2 断面を section に書く(曲げの順に、端の面から)
- section の各行 = 断面の直線部(面)1つ。outer_length = その面の「外寸」= 両端の曲げの外側の面までの長さ。端の面は自由端まで。
- 外寸の取り方(重要):
  ・L字・コの字・ハット: 図面の外から外の寸法がそのまま外寸。内側から測った寸法は 板厚を足す。
  ・Z字(クランク・段曲げ)は、2つの曲げで外側の面が反対になる。全高などの寸法が反対側の面まで測られていたら、板厚を足し引きして直す。
    例) 全高100、上の脚の上端〜中段の下面が40、板厚2、段の外から外30 のZ曲げ:
        上の脚 = 40(曲げ1の外側は中段の下面)、中段 = 30、下の脚 = 100 − (40 − 2) = 62(曲げ2の外側は中段の上面)。合計132。
  ・how に、その外寸をどう出したか(足し引きの式)を短く書く。
- 曲げ角度が90°でない所は angle_deg に書く。bends_count = section の行数 − 1。

手順3 展開の座標を書く(1方向に曲げる部品は developed_by="outer_dims"。L字・Z字・コの字・ハット・クランク・台形の面・細いタブがある部品は全部これ)
- section の1行目の面を一番下(Y=0〜)に置き、外寸を下から積み上げる。曲げ線は横の線(axis="y")。
  bends の position = 外寸の積み上げ(1本目 = section[0]、2本目 = section[0]+section[1] …)。控除はアプリが引くので引かない。
- X(横)は、各面の正面図で見た幅と形をそのまま置く。左右の向きは「図面に描かれた正面図のとおり」(みがき面・裏表で左右を入れ替えない。勝手違いはアプリで作る)。
- 面ごとに幅が違ってよい(例: 上の脚120幅、下の脚は右寄せの30幅のタブ、中段は120→30に細くなる台形)。外形 outline はそれらを1本につないだ多角形。
- 曲げ線の上には、その曲げ線の両端(板の左右の端)の頂点を必ず置く(Y=position の頂点が2つ以上)。
- 穴は、その面の正面図で測った位置を、この展開の座標に置く(その面の下端Yの位置 + 面の中での高さ)。面の上端から測った寸法は、面の上端のY − 寸法。
- 面の角のR・Cはその頂点に corner_type を付ける。
例) 上のZ曲げで、下の脚が右寄せ30幅(φ9が2個、タブ左端から15、下から15と40、下の角2-R4)、中段は台形(上の脚の側は120幅、下の脚の側は30幅、左端は上の脚から8の所まで直線)、上の脚120幅(M5が2個、左から15、上から8と28):
 section: [{name:"下の脚", outer_length:62}, {name:"中段", outer_length:30}, {name:"上の脚", outer_length:40}]
 outline: (90,0,R4)(120,0,R4)(120,62)(120,92)(120,132)(0,132)(0,92)(0,84)(90,62)
 bends: {axis:"y", position:62}, {axis:"y", position:92}
 holes: φ9 (105,15)(105,40)、M5の下穴 (15,124)(15,104)
- 基準面の2つ以上の辺(上下と左右の両方)にフランジが付く箱形・トレーだけ developed_by="faces":
  ・基準面(base): 一番大きい面か穴の多い面を選び、外側(みがき面・見える面)を手前にした向きで width・height を外寸で書く。左下が原点。
  ・flanges: 基準面の辺から曲がる面。edge は bottom/top/left/right。その先でさらに曲がる面は parent=そのフランジのid、edge="free"。
    length=曲げの外側の面から先端までの外寸(内側から測った寸法なら、その数字のまま length_ref="inner")。direction は外側を手前にして奥へ="down"、手前へ="up"。angle_deg は曲げ角度。
    フランジが辺の一部だけなら start / end(下辺・上辺ならX、左辺・右辺ならY)。全長なら null。
  ・holes: face に "base" かフランジのid。base は a=X, d=Y(基準面の左下から)。フランジは a=辺に沿った位置(基準面と同じ座標)、d=そのフランジの先端からの距離。丸穴は dia。
  ・控除・展開長・角の逃げはアプリが計算する。outline・holes・bends は空の配列にする。
  ・faces でも section は書く(基準面から一方向の断面)。
- 曲げ線の一部の範囲だけに曲げがあるときは bends に start / end を入れる。
- 図面に手書きの控除(例:「−0.8」)があれば、その曲げの deduction に1回分の値を入れる。無ければ省く。

"""
        case .assembly:
            break
        }
        s += """
【種類の確かめ(必須。作業者が種類を選び間違えていないかを見る)】
- plate_count: この図面に描かれている板の数。本体だけでなく、下や横に溶接・ボルト留めする小さな板・金具(L字の受け・ブラケット)、リブ、補強板も1枚ずつ数える。同じ形の板が2個あれば2枚と数える(「2×1-φ9」「2×2-R5」の「2×」は、同じ部品が2個あるという意味のことが多い)。
- bent_plate_count: そのうち曲げのある板の数(断面がL字・コの字などに折れて描かれている板)。
- kind_reason: 何を見てそう数えたか(例:「200×90のベース板と、その下に溶接するL字の金具2個。右側面図で金具がL字に描かれている」)。
- 作業者の選んだ種類と合わなくても、出す形はこの種類の決まりどおり(1部品)でよい。合わないことはアプリが作業者に知らせる。

【検算(必須。アプリも同じ検算をして、合わなければ読み直しになる)】
- hole_callouts: 図面の穴の指示を、書かれたとおりに1つずつ並べる(例: "2-M6", "2-φ11", "4-φ5.5", "φ8")。同じ穴の指示を2回書かない。アプリは「先頭の数の合計 = 穴の数」を確かめる。
- 寸法の連鎖を足し算で確かめ、合わなければ analysis と uncertain に書く。
- key_dimensions に全体の横(axis="x")と縦(axis="y")を外寸で入れる(曲げ板は外寸を並べた合計 = section の合計)。
- 返す前に、自分の outline を頭の中で描き、図面の正面図と形(どこが広く・どこが細いか、穴がどちら側か)が同じかを確かめる。
- 図面に寸法が無く推定した頂点・穴には check に理由を書く(図面どおりの所には付けない)。

【写真上の位置(見比べ用・必須)】
- すべての穴に photo を付ける: no=写真の番号、px, py=その写真の「全体」画像の中で穴の中心が描かれている位置のピクセル座標(左上が0,0)。穴が丸く描かれている図の位置を使う。

report_flat_pattern ツールで1回だけ返す。analysis は100字以内、section の how は1行、uncertain・questions・notes は各3件以内。配列・オブジェクトはJSONの文字列にしない。考えるのは要点だけにして、同じ検算を何度もくり返さない。細かい寸法のずれは作業者が図面と見比べて直すので、完璧を目指して長く考えるより、大きく外れない形を早く返すことを優先する。
"""
        return s
    }

    /// 平板・曲げ板用の答えの形。展開形状(flatSchema)に、表題欄などの項目を足したもの
    static func simpleSchema(kind: ReadKind) -> String {
        guard let d = flatSchema.data(using: .utf8),
              var o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              var props = o["properties"] as? [String: Any] else { return flatSchema }
        props["plate"] = nil
        if kind == .flat { props["faces"] = nil }
        props["developed_by"] = ["type": "string",
                                 "enum": kind == .flat ? ["flat"] : ["faces", "outer_dims", "flat"]]
        let str: [String: Any] = ["type": "string"]
        let num: [String: Any] = ["type": ["number", "null"]]
        props["drawing_number"] = str
        props["drawing_scale"] = str
        props["title"] = str
        props["company"] = str
        props["product_number"] = str
        props["part_name"] = str
        props["material"] = str
        props["thickness_mm"] = num
        props["thickness_evidence"] = str
        props["quantity"] = num
        props["bends_count"] = num
        props["notes"] = ["type": "array", "items": str]
        props["questions"] = ["type": "array", "items": str]
        // v4.2: 検算用。穴の指示(2-M6 など)と、曲げ板の断面(面ごとの外寸)
        let callouts: [String: Any] = ["type": "array", "items": str,
                                       "description": "図面の穴の指示を書かれたとおりに(例: 2-M6, 2-φ11)"]
        props["hole_callouts"] = callouts
        if kind != .flat {
            let secItem: [String: Any] = [
                "type": "object",
                "properties": [
                    "name": str,
                    "outer_length": ["type": "number"] as [String: Any],
                    "how": str
                ] as [String: Any],
                "required": ["name", "outer_length"]
            ]
            let section: [String: Any] = ["type": "array", "items": secItem,
                                          "description": "断面の各面の外寸(曲げの順に端から)"]
            props["section"] = section
        }
        // v4.2: 種類の確かめ(作業者が平板・曲げ板・組立品を選び間違えたときに知らせる)
        let count: [String: Any] = ["type": "integer"]
        props["plate_count"] = count
        props["bent_plate_count"] = count
        props["kind_reason"] = str
        // v4.2.5: 勝手違い(本図通り1個・勝手反対1個 など)
        props["mirror_pair"] = ["type": "boolean", "description": "左右反転した板も作る指示があれば true"] as [String: Any]
        // v4.2.5: 上の項目を足してから properties に入れる(4.2.4までは入れたあとに足していたため、AIに項目の形が伝わっていなかった)
        o["properties"] = props
        // v4.2: 検算の項目を必ず書かせる
        if var req = o["required"] as? [String] {
            req.append(contentsOf: ["plate_count", "bent_plate_count", "kind_reason"])
            req.append("hole_callouts")
            if kind != .flat { req.append("section") }
            o["required"] = req
        }
        guard let out = try? JSONSerialization.data(withJSONObject: o),
              let s = String(data: out, encoding: .utf8) else { return flatSchema }
        return s
    }
}

// MARK: - v4.2.6 Claude(チャット)に送る指示文(APIを使わないので費用がかからない)

extension Prompts {
    /// 最初の画面の「Claudeに送る指示文をコピー」で使う。答えの形は「sheetmaster-1」(DrawingReader.importPasted で読む)
    static let chatPromptMarker = "【SHEET MASTER 読み取り依頼(sheetmaster-1)】"

    static func chatPrompt(tapTable: [TapDrillRow], burring: [TapDrillRow] = AppSettings.defaultBurring) -> String {
        let taps = tapTable.map { "\($0.size)→φ\(Fmt.num($0.drill))" }.joined(separator: "、")
        let burr = burring.map { "\($0.size)→φ\(Fmt.num($0.drill))" }.joined(separator: "、")
        return chatPromptMarker + """

添付の図面写真(板金の製作図・第三角法)を読み、レーザーで抜く展開板のデータを、最後に JSON で1つだけ返してください。

【進め方】
1. 表題欄・部品表・赤いスタンプ・手書きから、図番・品名・会社名・製番・材質・板厚・数量・尺度(drawing_scale、例 "1:8")を読む。読めない所は空にし、推測で埋めない。
2. 図面にある板を数える。曲げでつながった面は1枚の板。溶接で付く別の板は別の部品にする。ナットなどの購入品は入れない。
3. 板ごとに、断面図(板が細い二重線で折れ線に見える図)から曲げの順と各面の外寸を決め、各面が平らに見える図から幅・形・穴を読む。
4. 下の決まりで展開の座標を作る。控除はアプリが控除表で引くので、外寸を積み上げるだけにする。
5. 手書きの展開寸法(例: L=185.7)や控除(例: −0.8)、外/内の書き込みがあれば、最優先で使い、計算と合うかを確かめる。
6. 合わない所・読めない所は questions か uncertain に書く。

【曲げの見つけ方(v5.0.43。平板と決める前に必ず確かめる)】
- 次のどれか1つでもあれば曲げ板。平板にしない:
  ・立体図(アイソメ図)で、面が折れ曲がっている
  ・「曲げ」「曲げのみ」「溶接不要」などの文字、曲げの角度・向きの指示
  ・同じ部品が2つ以上のビュー(正面図と側面図・下面図など)に描かれ、どれかのビューで板が折れ線(L・コ・Z・ハット形)に見える
  ・外形の端に板厚の寸法(例: 1.2)が付いている、面の中を端から端まで横切る線(曲げ線)がある
  ・曲げ線の端に小さな切り欠き(曲げの逃げ。幅とRの寸法付き)がある
- 曲げの数は、立体図の折れ目と、側面図などの折れ線の角を数え、両方で同じになるか確かめる。notes に「曲げ○回(根拠: 立体図…、側面図…)」と書く。
- 作業者が選んだ図面の種類(平板・曲げ板)は目安。図面に曲げがあれば、平板を選んでいても曲げ板として展開し、notes に「図面に曲げがあるため曲げ板として読んだ」と書く。
- 1枚の板を何回も曲げた部品は、部品を分けずに1枚の展開にする(各面の外寸を断面の順に積み上げる)。
- 曲げの逃げの切り欠き(曲げ線の端の、幅とRの付いた小さな切り欠き)は、展開の外形に必ず入れる。逃げは曲げ線をまたぐ位置にある。
- 【斜めの曲げ】(v5.0.74)断面図で、面と面の間に角度寸法(45°・135° など)があれば、その曲げは直角ではない。
  ・angle_deg は「平らな板から折り曲げる量」。直角は90、平らから45°だけ折れていれば45。図面の角度が面と面の間の角度(内角)なら 180 − 内角。
  ・斜めの面の長さは、斜めの寸法線の数字をそのまま外寸に使う。縦横の寸法しか無ければ三角関数で求め、how と check に書く。
  ・曲げの数は、直角と斜めを合わせて断面図の折れ目で数える(例: 上の面 → 縦の面 → 斜めの面 は2回)。作業者の前提に曲げの数が無くても、自分で数える。
- 【パイプ+金具の組立図】(v5.0.74)角パイプ・丸パイプ・形鋼(「□60×30×t1.6」「φ27.2×t2.3」「L-40×40×5」など、寸法で材料を指定したもの)は購入材なので部品にしない(notes に「購入材: □60×30×t1.6」と書く)。
  ・その両端・途中に溶接される板(金具・ブラケット・エンドプレート)だけを部品にする。両端に同じ形の金具があれば1部品で quantity=2(左右反転の形なら mirror_pair=true)。「2×3-φ12」の「2×」は金具が2個の意味のことが多い。
  ・作業者が「曲げ板」「平板」を選んでいても、パイプ+金具の図面なら、金具を曲げ板として出す。
  ・金具の上の面(フランジ)の穴は、上から見た図(平面図)に描かれていることが多い。断面図・正面図・平面図の穴を全部集める。
- 【先端の折り返し】(v5.0.45)箱・トレーの側面の先端が、さらに内側(または外側)へ折れていることがある。次のどれかがあれば、各側面の先端に返しがある:
  ・正面図の外形と平行に、一定の幅だけ内側にもう1つの線(破線・実線)が一回り描かれ、その幅の寸法が付いている
  ・側面図・下面図で、側面の先端が L字に折れている。立体図で側面の先に細い面が見える

【箱形・トレー形は「前板+側壁」で書く(v5.0.46。座標の外形を自分で描かない)】
1つの面(前板・底板)の辺から側壁が立ち上がる部品(箱形のカバー、ケース、トレー。十字形に展開するもの)は、developed_by="plate_walls" にし、outline・holes・bends は空の配列にして、"plate" に数字だけを書く。展開の外形・曲げ線・控除・角の逃げはアプリが計算する。
- plate.outline: 前板の外形の頂点(外寸。原点は前板の左下、反時計回り、辺は縦か横だけ)。長方形なら4点。
- plate.walls: 側壁のある辺ごとに {"edge": 辺の番号, "depth": 側壁の外寸, "angle_deg": 90, "lip": 先端の返しの外寸(無ければ0)}。辺の番号は1から(頂点1→2が辺1、最後の頂点→頂点1が最後の辺)。全部の辺が同じなら {"edge":"all", ...} の1行でよい。
- plate.holes: 前板の穴(前板の外寸の座標。前板の左下が原点)。穴は、その穴が正面に描かれた面に置く。前板の図に描かれた穴は前板の穴。
- plate.wall_holes: 側壁の穴 {"edge", "along"(前板と同じ座標。横の辺ならX、縦の辺ならY), "from_free"(側壁の先端からの距離), "dia"}。
  ・(v5.0.69)側壁の開口(窓)・角穴は {"edge", "type":"rect", "along"(開口の中心), "from_free"(開口の中心まで), "w"(辺に沿った長さ), "h"(奥行の向きの長さ), "corner_r"}。長穴は type="slot"(w・h は端から端まで)。
  ・左右(上下)の向かい合う側壁に同じ穴・開口があるときは、"edge": [1, 3] のように辺の番号を並べてよい(アプリが両方に置く)。
  ・返しの上の穴は "on":"lip" を付け、from_free は返しの先端(いちばん外の縁)から測る。
- walls の edge も [2, 4] のように並べてよい。奥行の違う側壁は行を分ける。
- (v5.0.70)長い辺の側壁だけでなく、短い辺の小さな耳(例: 奥行20〜30の折り曲げ)も側壁として必ず書く。断面図で前板の端が少しだけ折れていれば、その辺に側壁がある。
  返す前に、walls の辺ごとの奥行を、側面図・断面図の寸法(例: 「300」「30」)と1つずつ照らし合わせる。
- 返しが側壁より短い(両端が逃げてある)ときは walls に "lip_inset"(片側の逃げ。例: 側壁の長さ420・返し400 → 10)、返しの先の角にRがあれば "lip_corner_r"。
例) 前板 200×100、4辺に奥行60の側壁、各側壁の先端に返し8、前板に 4-φ5(左右の端から20、上下の端から15):
 "plate": {"outline": [{"x":0,"y":0},{"x":200,"y":0},{"x":200,"y":100},{"x":0,"y":100}],
  "walls": [{"edge":"all","depth":60,"angle_deg":90,"lip":8}],
  "holes": [{"type":"circle","cx":20,"cy":15,"d":5},{"type":"circle","cx":180,"cy":15,"d":5},{"type":"circle","cx":20,"cy":85,"d":5},{"type":"circle","cx":180,"cy":85,"d":5}],
  "wall_holes": []}
例2) 前板 300×450、長い2辺(辺2・辺4)に奥行150の側壁で先端に返し20(返しの長さ430 → 両端10逃げ、先の角R4)、短い2辺(辺1・辺3)に奥行25の側壁。
 側面図に、側壁の開口(×印と「開口」)が 2×4-R8 で 400×60(側壁の先端から開口の中心まで 80)、2×3-φ6、下面図の返しに 4-φ6(返しの先端から8):
 "walls": [{"edge":2,"depth":150,"angle_deg":90,"lip":20,"lip_inset":10,"lip_corner_r":4},{"edge":4,"depth":150,"angle_deg":90,"lip":20,"lip_inset":10,"lip_corner_r":4},{"edge":1,"depth":25,"angle_deg":90,"lip":0},{"edge":3,"depth":25,"angle_deg":90,"lip":0}],
 "wall_holes": [{"edge":[2,4],"type":"rect","along":225,"from_free":80,"w":400,"h":60,"corner_r":8}, {"edge":[2,4],"along":60,"from_free":40,"dia":6}, …,
  {"edge":[2,4],"on":"lip","along":30,"from_free":8,"dia":6}, {"edge":[2,4],"on":"lip","along":420,"from_free":8,"dia":6}]
- 前板が縦横の辺だけで表せない(斜めの辺・円弧)・側壁の先にさらに側壁が続く、などの部品だけ outer_dims で外形を描く。

【すべてのビューの穴・開口を落とさない(v5.0.69。必須)】
正面図の穴だけを拾って、側面図・下面図・上面図の穴や窓を落とす間違いが多い。次の順で必ず確かめる:
1. 図面のビューを1つずつ全部見る(正面図・側面図・下面図・上面図・補助図・詳細図)。ビューごとに、そこに描かれた
   ・丸穴の指示(8-φ5、2×6-φ5 など)
   ・開口・窓・角穴・切り抜き(「開口」の文字、対角線の×印、R付きの長方形、□の寸法)
   を数える。×印の付いた長方形は「抜く開口」。見落としやすいので、小さな側面図・下面図ほど念入りに見る。
2. それぞれ、どの面の穴かを決めて置く: 前板の図 → plate.holes、側壁が正面に見える図(側面図など) → wall_holes、返しが正面に見える図(下面図など) → wall_holes の "on":"lip"。
   曲げ板(outer_dims・faces)でも同じく、その面の位置に置く。
3. 「2×6-φ5」は「2か所(2面)× 各6個 = 12個」、「2×4-R10」は「2つの開口の角 各4か所のR10」(開口2つ)。Rの指示を穴として数えない。
4. 検算用に、hole_callouts に丸穴・長穴の指示を書かれたとおりに(例: "8-φ5", "2×6-φ5", "4-φ5")、opening_callouts に開口・角穴を1つずつ(同じ開口が2つなら "2×開口 400×60" か2行)書く。
   アプリは「hole_callouts と opening_callouts の数の合計 = 答えの穴・開口の数」を確かめ、足りなければ読み直しになる。
5. 返す前に、ビューごとの数と答えの数を数え直す。notes に「穴・開口: 正面図 8-φ5・開口1、側面図 2×6-φ5・開口2、下面図 4-φ5」のように書く。

\(legPairRule)
\(gussetRule)
\(dimensionAccountRule)
【座標の決まり】
- 単位mm。原点は展開形の左下、Xは右、Yは上。outline は反時計回りの頂点の列(最初の点を最後に重ねない)。
- 曲げ板は developed_by="outer_dims"。曲げ線がすべて平行な部品(L字・Z字・コの字・ハットなど)は、断面の1つ目の面を一番下に置き、外寸を下から積み上げる。曲げ線は横の線(axis="y")で、position は外寸の積み上げ(1本目 = 1つ目の面の外寸)。曲げ線の上には板の左右の端の頂点を必ず置く。
- 曲げ線どうしが直交する部品(1つの面の、隣り合う2辺からそれぞれ別の面が曲がる。例: 正面の板の右の辺から立ち上がり、下の辺から底の板が曲がる)は、一列に並べてはいけない。展開図では、その面を中心に、隣の面を曲げた辺の側へ外寸どおりにつなげて、L字・T字の形に並べる。
  横の曲げ線は axis="y"(position = その Y)、縦の曲げ線は axis="x"(position = その X)。曲げ線が板の一部の範囲だけにあるときは start / end(横線なら X、縦線なら Y の範囲)を書く。
  どの面とどの面が、どの辺で曲げでつながっているかを、まず各ビューで確かめてから並べる。
- 平板は developed_by="flat"。bends は空。
- C面取り: 頂点に corner_type="chamfer"、corner_size。R: corner_type="radius"、corner_size=半径。円弧の辺: arc_to_next = {"cx","cy","clockwise"}。
- 「指示なき角はR1〜2」「糸面取り」などの一般注記は形に入れない。
- 丸穴 {"type":"circle","cx","cy","d"}。タップ穴は下穴径にする(\(taps))。「φ7後M6ナット溶接」はφ7。
- (v5.0.48)バーリング(「M4裏側凸バーリング」「バーリングタップ」など)の穴は、タップではなくバーリングの下穴径にする(\(burr))。表に無いサイズは、そのタップの下穴径より小さめに推定して check に書く。バーリングの穴も省かずに必ず穴として入れる。
- 長穴 {"type":"slot","x1","y1","x2","y2","width"}(x1,y1/x2,y2 は両端の半円の中心)。角穴 {"type":"rect","cx","cy","w","h","corner_r"}。
- 円弧長穴 {"type":"arc_slot","cx","cy","r","width","start_angle","end_angle"}(cx,cy=円弧の中心、r=長穴の中心線の半径、角度は度で0°=右・90°=上、start から反時計回りに end まで)。
- 円弧・Rを細かい点の列で書かない。
- 【寸法の起点】(v5.0.41)座標にする前に、寸法ごとに両端の補助線がどの線から出ているかを見る。外形の端とは限らない。
  ・一点鎖線(中心線)から測った寸法は、板の中心(または穴の中心)からの距離。例: 幅200の板で、切り欠きの中心と中心線の間が60なら、切り欠きの中心は左の端から 200÷2−60=40。端から60としない。
  ・穴・切り欠きの中心どうしの寸法(ピッチ)は、中心から中心。並んだ寸法は同じ起点から測った累進寸法か、隣どうしの直列寸法かを見分ける。
  ・左右対称の図(中心線があり、左右の穴が同じ形で並ぶ)で、片側だけに寸法があるときは、反対側も中心線で折り返した位置にする。
  ・(v5.0.75)曲げた面(フランジ)の穴を、ほかの図(平面図など)から写すときは、その寸法の補助線が「曲げの外側(立ち上がった面の外側の線)」と「フランジの先端」のどちらから出ているかを必ず見る。
    曲げの外側から測った寸法 d は、展開では「その面の外寸 − d」の位置になる(section の1行目の面は先端が Y=0。例: フランジ外寸50、曲げの外側から15 → Y=35)。
  ・同じ列に並ぶ穴(同じ補助線から測った穴)は、同じ Y にそろえる。寸法の無い位置は写真から推しはからず、同じ列・同じ補助線の穴に合わせて check に書く。
  ・正面図の穴の高さは、寸法線をたどって起点(上の面の外側の線など)からの足し算で出す(例: 上から24、そこから63 → 87)。
  ・座標が決まったら、全幅・全高・ピッチの寸法と食い違いがないかを足し算で確かめる(例: 切り欠きの左の端 + 幅 + 右の残り = 全幅)。
- 「本図通り1個・勝手反対1個」「②は①に対称」などは mirror_pair=true。quantity は本図通りの数。

【穴の位置は、図面の寸法と起点のまま書く(v5.0.77。座標の足し引きはアプリが行う)】
- 穴の cx・cy を自分で計算する代わりに、図面に書かれた寸法と、その寸法がどの線から測られているか(起点)を書く。
  "x_ref": {"from": "left" | "right" | "center", "d": 寸法}   left=展開の左の端から、right=右の端から、center=左右の真ん中から右へ(左はマイナス)
  "y_ref": 平板は {"from": "bottom" | "top" | "center", "d": 寸法}
           曲げ板(outer_dims)は {"face": 面の番号(section の何行目か。1から), "from": "prev" | "next" | "edge", "d": 寸法}
             prev = 1つ前の面との曲げの外側の線から、next = 次の面との曲げの外側の線から、edge = その面の先端(1行目・最後の面だけ)から
- 寸法をつないで測る(直列寸法)ときは、d に配列で書く(例: 上の端から24、そこから63 → "d": [24, 63])。アプリが足す。自分で足さない。
- 長穴は x_ref・y_ref で中心を書き、"length"(端から端)・"width"・"dir"("x"=横長 / "y"=縦長)。角穴は中心と w・h。
- 寸法が無く起点も決められない穴だけ、これまで通り cx・cy を書き check に理由を書く。寸法と起点で書いた穴には check を付けない。
- 起点は、寸法の補助線がどの線から出ているかで決める(【寸法の起点】)。曲げた面の穴は、曲げの外側からか先端からかを必ず見分ける。
例) section [上の面50, 縦の面100, 斜めの面50]。
 上の面の穴 φ9: 右の端から25、縦の面との曲げの外側から38 → {"type":"circle","d":9,"x_ref":{"from":"right","d":25},"y_ref":{"face":1,"from":"next","d":38}}
 縦の面の穴 M6: 左の端から72+30、上の面との曲げの外側から24+63 → {"type":"circle","d":5,"x_ref":{"from":"left","d":[72,30]},"y_ref":{"face":2,"from":"prev","d":[24,63]}}
 縦の面の長穴 幅7・長さ45: 中心が右の端から40、上の面との曲げの外側から27 → {"type":"slot","width":7,"length":45,"dir":"x","x_ref":{"from":"right","d":40},"y_ref":{"face":2,"from":"prev","d":27}}

【角の指示の検算(v5.0.101。必須)】
- corner_callouts に、その部品の外形の角の指示(C面取り・R)を、図面に書かれたとおりに1つずつ書く(例: "8-C3", "6-R5", "2-R10", "C10")。outline からではなく、図面の文字から書き写す。すべてのビューから集め、同じ指示を2回書かない。
  角穴・開口の角のR、曲げのR(内R)、ほかの部品の角、「指示なき角は…」の一般注記は入れない。無ければ空。
- 返す前に outline の角を数え、corner_callouts の数と同じか確かめる。切り欠きは、入口・底・出口の頂点を1つも落とさない。頂点を落とすと、図面に無い斜めの線になる。
- outline の隣り合う頂点を順にたどり、縦でも横でもない線が、図面でも本当に斜めかを確かめる。

【図の場所(v5.0.76)】
- 部品ごとに view_hint に、その部品の一番大きい面(穴の多い面)が正面に描かれた図の、写真の中の真ん中の位置を書く。
  photo=何枚目の写真か(1から)、x=左端0〜右端1、y=上端0〜下端1(だいたいでよい)。アプリの見比べ画面が、まずそこを探す。
  位置は「写真○・全体」の画像での位置で書く(拡大した画像での位置ではない)。拡大した画像は、細かい数字を読むためだけに使う。
  表題欄・部品表・注記ではなく、形の図(正面図・平面図など)の位置を書く。

【推定した所の印(必須)】
- 図面に寸法が無く、計算や推定で決めた頂点・穴には "check" に理由を短く書く(例: "寸法なし。R22.5の円弧から計算", "角度は写真から推定")。アプリはその所をオレンジ(要確認)で表示する。
- 図面の寸法どおりの所には check を付けない。

【返す JSON(この形だけ。```json で囲んでよい)】
{
 "format": "sheetmaster-1",
 "drawing_number": "", "title": "", "company": "", "product_number": "", "drawing_scale": "",
 "notes": [], "questions": [], "unused_dimensions": [],
 "parts": [
  {
   "part_name": "", "material": "", "thickness_mm": 0, "quantity": 1, "mirror_pair": false,
   "developed_by": "outer_dims", "bends_count": 1,
   "section": [{"name": "", "outer_length": 0, "how": "外寸の出し方"}],
   "outline": [{"x": 0, "y": 0}, {"x": 0, "y": 0, "check": "推定した頂点だけ。理由"}],
   "holes": [{"type": "circle", "d": 0, "x_ref": {"from": "left", "d": 0}, "y_ref": {"face": 1, "from": "next", "d": 0}}, {"type": "circle", "cx": 0, "cy": 0, "d": 0, "check": "寸法が無く推定した穴だけ。理由"}],
   "bends": [{"axis": "y", "position": 0, "angle_deg": 90, "start": null, "end": null}],
   "plate": "箱形・トレー形(developed_by=plate_walls)のときだけ。上の【箱形・トレー形】の形",
   "hole_callouts": ["図面の穴の指示を書かれたとおりに(例: 2-M5)。すべてのビューから"],
   "opening_callouts": ["開口・窓・角穴を1つずつ(例: 開口 350×200)。すべてのビューから。無ければ空"],
   "corner_callouts": ["外形の角のC・Rの指示を書かれたとおりに(例: 2-R10)。すべてのビューから。無ければ空"],
   "view_hint": {"photo": 1, "x": 0.5, "y": 0.5},
   "key_dimensions": [{"label": "全体の横", "value": 0, "axis": "x"}, {"label": "全体の縦(外寸の合計)", "value": 0, "axis": "y"}],
   "uncertain": [], "confidence": 0.9
  }
 ]
}
"""
    }
}

// MARK: - v5.0.69 穴・開口が足りないときの見直しの依頼

extension Prompts {
    static func missingFeaturesRequest(previousJSON: String, problems: [String]) -> String {
        let prev = previousJSON.count > 30000 ? String(previousJSON.prefix(30000)) : previousJSON
        return """
【見直しの依頼】あなたの前回の答えは、穴・開口の数が図面の指示より少なくなっています:
\(problems.map { "- " + $0 }.joined(separator: "\n"))

前回の答え:
\(prev)

図面のビューを1つずつ全部(正面図・側面図・下面図・上面図・補助図)見直し、落とした穴・開口(×印の付いた「開口」・窓・角穴を含む)を、その穴が正面に見える面に足してください。
箱形(plate_walls)なら、側面図の穴・開口は wall_holes(開口は type="rect")、下面図の返しの穴は wall_holes の "on":"lip"。
合っている所は変えずに、足した JSON 全体(format sheetmaster-1)を1つだけ返してください。
"""
    }
}

// MARK: - v4.4.0 数字だけ速く読む(AIは数字を読むだけ。展開の形はアプリが組み立てる)

extension Prompts {
    static func quickSystem(kind: ReadKind, tapTable: [TapDrillRow]) -> String {
        let taps = tapTable.map { "\($0.size)→φ\(Fmt.num($0.drill))" }.joined(separator: "、")
        return """
あなたは日本の板金工場の作業者です。客先の製作図(第三角法)の写真から、レーザーで抜く板1枚について、図面に書かれた数字だけを読み取ります。
形を描いたり展開を計算したりはしません(アプリが計算します)。深く考えず、書かれている寸法をそのまま拾ってください。
作業者が選んだ種類: \(kind.label)

【返す JSON(この形だけ)】
{
 "drawing_number": "", "title": "", "company": "", "product_number": "", "drawing_scale": "",
 "material": "", "thickness_mm": 0, "quantity": 1, "mirror_pair": false,
 "faces": [{"name": "", "length": 0, "width": 0, "x": 0, "check": ""}],
 "bend_angles": [],
 "corners": [{"face": 0, "at": "bottom_left", "type": "chamfer", "size": 0}],
 "holes": [{"face": 0, "type": "circle", "x": 0, "y": 0, "d": 0, "check": ""}],
 "hole_callouts": [],
 "notes": [], "questions": []
}

【表題欄】drawing_number(図番)、title(品名)、company(図面を出した会社。無ければ空)、product_number(製番。赤いスタンプも見る)、material(材質)、thickness_mm(板厚)、quantity(数量)。読めない所は空。推測で埋めない。

【faces(面)】
- 平板: 面は1つ。length = 縦の寸法、width = 横の寸法、x = 0。
- 曲げ板: 断面図(板が細い二重線で折れ線に見える図)を見て、端の面から曲げの順に、面を1つずつ並べる。
  length = その面の外寸(両端の曲げの外側から測った長さ。端の面は自由端まで)。内側から測った寸法しか無ければ板厚を足す。
  width = その面の幅(曲げ線に沿った長さ)。x = 1つ目の面の左端から、その面の左端までのずれ(幅がそろっていれば0)。
- bend_angles: 曲げの角度。90°以外の曲げがあるときだけ、面の数−1 個を順に書く。全部90°なら空。
- 図面に手書きの展開寸法(L=…)や「外」「内」の書き込みがあれば、それに合わせる。
- 面が長方形でない(斜めの辺・切り欠き・円弧の端など)ときは、その面を囲む長方形で書き、questions に「○○の面は長方形でない(斜辺あり)」のように書く。

\(legPairRule)
\(gussetRule)
\(dimensionAccountRule)
【面の中の座標(単位mm)】
- どの面も、左端が x=0、下の端が y=0。1つ目の面の下の端は自由端。2つ目からの面の下の端は、前の面との曲げの側。
- 穴の位置は、図面の寸法から、その面の中の x, y に直す。

【holes】face は faces の番号(0から)
- 丸穴 {"face","type":"circle","x","y","d"}。「4-φ7」は4個に分けて書く。タップ穴は下穴径(\(taps))。「φ7後M6ナット溶接」はφ7。
- 長穴 {"face","type":"slot","x","y","length","width","angle"}(x,y は長穴の中心、length は全長、angle は 0=横長・90=縦長)。
- 角穴・開口 {"face","type":"rect","x","y","w","h","r"}(x,y は中心、r は角のR。無ければ0)。
- 図面に無い穴を作らない。円弧長穴など、この3種類で書けない穴は questions に書く。

【推定した所の印】図面に寸法が無く、計算や推定で決めた面の寸法・穴の位置には "check" に理由を短く書く(例: "寸法なし。全体から引き算")。図面どおりの所は空にする。アプリはその所をオレンジ(要確認)で表示する。

【corners】面の角のC面取り("chamfer")とR("radius")。at は bottom_left / bottom_right / top_left / top_right。「指示なき角はR1〜2」「糸面取り」などの一般注記は入れない。

【その他】
- hole_callouts: 図面の穴の指示を書かれたとおりに(例 "2-M5", "4-φ7")。
- mirror_pair: 「本図通り1・勝手反対1」「②は対称」などがあれば true(quantity は本図通りの数)。
- notes・questions は各3件以内、短く。
"""
    }
}

// MARK: - v4.5.0 向かい合う2枚のL字の脚(コの字1枚と取り違えない)

extension Prompts {
    /// 天板・ベースの下に、向かい合う2枚の脚(ブラケット)が溶接される図面で、
    /// 2枚のL字を「コの字1枚」と読み違えないための決まり。すべての読み方の指示文に入れる。
    static let legPairRule = """
【向かい合う2枚の脚・ブラケット(コの字1枚と取り違えない。v4.5)】
- 天板・ベース板の下に、2枚の立ち板が向かい合って溶接される図面がよくある。側面図で、各立ち板の上端から外側へフランジが出ている形(┐ ┌ のように、フランジが互いに反対の外側を向く)は、L字の板が2枚。コの字1枚ではない。
- コの字1枚と言えるのは、2枚の立ち板の"間"を、底(または天)の面が板の線でつないでいるときだけ(└─┘ の形)。
- 次のどれか1つでも当てはまれば、立ち板の間をつなぐ面は無い(L字2枚):
  ① 平面図の破線(隠れ線)の四角が2つに分かれていて、間にすき間がある
  ② そのすき間の真上の天板に穴が開いている(つなぐ面があれば穴がふさがる)
  ③ 側面図の寸法が「フランジ・すき間・フランジ」の並び((10) 40 40 40 (10) など)で、すき間の所に板の線が無い。すき間の寸法(公差付きのことが多い)は板の面ではない
- L字の脚の面は2つ: フランジ(天板に当たる面。外寸)と立ち板(フランジの外面から先端までの外寸)。曲げ1回。立ち板の正面図が台形なら、その台形の上辺(曲げ側)・下辺(先端)・まっすぐな部分の高さをそのまま使う。
- 同じ形の脚が2枚なら1部品にまとめて quantity=2(1台あたり)。左右対称の形なら勝手違いにしない。
- 立ち板の穴・高さの寸法が、天板の上面から測られているか、天板の下面(フランジの外面)から測られているかを、寸法線の起点で確かめる。分からなければ questions に書く。
"""
}

// MARK: - v5.0.36 組立品は「洗い出し → 1枚ずつ展開(同時に)」の2段で読む
//  v5.0.35 までは組立品も1回のAI呼び出しで全部の板を描かせていたため、板が多い図面では考える量が足りず、
//  手書きのメモがある板だけを長方形で出して、残りは「部品の分け方を教えてください」と質問で返していた。
//  段1で板の一覧と各板の受け持ち(どのビューに描かれ、どの穴・開口が付くか)を決め切り、
//  段2で板ごとに別々のAI呼び出しで外形・穴を描く(同時に送るので待ち時間は1枚分)。
//  段1と段2は同じ指示文・同じ画像を使う(画像と指示文はAIに覚えさせ、2回目以降は安く速く読む)。

extension Prompts {
    static let planMarker = "【段1: 部品の洗い出し】"
    static let partMarker = "【段2: 1枚の展開】"

    static func assemblySystem(tapTable: [TapDrillRow], burring: [TapDrillRow] = AppSettings.defaultBurring) -> String {
        chatPrompt(tapTable: tapTable, burring: burring) + """


━━━━━━━━━━━━━━━━━━━━
【組立品(溶接・ボルトで組む、板が2枚以上の図面)の読み方。上の指示より優先】
この図面は2段に分けて読みます。どちらの段かは、ユーザーの文の先頭(\(planMarker) / \(partMarker))で指定します。
写真は「全体」と「拡大(タイル)」で渡します。小さい数字は拡大画像で、位置関係は全体画像で読みます。

""" + assemblyRules
    }

    /// v5.0.36: Claude(チャット)に送る指示文。組立品を選んでいるときは組立品の決まりも付ける
    static func chatPrompt(tapTable: [TapDrillRow], kind: ReadKind, burring: [TapDrillRow] = AppSettings.defaultBurring) -> String {
        guard kind == .assembly else { return chatPrompt(tapTable: tapTable, burring: burring) }
        return chatPrompt(tapTable: tapTable, burring: burring) + """


━━━━━━━━━━━━━━━━━━━━
【組立品(板が2枚以上)の読み方。上の指示より優先】
まず板の一覧(どの面を受け持ち、どの穴・開口が付くか)を決め、次に1枚ずつ外形・穴を描いて、parts にすべての板を入れてください。

""" + assemblyRules + chatAssemblySteps
    }

    /// v5.0.60: Claudeのチャットで組立品を読むときだけ付ける手順(アプリの自動読み取りには入れない)。
    ///  複雑な図面を、図ごとの拡大・穴の突き合わせ・箱として閉じるかの確認・作業者への質問の順で読む
    static let chatAssemblySteps = """


━━━━━━━━━━━━━━━━━━━━
【チャットで読むときの手順(v5.0.87)】
作業者は答えをアプリで図面と見比べて直すので、質問で止めずに、最初の返事で JSON を出してください。

1. 図ごとに読む
- まず用紙の中の図(正面図・側面図・下面図・背面図・断面図など)と、線で囲まれた枠を全部挙げ、枠ごとに書かれた材質・数量と対応づける。
- 小さい数字・線は、画像のその部分を拡大して読む(画像を切り出して拡大できるなら、図ごとに切り出す)。
- 紙の折り目・汚れ・かすれで線が消えていることがある。左右対称の形で片側だけ線が無いときは、対称として読む。
- 別の枠で材質・数量が書かれた図は、別の部品か、製品に含まれない治具のことがある。分からなければ部品に入れ、part_name に「(推定)」を付ける。

2. 相手の穴を突き合わせる
- 位置が同じ穴は、組み付く相手どうし。タップの相手の板には馬鹿穴(逃げ穴)が要る。例: 「手前t1.5はφ6穴、中側t2へM5タップ」は、t1.5 の板にφ6、裏に重なる t2 の板に M5 タップ。
- 板どうしが重なる所(天面の裏の補強板、外板の内側の板など)では、タップの上の板に馬鹿穴があるかを確かめる。
- ある図の穴の位置(端から○・上から○)が、別の図の板の穴と一致したら、その2枚はそこでねじ止めされる。

3. 箱として閉じるかを確かめる
- 天面・底・前・後ろ・左・右の面を1つずつ挙げ、どの板が受け持つかを決める。どの板も受け持たない面が残ったら、開いているのか、板が足りないのかを考える(図面の別の枠の板がふさぐことが多い)。
- 正面図で外形の内側にもう1つの輪郭(門形など)が見えるときは、外板の折り返しか、内側に入る別の板。側面図の破線や「中側」「手前」の注記で見分ける。前と後ろで脚の幅・上の帯の寸法が違えば、別の板。

4. 最初の返事で sheetmaster-1 の JSON を出す(v5.0.87。作業者に質問して止めない)
- 説明は板の一覧を数行(名前・平板か曲げ板・おおよその大きさ)だけにして、そのあと JSON を1つ出す。質問の一覧は出さない。
- 分からない所は、板金の一般的な作り方でいちばんありそうな形に決めて出し、推定した頂点・穴に check、部品に uncertain を短く書く(アプリがオレンジで知らせ、作業者がチェックの画面で直す)。
- おおよその形が出ていればよい。細かい寸法を確かめるために作業者を待たせない。
- 実在を確かめられない板も、part_name に「(推定)」を付けて入れる(作業者が消せる)。
- 作業者があとから訂正を送ってきたら、毎回 JSON 全体を出し直す(直した部品だけにしない。アプリは JSON 全体を貼り付けて使う)。「無い」と言われた板は消す。
"""

    static let assemblyRules = """
■ 絶対の決まり(v5.0.36)
- 作業者は図面を読めない。「部品の分け方を教えてください」「どの部品に属しますか」のような、作業者に判断を返す質問をしない。
  分からない所も、板金の一般的な作り方でいちばんありそうな答えに決めて出し、決めた理由を check / uncertain に短く書く(アプリがオレンジで知らせ、作業者が図面と見比べて直す)。
- 板を漏れなく出す。部品が多すぎるのは構わない(作業者が消せる)。足りないと作業者は直せない。
- 手書きの展開メモ(「200 / 70.7 / 150 L=420.7」の形)がある板だけを出して終わりにしない。メモの無い板(前板・後板・側板・天板・底板・妻板など)も、ビューの外形線から必ず出す。
- 長方形に丸めない。ビューの外形に斜辺・段・くびれ・切り欠き・C面取り・R があれば、そのとおりの頂点にする。開口(× 印の四角)・穴・長穴も全部入れる。

■ ビューの読み方
- 第三角法: 正面図の上に平面図、右に右側面図、左に左側面図、下に下面図。断面図(A-A、C-C など)は切断の矢印の位置で切った形。アイソメ図(立体図)で全体の形を先につかむ。
- 実線は見える辺、破線は隠れた辺(奥・内側にある辺)。破線の面も実在する。
- 1つの板の実際の形(実形)は、その板が正面を向いているビューにだけ描かれる。他のビューでは線(板厚)にしか見えない。
- 板厚の二重線や、曲げの角の小さな丸み・接線(細い線)は「曲げ」。ビューの中で外形がまっすぐ一続きなのに途中に線があれば、そこは曲げか溶接の継ぎ目。

■ 板の分け方(一般的な作り方)
- 同じ材質・板厚で、まっすぐな辺を1本共有する面どうしは、曲げで1枚にするのが基本(溶接を減らす)。
- 別の板にするのは: 展開すると他の面と重なる面(コの字の両端をふさぐ面・箱の4枚目の壁)/板厚・材質が違う/溶接の印・継ぎ目の線がある/共有する辺が一直線でない(斜辺・くびれ・段で折れる)。
- 正面図の輪郭に斜辺・くびれ・段がある箱(ホッパー・受箱など)は、前板と後板は「正面図の外形どおりの平板」(後板は左右反転の形)、左右の壁は「輪郭に沿って何回も曲げた帯状の板(幅=奥行)」になりやすい。帯の各面の長さは、輪郭の各辺の長さ(斜辺は 100×√2=141.4 のように計算)。
- 手書きの展開メモの数字の列は、曲げ板1枚の断面に沿った各辺の長さと展開長(L=)。「外」「内」は外寸・内寸、「−0.8」などは控除。その板の幅は、断面が描かれたビューと直角の方向の寸法(奥行など)。手書きの立体スケッチはその板の作り方。
- 天板・底板・受け板・補強板・妻板(部品表に無い板)も板として数える。溶接ナット・ボルトなどの購入品は板にしない。
- 同じ形の板が2枚(左右の側板など)なら1つにまとめて quantity=2。左右で穴の位置だけ違えば mirror_pair=true。

■ 穴・開口の受け持ち
- 図面の穴・開口の指示(「4-φ9後M8ナット溶接」「2×4-M4」「開口 300×150」「2×2-φ12」)を1つ残らず、どの板に付くかを決める。
  その指示が描かれたビューで、穴が正面に見えている板に付く。「2×」は「同じものが2か所(左右の板など)」の意味が多い。
- C面取り・R(斜めの角の「C10」、「2-R5」)も、どの板のどの角かを決める。
"""

    /// 段1でユーザーの文として送る
    static func planRequest(kind: ReadKind, hints: String) -> String {
        var s = planMarker + """

この図面の板をすべて洗い出し、次の JSON を1つだけ返してください(sheetmaster-1 ではなく、この形)。座標・外形はまだ描かない(段2で描く)。
{
 "format": "sheetmaster-plan",
 "drawing_number": "", "title": "", "company": "", "product_number": "", "drawing_scale": "",
 "material": "", "thickness_mm": 0, "quantity": 1,
 "views": [{"name": "正面図", "where": "用紙の中央", "shows": "このビューに正面を向いて見える板・面"}],
 "box_faces": [{"face": "前・後・左・右・上・底・斜面・段の面など、立体の面を1つずつ", "plate": "その面を作る板の id"}],
 "callouts": [{"text": "図面の穴・開口・面取りの指示を書かれたとおりに", "view": "描かれたビュー", "plate": "付く板の id"}],
 "handwritten": ["手書きの展開メモ・スケッチを書かれたとおりに(例: 200 / 70.7 / 150 L=420.7)"],
 "plates": [
  {
   "id": "P1", "name": "前板", "quantity": 1, "mirror_pair": false,
   "material": "", "thickness_mm": 0,
   "faces": "この板が受け持つ立体の面(例: 前面の全体。曲げ板なら 左壁の上段→斜面→左壁の中段)",
   "made_by": "平板 または 曲げ(曲げの数と角度)",
   "shape_view": "外形を読むビュー(例: 正面図の外形線。曲げ板は 断面=○○図/各面の幅=○○図)",
   "section": "曲げ板の断面の各辺の外寸(手書きメモがあればそれ。例: 200 / 70.7 / 150)。平板は空",
   "size": "展開のおおよその大きさ(例: 600 × 800)",
   "features": ["この板に付く穴・開口・切り欠き・面取りを全部(例: 開口300×150 ×2、2×4-M4、上の角C10 ×2)"],
   "joins": "隣の板とのつなぎ方(例: 左右の縁で側板と溶接)",
   "check": "推定で決めた所と理由(図面どおりなら空)"
  }
 ],
 "notes": [], "questions": []
}
- box_faces のすべての面に plate を入れる(作る板の無い面を残さない)。callouts のすべてに plate を入れる。
- questions は、作業者が図面の外の情報(現場の決まり等)で答えるしかないことだけ、2件以内。板の分け方・穴の受け持ちは質問にせず、決めて check に書く。
- 図面の種類として作業者は「\(kind.label)」を選んでいる。
"""
        let h = hints.trimmingCharacters(in: .whitespacesAndNewlines)
        if !h.isEmpty { s += "\n\n【作業者からの前提(最優先)】\n" + h }
        return s
    }

    /// 段2でユーザーの文として送る(v5.0.37: 1回で何枚かまとめて読む)
    static func partRequest(planJSON: String, plates: [(id: String, name: String)], hints: String) -> String {
        let list = plates.map { "id=\($0.id)(\($0.name))" }.joined(separator: "、")
        var s = partMarker + """

段1で決めた部品の一覧は次のとおり。このうち \(list) の板\(plates.count > 1 ? "(\(plates.count)枚)" : "")だけを、上の【座標の決まり】で展開して、sheetmaster-1 の JSON を1つ返してください。
parts には、この板を上の順に1枚ずつ入れ、各部品に "plate_id"(段1の id)を書く。
\(planJSON)

- それぞれの板の features に書いた穴・開口・切り欠き・面取りを、1つ残らず outline / holes に入れる。hole_callouts には、その板に付く指示だけを書く。
- 外形は shape_view のビューの線どおり(斜辺・段・くびれ・切り欠き・C・R)。長方形に丸めない。曲げ板は section の外寸を積み上げ、各面の形は、その面が正面に見えるビューで読む。
- 寸法の無い所は、ビューの他の寸法からの引き算・比例で決めて check に理由を書く。読めないからと省かない。
- 一覧が間違っていると気づいたら、その板については正しいと思う形で描き、uncertain に「段1の一覧と違う: …」と書く。
- 作業者への質問は書かない(questions は空)。迷った所は uncertain / check に書く。
- drawing_number などの表題欄は空でよい(アプリが段1の値を使う)。
"""
        let h = hints.trimmingCharacters(in: .whitespacesAndNewlines)
        if !h.isEmpty { s += "\n\n【作業者からの前提(最優先)】\n" + h }
        return s
    }
}

// MARK: - v5.0.80 細い二重線でしか見えない溶接の板(補強板・リブ・仕切り板)を落とさない

extension Prompts {
    /// 正面図・上面図では厚みの二重線(例: 4)にしか見えず、側面図にだけ形(三角など)が描かれる溶接の板を、
    /// 曲げ板の一部の線と見なして部品から落とす間違いを防ぐ。すべての読み方の指示文に入れる。
    static let gussetRule = """
【線にしか見えない溶接の板(補強板・リブ・仕切り板)を落とさない(v5.0.80。必須)】
- 曲げ板の内側に、別の板(三角の補強板・リブ・仕切り板)が立てて溶接されていることがよくある。この板は、
  ・正面図・上面図では、面を横切る細い二重線(または破線の二重線)にしか見えない。その幅に板厚の寸法(例: 「4」)と、端からの位置(例: 「200」)が付いていることが多い
  ・側面図(その板が正面に見える図)にだけ、三角・台形などの形が描かれている
- 次のどれか1つでもあれば、それは別の部品。曲げ板の線・曲げ線・中心線と見なさない:
  ① 正面図・上面図で、面の中を端から端まで(または途中まで)走る二重線があり、その間に板厚の寸法が付いている
  ② 側面図で、曲げ板の折れ線の内側に、斜めの辺を持つ形(三角・台形)が描かれている。その角にR(例: 2-R5)が付いている
  ③ 上面図で、天板の下に隠れ線の二重線が奥行の向きに走っている
- その板は、側面図の形を外形にして developed_by="flat" の部品にする。斜めの辺の端の位置(例: 前の端から50・天板の下から15・外側から15)を寸法どおりに使い、曲げ板の内側に沿う辺は、曲げ板の外寸から板厚を引いた内側の線に合わせて check に書く。
- 曲げ板に勝手違い(mirror_pair)があっても、補強板が左右対称の位置・形なら mirror_pair=false にして、quantity に本図通りと勝手違いを合わせた数を入れる(例: 本図1・勝手違い1 → quantity=2)。
- 返す前に、正面図・上面図の二重線と、側面図の斜めの辺の形を数え直し、すべて parts に入っているかを確かめる。notes に「溶接の板: 正面図の二重線(左から200・t4)=側面図の三角の板」のように書く。
"""
}


// MARK: - v5.0.86 寸法の割り当て(余った寸法は、見落とした板・欠きの合図)
//  受箱(DM192151J-M001)で、左側面図だけに描かれた板(370・255・15)を見落とし、
//  前板と一体の左側板を別の板にし、左側板の上の欠きを読まなかった。その教訓。

extension Prompts {
    static let dimensionAccountRule = """
【寸法の割り当て(v5.0.86。必須)】
- 図面の寸法の数字を1つずつ挙げ、どの板の、どの辺・穴・欠き・曲げの寸法かを決める。返す前に、割り当てられなかった寸法が残っていないかを数え直す。
- 余った寸法は「板を見落としている」か「欠き・段・耳を読み落としている」合図。次の順で行き先を探す:
  ① その寸法が描かれたビューにだけ外形がある形(側面図・下面図にだけ描かれた四角・台形・耳の付いた形)は、別の板として parts に入れる(part_name に「(推定)」を付け、check に根拠の寸法を書く)
  ② ある板の高さ・幅が、つながる板と違う(例: 側板が前板より短い)なら、その差の所は欠き。外形に入れる
  ③ どちらでもなければ unused_dimensions に書く(作業者への質問にはしない)
- 側面図だけに描かれた板は、正面図では線にしか見えない。側面図の外形線を、側板の外形と別に必ず確かめる(側板の線と重なっている形・はみ出している形は別の板)。
- 前板・底板と側板が、まっすぐな辺を1本共有していれば、曲げで1枚にするのを基本にする(前板の左の辺から左側板を曲げる、など)。段・斜めの辺に沿う側板だけを別の帯にする。
- 一体で曲げた側板の高さ(長さ)が前板より短いときは、短い分を欠きとして外形に入れる(側板の幅まるごと四角く欠く形が多い)。
- notes に「寸法の割り当て: 全○個、余り○個(行き先: …)」と書く。
"""
}


// MARK: - v5.0.88 図面をまとめて読む(sheetmaster-batch)

extension Prompts {
    /// 図面ごとに、写真の番号・種類・前提を並べて、1件ずつ別の製品として読ませる
    static func batchPrompt(base: String, drawings: [(photos: [Int], kind: ReadKind, hints: String)]) -> String {
        var t = base + """


━━━━━━━━━━━━━━━━━━━━
【まとめて読む(sheetmaster-batch。v5.0.88)。この部分は上の「返す JSON」の形より優先】
この依頼には、別々の図面が \(drawings.count) 件あります。写真の割り当て:

"""
        for (i, d) in drawings.enumerated() {
            let nums = d.photos.map { "写真\($0)" }.joined(separator: "・")
            t += "・図面\(i + 1) = \(nums)(\(d.kind.label))"
            let h = d.hints.trimmingCharacters(in: .whitespacesAndNewlines)
            if !h.isEmpty { t += " 前提: " + h.replacingOccurrences(of: "\n", with: " / ") }
            t += "\n"
        }
        t += """

■ 1件ずつ、まったく別の製品として正確に扱う(必須)
- 図面どうしは関係のない別の製品。ほかの図面の寸法・穴・材質・板厚・数量・会社名・図番・製番を、絶対に使わない・混ぜない。似た図面でも、その図面の写真に書かれた値だけを使う。
- 1件ごとに、上の手順(図ごとに読む・寸法の割り当て・穴と開口の数え直し・推定した所の check)を最初から最後まで行い、読み終えてから次の図面に進む。
- 後ろの図面ほど雑にならないように、どの図面も1件目と同じ丁寧さで読む。途中で省略しない。
- 図面ごとに、表題欄の図番・品名がその図面の写真のものかを確かめる。写真に図番が無ければ空にする(ほかの図面の図番を写さない)。
- 1件の写真が2枚以上(全体と拡大など)のときは、その図面の写真だけを合わせて読む。

■ 答えの形(JSON を1つだけ)
{"format": "sheetmaster-batch", "drawings": [
  {"photos": [1], "drawing_number": "", "title": "", "company": "", "product_number": "", "drawing_scale": "",
   "notes": [], "questions": [], "unused_dimensions": [], "parts": [ 上の「返す JSON」の parts と同じ形 ]},
  {"photos": [2], …}
]}
- drawings は図面の数(\(drawings.count)件)と同じ件数・同じ順番にする。各図面の photos に、その図面の写真の番号を必ず書く。
- 説明は図面ごとに1〜2行だけにする。答えが長くて途中で切れたら、作業者が「続けて」と送るので、切れた所から続きを書く。
"""
        return t
    }
}

// MARK: - v5.0.96 答えの最初と最後に「最後まで出てからコピー」の案内を Claude に書かせる
extension Prompts {
    /// Claude の答えが出ている途中で上のコピーを押すと、データが途中までしかコピーされない。
    /// 答えの一番最初(すぐ画面に出る所)と一番最後に、案内の1行を Claude 自身に書かせる。
    static let copyNotice = """


【答えの最初と最後に書く案内(必須)】
- 答えの一番最初の行に、次の1行をそのまま書く(前に何も書かない):
⚠️ まだコピーしないでください。答えが最後まで出て「✅ ここまでです」が出てから、答えの一番下のコピーボタン(⧉)を押してください。
- JSON を書き終えたあと、答えの一番最後の行に、次の1行をそのまま書く:
✅ ここまでです。この下のコピーボタン(⧉)を押して SHEET MASTER に戻ると、自動でペーストされて図面が表示されます。
- この2行は JSON の外に書く(JSON の中には入れない)。
"""

    /// v5.0.100: 結果の画面の読み直し(ボタンで置き換える)用。こちらは自動では取り込まない
    static let copyNoticeManual = """


【答えの最初と最後に書く案内(必須)】
- 答えの一番最初の行に、次の1行をそのまま書く(前に何も書かない):
⚠️ まだコピーしないでください。答えが最後まで出て「✅ ここまでです」が出てから、答えの一番下のコピーボタン(⧉)を押してください。
- JSON を書き終えたあと、答えの一番最後の行に、次の1行をそのまま書く:
✅ ここまでです。この下のコピーボタン(⧉)を押して、SHEET MASTER の「答えをペーストして置き換える」を押してください。
- この2行は JSON の外に書く(JSON の中には入れない)。
"""
}

# wallmon v1 設計書: 常駐アプリによるデスクトップレベル描画

状態: 承認待ち (実装未着手)

## 0. 概要

### 現行 (v0) の構造と問題

v0 は launchd から 10 秒ごとに起動される CLI で、毎回サブプロセスを約 7 個 (`scutil`, `tailscale`, `ipconfig`, `top`, `vm_stat`, `sysctl`, `osascript`) 起動して統計を集め、画面全体の PNG を描いてシステム壁紙に設定する。

- 同じパスを再設定しても macOS は壁紙を再読込しないため、ファイル名を毎回変える / 2 ファイルを交互に使う回避策が必要
- 壁紙を設定するたびに「設定 > 壁紙」のギャラリーに項目が登録される
- 10 秒ごとにサブプロセス群と PNG エンコードが走る
- 表示の更新頻度がデータではなく壁紙設定の仕組みに縛られる

### v1 の方針

常駐する macOS アプリが、デスクトップレベルのボーダーレスウィンドウに同じ内容を直接描く。システム壁紙は常駐プロセスからは一切触らない。

表示内容は v0 と同一: 大きなタイトル (ホスト名)、Tailscale IP、LAN IP、CPU 履歴チャート、MEMORY 履歴チャート、DISK バー + 空き容量、Load Average、最終更新時刻 (更新アイコン + 時計)。背景色がマシン識別の主シグナルである点も変わらない。

### 主要な決定事項

| 項目 | 決定 |
| --- | --- |
| ウィンドウレベル | デスクトップアイコンの下 (`kCGDesktopWindowLevel`)、マウスイベント無視 |
| 描画 | AppKit のウィンドウ + Core Animation レイヤーツリー (`CATextLayer` / `CAShapeLayer`)。`draw(_:)` なし |
| 統計 | すべてプロセス内のネイティブ API。サブプロセス 0 |
| Tailscale IP | `getifaddrs` で `utun*` 上の 100.64.0.0/10 アドレスを探す |
| サンプリング | 2 秒間隔、履歴 300 サンプル (= 10 分)、メモリ上のリングバッファ |
| リソース目標 | CPU 平均 0.3% 以下 (1 コア = 100%)、メモリフットプリント定常 40 MB 以下 / ピーク 60 MB 以下 |
| 起動 | `~/Library/LaunchAgents` の LaunchAgent + `KeepAlive` |
| 設定 | 既存 6 キーをそのまま + `interval` のみ追加。ファイル変更で即時反映 |
| ビルド | SwiftPM の実行ターゲット + Makefile で `.app` を組み立て、ad-hoc 署名 |
| システム壁紙 | 背景色 + タイトルだけの静的画像を移行時に 1 回だけ設定 |

### スコープ外

- 新しい表示項目 (コア別 CPU、ネットワーク転送量、GPU など)
- メニューバー項目・設定 UI
- ロック画面 / ログインウィンドウ上でのライブ表示 (技術的に不可。1.6 参照)

---

## 1. ウィンドウ配置

### 1.1 レベル: デスクトップアイコンの下

`window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))` とし、`orderFrontRegardless()` で同レベルにあるシステム壁紙ウィンドウの前面に出す。デスクトップアイコンは `kCGDesktopIconWindowLevel` (デスクトップ + 20) にあるので、wallmon はその下になる。

アイコンの下にする理由:

- 接続した瞬間に必要な情報 (背景色・タイトル・IP・チャート) は画面左側に並ぶ。Finder のアイコンは既定で右端から並ぶので、通常は重ならない
- アイコンの上に置くと、アイコンが隠れて見えなくなる。マウスイベントを透過させても「見えないものをクリックする」ことになり実用にならない
- アイコンの下 + `ignoresMouseEvents = true` なら、クリック・右クリック・ドラッグ&ドロップはすべて Finder のデスクトップに届き、デスクトップは今まで通り使える

アイコンを左側に大量に並べると情報に重なるが、その場合もアイコンが読める方が正しい優先順位と判断する。

### 1.2 ウィンドウ属性

ディスプレイごとに 1 枚、`NSScreen.frame` 全体 (メニューバー領域を含む) を覆う。

| 属性 | 値 | 理由 |
| --- | --- | --- |
| `styleMask` | `.borderless` | タイトルバー・枠なし |
| `isOpaque` / `backgroundColor` | `true` / 設定の `background` | 合成コスト最小。レイヤー構築前でも背景色が出る |
| `hasShadow` | `false` | |
| `ignoresMouseEvents` | `true` | クリックを Finder に通す |
| `canBecomeKey` / `canBecomeMain` | `false` | フォーカスを奪わない |
| `collectionBehavior` | `[.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]` | 下記 |
| `isExcludedFromWindowsMenu` | `true` | |
| `hidesOnDeactivate` / `canHide` | `false` / `false` | Cmd-H や非アクティブ化で消えない |
| `animationBehavior` | `.none` | |
| `isReleasedWhenClosed` | `false` | ディスプレイ構成変更時に自前で破棄を管理する |
| `sharingType` | 既定 (`.readOnly`) | 画面共有・スクリーンショットに写る必要がある |

`collectionBehavior` の意味:

- `.canJoinAllSpaces`: すべての Space に表示される。Space ごとの壁紙設定に依存しない
- `.stationary`: Mission Control / Exposé で縮小・移動されず、壁紙のようにその場に留まる
- `.ignoresCycle`: Cmd-` のウィンドウ巡回に入らない
- `.fullScreenNone`: フルスクリーン化の対象にならない

### 1.3 フルスクリーンアプリ使用中

フルスクリーン Space でも wallmon のウィンドウは存在するが、フルスクリーンウィンドウの背後で完全に隠れる。これは意図通り (フルスクリーンアプリの上に統計を重ねない)。隠れている間は `occlusionState` が非可視になるので描画更新を止める (4.3)。サンプリングは継続するので、デスクトップに戻った瞬間に連続した履歴が表示される。

### 1.4 ディスプレイごとのウィンドウ

- `NSScreen.screens` の各要素に 1 ウィンドウ。`CGDirectDisplayID` (`deviceDescription["NSScreenNumber"]`) をキーに辞書で管理する
- 全ディスプレイに同じ内容を出す。v0 は主ディスプレイの寸法で描いた 1 枚を全ディスプレイに貼っていたが、v1 はディスプレイごとに自分の寸法でレイアウトする
- レイアウト単位は `u = min(W / 1728, H / 1117, 1)` を使う。基準サイズ (1728 × 1117 pt) より小さいディスプレイでは同じ見た目の比率で縮み、大きいディスプレイではパネルは基準サイズと同じ大きさのままになる
- ミラーリング中は `NSScreen.screens` に代表の 1 枚しか出ないので、特別扱いは不要

### 1.5 リモートデスクトップの仮想ディスプレイと実行時の構成変更

画面共有の高パフォーマンスモードは接続時にクライアントに合わせた仮想ディスプレイを作り、切断時に破棄する。ラック内のモニタなしマシンでは、接続のたびにディスプレイの数・解像度・スケールが変わりうる。

- `NSApplication.didChangeScreenParametersNotification` を購読し、250 ms デバウンスしてから「あるべきウィンドウ集合」と現在の集合を突き合わせる (追加 / 削除 / `setFrame`)
- 突き合わせのたびに全ウィンドウで `orderFrontRegardless()` を呼び直す。Space 切替 (`NSWorkspace.activeSpaceDidChangeNotification`) とスリープ復帰時にも呼び直し、壁紙ウィンドウより前にいることを保つ
- スケール変更 (1x ⇔ 2x) は `viewDidChangeBackingProperties` で全レイヤーの `contentsScale` を更新する
- `NSScreen.screens` が空 (ディスプレイなし) の状態を正常系として扱う。ウィンドウ 0 枚のままサンプリングだけ続け、ディスプレイが現れたら作る。これにより、接続した時点で直近 10 分の履歴が埋まっている

### 1.6 ログインウィンドウ / ロック画面 (制限事項)

| 状況 | 見えるもの | 備考 |
| --- | --- | --- |
| ログイン前 (起動直後・ログアウト後) | wallmon は出ない | ユーザーセッションがなくプロセスが動いていない。対応しない |
| ロック画面 | wallmon は出ない。システム壁紙が出る | ロック画面はユーザーのウィンドウより上のシールドで覆われる。ライブ表示は不可 |
| ログイン直後〜wallmon 起動まで (1〜3 秒程度) | システム壁紙 | |
| wallmon クラッシュ〜再起動 (最大 10 秒) | システム壁紙 | |

ライブ表示ができない場面で見えるのはシステム壁紙なので、そこに「背景色 + タイトル」の静的画像を置いておく (6.2)。ロック画面でも色とホスト名でマシンを識別できる。

---

## 2. 描画スタック

### 2.1 決定: AppKit ウィンドウ + Core Animation レイヤーツリー

各ウィンドウの `contentView` をレイヤーホスティングの `NSView` 1 枚とし、その下に `CALayer` / `CATextLayer` / `CAShapeLayer` を直接組む。`draw(_:)` は実装しない。

この内容 (テキスト十数個 + 折れ線 2 本 + バー 1 本、更新は 2 秒に 1 回) に対する理由:

- 画面の大半は単色。ルートレイヤーの `backgroundColor` で塗れば、全画面分のバッキングストアを持たずに済む。全画面を `draw(_:)` で描く方式だと Retina 1 枚あたり約 30 MB (3456 × 2234 × 4 バイト) のビットマップを常時抱える
- 更新時にアプリ側がやるのは、変わった文字列 5 個の差し替えとパス 4 本の再生成だけ。ラスタライズは小さなテキストレイヤー分のみで、チャートはレンダーサーバー側で描かれる
- 変わっていないレイヤー (タイトル、ラベル、IP) は一切再描画されない

不採用の理由:

- SwiftUI: 宣言的な差分計算とホスティング層の常駐コストが、この規模の静的レイアウトには見合わない。v0 のレイアウトは座標計算 (`u` 単位の積み上げ) で書かれており、そのまま移植できる命令的な形の方が見た目の同一性を保ちやすい。デスクトップレベルのウィンドウ制御は結局 AppKit で書くことになる
- Metal: テキスト描画にグリフアトラスを自前で持つ必要があり、GPU コンテキスト分のメモリも増える。2 秒に 1 回の更新には過剰
- `NSView.draw(_:)` + CoreGraphics (v0 の描画コードをほぼそのまま使える案): 実装は最短だが、上記の全画面バッキングストアと毎回の全面再描画が残る。常駐プロセスの予算を優先して採らない

### 2.2 レイヤー構成

```
root (CALayer, backgroundColor = background)
├─ title            CATextLayer   Helvetica-Bold 52u
├─ rule             CALayer       220u × 4u, cornerRadius = 高さ/2, accent
├─ tailscaleLine    CATextLayer   Helvetica-Bold 28u  (非表示可)
├─ lanLine          CATextLayer   Helvetica-Bold 28u  (非表示可)
├─ cpuLabel / cpuValue      CATextLayer 25u / 32u
├─ cpuChart         ChartLayer
├─ memLabel / memValue      CATextLayer 25u / 32u
├─ memChart         ChartLayer
├─ diskLabel / diskValue    CATextLayer 25u / 32u
├─ diskTrack        CALayer       高さ 26u (行の上下中央), cornerRadius = 高さ/2, foreground α0.20
│   └─ diskFill     CALayer       accent, 幅 = 使用率
├─ loadLine         CATextLayer   Helvetica 20u
├─ timestampIcon    LastUpdatedIconLayer  18u 四方, 左下, timestamp と同色
│   ├─ outline      CAShapeLayer  時計の文字盤 + 針 2 本 + 約 280° の更新円弧 (stroke 1.3u, round cap)
│   └─ arrowhead    CAShapeLayer  円弧の終端の矢じり (fill)
└─ timestamp        CATextLayer   Helvetica 18u, "HH:MM:SS", アイコンの右 6u
```

不透明度は v0 の値をそのまま使う。フォント・サイズ・余白は、IP 2 行を含むパネル全体の高さが基準サイズ (u = 1) で 450 pt 以内に収まる値にしている。レイアウトは「上から順に高さを積む」v0 の計算を 1 つの関数に移し、ウィンドウ寸法の変更・設定変更・IP 行の出現/消滅のときだけ呼ぶ。テキスト寸法の計測は v0 と同じ `NSAttributedString.size()` で行い、レイヤーのフレームはその寸法に合わせる (バッキングストアを文字の大きさに留める)。

CPU / MEMORY / DISK は 1 項目 1 行 (高さ 60u、行間 10u) で、左から「ラベル列 → 値列 → チャート (DISK はバー)」と並ぶ。ラベル列の幅は 3 つのラベルの最大幅 + 18u、値列の幅は想定最長の値 `100%  ·  Free 9999 GB` の幅 + 20u で、3 行とも同じ幅を使う。これによりラベル・値・チャートの左端が 3 行で揃い、チャートは残りのパネル幅を右端まで使う。ラベルと値はベースラインを共有し、値フォントのキャップハイトが行の上下中央に来る位置に置く。

最下行はサンプル時刻の行で、パネル左端に「最終更新」を表すアイコン、その右に `HH:MM:SS` を左寄せで置く。時刻だけでは現在時刻と区別できないため、文字ラベルの代わりに時計を時計回りの矢印付き円弧で囲んだアイコン (SF Symbols の clock.arrow.circlepath に倣った形) で更新時刻であることを示す。アイコンは SF Symbols や画像を使わず `CAShapeLayer` のパスで描くので、ライブのウィンドウとオフスクリーン描画で同じ見た目になる (フォールバック壁紙は統計を描かないので、アイコンも時刻も出ない)。アイコンは時刻のキャップハイトの中央に上下中央を合わせ、行の高さはアイコンと時刻の行高の大きい方になる。

### 2.3 履歴チャートの描き方

`ChartLayer` は高さ 60u、幅は値列の右からパネル右端までのコンテナで、中身は次の通り。

- コンテナ: `cornerRadius = 5u`, `masksToBounds = true`, 背景 foreground α0.08
- 50% グリッド線: 高さ 1 px の `CALayer` (foreground α0.18)
- 面: `CAShapeLayer` (fill = accent α0.25)
- 線: `CAShapeLayer` (stroke = accent, `lineWidth = 2.5u`, join/cap = round, fill なし)
- 最新点のドット: 半径 4.5u の円レイヤー

サンプル到着ごとにリングバッファから `CGMutablePath` を作り直して面と線の `path` に代入する。縦軸は 0〜100% 固定。横軸は v0 と同じ右詰めで、点 i の x 座標は `x0 + 幅 × (容量 − n + i) / (容量 − 1)`。起動直後は右端から線が伸びていく。300 点の折れ線 2 本を 2 秒に 1 回作るだけなので、差分更新やスクロールの工夫はしない。

すべての更新は `CATransaction.setDisableActions(true)` の中で行い、暗黙アニメーションを切る (テキスト差し替え時のクロスフェードや、バー幅のアニメーションを出さない)。

### 2.4 Retina でのテキストの鮮明さ

- 全レイヤーの `contentsScale` をウィンドウの `backingScaleFactor` に合わせる。`viewDidChangeBackingProperties` で更新する
- レイヤーのフレームはピクセル境界に丸める (`(値 × scale).rounded() / scale`)。小数座標によるにじみを防ぐ
- 1 px のグリッド線は 1x / 2x それぞれで物理 1 px になるよう `1 / scale` の高さにする
- `CATextLayer` は `truncationMode = .end` で v0 の末尾省略を再現する。数値テキストは Helvetica の等幅数字により桁が変わっても位置が揺れない
- リモート接続時は 1x の仮想ディスプレイになることが多い。最小フォントは 18u で、1x でも読める大きさを保つ

`CATextLayer` と `NSAttributedString.draw` ではベースライン位置が数ピクセルずれることがある。実装時に v0 の PNG と並べて比較し、オフセットをレイアウト関数側で補正する (実装計画の手順 6)。

---

## 3. プロセス内の統計取得

サブプロセスは一切起動しない。`mach_host_self()` はポート参照を返すので起動時に 1 回だけ取得して保持する。

### 3.1 取得方法

| 項目 | API | 計算 | v0 との整合 |
| --- | --- | --- | --- |
| CPU | `host_statistics(HOST_CPU_LOAD_INFO)` | 前回との tick 差分で `1 − Δidle / Δtotal` | `top` の `100 − idle` と同じ定義 |
| メモリ | `host_statistics64(HOST_VM_INFO64)` + `ProcessInfo.physicalMemory` | `(active + wire + compressor_page_count) × ページサイズ / 物理メモリ` | v0 の `vm_stat` 計算式と同一 |
| ディスク | `statfs("/")` | 使用率 = `1 − f_bavail / f_blocks`、空き = `f_bavail × f_bsize` (10^9 で GB) | v0 と同一の値になる |
| Load | `getloadavg` | そのまま | 同一 |
| ホスト名 | `SCDynamicStoreCopyComputerName` (失敗時 `gethostname`) | | `scutil --get ComputerName` と同じ値 |
| LAN IP | `getifaddrs` | 3.2 | v0 は `en0` 固定 |
| Tailscale IP | `getifaddrs` | 3.3 | v0 は `tailscale ip -4` |

全コア合計の CPU 使用率だけが必要なので、コア別の `host_processor_info` (返却配列の `vm_deallocate` が必要) は使わない。

CPU は差分なので、起動後の最初の 1 回とスリープ復帰後の最初の 1 回は値を出さずに基準値の記録だけ行う (スリープをまたいだ差分を履歴に入れない)。API が失敗したサンプルは v0 と同じく "-" 表示とし、履歴には追加しない。

### 3.2 LAN IP の選び方

`getifaddrs` の結果から次の条件で 1 つ選ぶ。

1. `AF_INET`、`IFF_UP` かつ `IFF_RUNNING`、ループバックでも point-to-point でもない
2. インターフェース名が `en` で始まる
3. 169.254.0.0/16 (リンクローカル) を除外する
4. `en0` があればそれを、なければ番号が最小のものを採用する

このマシンでは `en8` に 169.254.x.x が付いており、3 の除外が実際に必要になる。4 により、`en0` が有効な構成では v0 と同じ結果になり、`en0` が無効で別の有線インターフェースを使う構成でも表示できる。

### 3.3 Tailscale IP

候補の評価:

| 案 | 長所 | 短所 |
| --- | --- | --- |
| (a) Tailscale のローカル API | バックエンドの状態 (Running / Stopped / 要ログイン) まで分かる | 接続先が配布形態で異なる (OSS の tailscaled は Unix ソケット、App Store / スタンドアロン版はローカル TCP ポート + トークンファイル)。`URLSession` は Unix ソケットを扱えず HTTP クライアントを自作する必要がある。API は安定性が保証されていない |
| (b) 起動時とネットワーク変更時だけ `tailscale ip` を実行 | 値は CLI が保証する | サブプロセスが残る。CLI のパス探索が必要 (このマシンでは `/run/current-system/sw/bin/tailscale`)。`tailscale up/down` がネットワーク変更通知に必ず乗るとは限らず、取りこぼすと古い値が残る |
| (c) `getifaddrs` で `utun*` 上の 100.64.0.0/10 を探す | 追加コストほぼ 0。LAN IP と同じ 1 回の呼び出しで取れる。配布形態に依存しない | 状態は分からない。ヒューリスティック |

推奨は (c)。選択規則:

1. インターフェース名が `utun` で始まり、`AF_INET` アドレスが 100.64.0.0/10 に入るものを候補とする
2. 候補が複数あるときは、同じインターフェースに Tailscale の IPv6 プレフィックス fd7a:115c:a1e0::/48 のアドレスが付いているものを優先する
3. 候補がなければ行を表示しない (v0 で CLI が失敗したときと同じ見た目)

このマシンの実測では `utun1` に `100.78.58.99/32` と `fd7a:115c:a1e0::…/128` が付いており、規則 1・2 の両方に一致する。

(c) の失敗モード:

- 別の VPN が `utun` 上で 100.64.0.0/10 を使っている場合に誤検出する。規則 2 で Tailscale 側を優先するが、Tailscale が停止していて別 VPN だけが動いていると誤表示になる
- アドレスが付いていることしか見ていない。ノードキー失効・コントロールプレーン不通などで実際には到達不能でも IP は表示され続ける (v0 の `tailscale ip -4` も同じ性質)
- Tailscale がインターフェースへのアドレス割り当て方式を変えると検出できなくなる。その場合は行が消えるだけで、他の表示には影響しない
- IPv4 を無効にした tailnet では何も表示されない

状態表示が必要になったら、その時点で (a) を OSS tailscaled の Unix ソケット限定で追加する。v1 では入れない。

### 3.4 サンプリング設計

| 層 | 周期 | 取得するもの |
| --- | --- | --- |
| 高速 | `interval` 秒 (既定 2 秒) | CPU、メモリ、Load、時刻 |
| 低速 | 30 秒 | ディスク、ホスト名、LAN IP、Tailscale IP、設定ファイルの変更確認 (7.3 の保険) |
| イベント | ネットワーク変更時 (`NWPathMonitor`、1 秒デバウンス) | LAN IP、Tailscale IP |

履歴バッファ:

- CPU・メモリそれぞれ固定容量 300 の `Double` リングバッファ (メモリ上のみ)。2 秒 × 300 = 10 分で、v0 の表示期間 (10 秒 × 60) と同じ
- `interval` を変えると表示期間は `300 × interval` 秒になる
- ディスクへの永続化はしない。常駐プロセスなので実行間で引き継ぐ必要がなく、定常時のディスク書き込みを 0 にできる。再起動後はチャートが右端から埋まり直す

### 3.5 スレッド構成

```
sampler キュー (直列, QoS .utility)
  ├─ DispatchSourceTimer 高速 (interval, leeway = interval の 10%)
  ├─ DispatchSourceTimer 低速 (30 秒, leeway 3 秒)
  ├─ NWPathMonitor のコールバック
  └─ 状態: 前回の CPU tick、リングバッファ、最新の低速値
        │  Snapshot (値型: 現在値 + 履歴配列のコピー) を生成
        ▼
main キュー
  ├─ 最新 Snapshot を保持し、可視ウィンドウがあればレイヤーに反映
  ├─ ウィンドウ管理 (ディスプレイ構成変更、Space 切替、スリープ復帰)
  └─ 設定の読込・適用 (ファイル監視イベント)
```

- サンプラーの可変状態は sampler キューに閉じ込め、main へは不変の `Snapshot` だけを渡す。ロックは使わない
- `Snapshot` に含める履歴は 300 要素 × 2 本 (約 5 KB) のコピーで、2 秒に 1 回なので問題にならない
- QoS を `.utility` にして、ビルドで全コアが埋まっているときはビルドに道を譲る

---

## 4. 周期とリソース予算

### 4.1 サンプル周期と描画周期の分離

- サンプリング: 常に `interval` 秒ごと。ウィンドウが見えていなくても、ディスプレイがなくても止めない (履歴の連続性のため。1 回のコストは Mach 呼び出し 2 回 + `getloadavg` で数十マイクロ秒)
- 描画: 新しい `Snapshot` が届き、かつ可視のウィンドウが 1 枚以上あるときだけ。描画専用のタイマー・`CADisplayLink` は持たない。最大でも `interval` に 1 回
- 最終更新時刻はサンプル時刻を表示するので、既定では 2 秒刻みで進む

### 4.2 予算目標

M1 Max で常時動かし、同じマシンで Xcode ビルドが走る前提での目標値。未計測の設計目標であり、実装計画の手順 12 で実測して確認する。

| 指標 | 目標 | 超えたら不具合として扱う上限 |
| --- | --- | --- |
| CPU 平均 (可視時、1 コア = 100%) | 0.3% 以下 | 1% |
| CPU 平均 (全ウィンドウ非可視時) | 0.05% 以下 | 0.2% |
| メモリフットプリント (定常) | 40 MB 以下 | 60 MB |
| メモリフットプリント (ピーク) | 60 MB 以下 | 80 MB |
| アイドルウェイクアップ | 平均 1 回/秒 以下 | 5 回/秒 |
| 定常時のディスク書き込み | 0 | |
| サブプロセス起動 | 0 | |

24 時間連続稼働でフットプリントが増え続けないこと (リークなし) も確認項目とする。

### 4.3 コスト削減策

- 新サンプル到着時のみ再描画: 4.1 の通り。値が変わっていないテキストレイヤーは文字列を再代入しない (再ラスタライズを避ける)
- 非可視時は描画しない: 各ウィンドウの `NSWindow.didChangeOcclusionStateNotification` を購読し、`occlusionState` に `.visible` が含まれるウィンドウだけ更新する。フルスクリーンアプリの背後、最大化ウィンドウで完全に覆われた状態、ディスプレイのスリープ、ロック中がこれに該当する。可視に戻った瞬間に最新の `Snapshot` を即時反映する
- タイマーの許容誤差: 高速タイマーは leeway 10% (既定で 200 ms)、低速タイマーは 3 秒。システムが他のタイマーと起床をまとめられる
- システムスリープ: `DispatchSourceTimer` はスリープ中に進まないので、復帰時にサンプルが連発することはない。`NSWorkspace.didWakeNotification` で CPU の基準値をリセットする (3.1)
- App Nap: 無効化する。`ProcessInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason:)` を起動時に取得して保持する。ウィンドウが全部隠れているときにタイマーが間引かれると履歴の時間軸が歪むため。このオプションはシステムのアイドルスリープは妨げない
- launchd の `ProcessType` は指定しない (既定の Standard)。サンプル間隔のばらつきが 500 ms を超えて観測された場合のみ `Interactive` を検討する

---

## 5. ライフサイクル

### 5.1 決定: LaunchAgent + KeepAlive

`~/Library/LaunchAgents/com.higarin.wallmon.app.plist` を置き、launchd に常駐管理させる。

SMAppService (ログイン項目) を採らない理由:

- ログイン項目として登録したアプリはクラッシュしても再起動されない。`SMAppService.agent` なら `KeepAlive` が使えるが、plist をバンドル内に置き、アプリ自身が登録 API を呼ぶ必要があり、署名形態や承認状態に左右される
- ラック内の m1 には SSH でしか触らない場面がある。LaunchAgent は `launchctl bootstrap` / `bootout` / `kickstart` で導入・停止・再起動のすべてが CLI で完結する
- v0 と同じ運用モデルなので、切り戻し (6.3) が対称になる

plist の内容:

| キー | 値 | 意図 |
| --- | --- | --- |
| `Label` | `com.higarin.wallmon.app` | v0 の `com.higarin.wallmon` と別にして、切り戻し用に v0 の定義を残せるようにする |
| `ProgramArguments` | `__HOME__/Applications/wallmon.app/Contents/MacOS/wallmon` | バンドル内の実行ファイルを直接起動する (`open` を挟むと launchd がプロセスを追跡できない) |
| `RunAtLoad` | `true` | ログイン時に起動 |
| `KeepAlive` | `{ SuccessfulExit = false }` | 異常終了時のみ再起動。終了コード 0 の終了は再起動しない |
| `ThrottleInterval` | `10` | クラッシュループ時の再起動間隔 |
| `LimitLoadToSessionType` | `Aqua` | GUI セッションでのみ読み込む |
| `AssociatedBundleIdentifiers` | `com.higarin.wallmon` | 「設定 > ログイン項目」での表示をアプリ名にする |
| `StandardErrorPath` | `__HOME__/Library/Logs/wallmon.log` | クラッシュ時のメッセージ用。通常のログは `os.Logger` (subsystem `com.higarin.wallmon`) |

ログイン時の自動起動にユーザー操作は不要。ただし LaunchAgent はユーザーがログインして初めて読み込まれるので、再起動後に誰もログインしていない状態では動かない (1.6)。

### 5.2 クラッシュ復旧

- 異常終了すると launchd が 10 秒以内に再起動する。その間はシステム壁紙 (6.2 の静的画像) が見える
- 履歴はメモリ上のみなので失われ、チャートは右端から埋まり直す
- 起動時に持ち越す状態がないので、復旧処理は不要

### 5.3 単一インスタンスの保証

- launchd が同一ラベルの多重起動を防ぐ
- 手動起動 (`open wallmon.app` や `.build` 内のバイナリ直接実行) との二重起動を防ぐため、起動時に `~/Library/Caches/wallmon/wallmon.lock` を `O_EXLOCK | O_NONBLOCK` で開いて保持する。取得できなければログを出して終了コード 0 で終了する (`KeepAlive` の条件により再起動されない)

### 5.4 開発中の再起動・更新

| 操作 | コマンド |
| --- | --- |
| ビルドして入れ替えて再起動 | `make install` (ビルド → バンドル組み立て → 署名 → `~/Applications` へコピー → 未登録なら `launchctl bootstrap`、登録済みなら `launchctl kickstart -k gui/$(id -u)/com.higarin.wallmon.app`) |
| 再起動だけ | `make restart` |
| 前面でデバッグ実行 | `launchctl bootout gui/$(id -u)/com.higarin.wallmon.app` の後に `swift run wallmon` |
| ログを見る | `log stream --predicate 'subsystem == "com.higarin.wallmon"'` |

v1 は TCC の許可 (オートメーション、画面収録、フルディスクアクセス) を一切必要としない。ad-hoc 署名はビルドのたびに識別子が変わるが、許可の再要求は発生しない。

---

## 6. v0 からの移行

### 6.1 手順

1. v0 のエージェントを停止する: `launchctl bootout gui/$(id -u)/com.higarin.wallmon`
2. v0 の plist を LaunchAgents の外へ退避する: `mv ~/Library/LaunchAgents/com.higarin.wallmon.plist ~/Library/Application\ Support/wallmon/v0-rollback/`。`bootout` は次回ログインまでしか効かないので、ファイルを残すと再ログイン時に v0 が復活する。v0 のバイナリ (`~/Library/Application Support/wallmon/wallmon`) はそのまま残す
3. フォールバック用のシステム壁紙を設定する (6.2)
4. v1 を導入する: `make install`
5. 確認: デスクトップに v1 の表示が出ている / `launchctl print gui/$(id -u)/com.higarin.wallmon.app` が running / 「設定 > 壁紙」に新しい項目が増え続けない
6. 「設定 > 壁紙」に溜まった v0 の項目は手動で削除する (ギャラリーの保存領域をプログラムから編集しない)
7. 試用期間が終わったら `~/Library/Caches/wallmon/` の `wallpaper-a.png` / `wallpaper-b.png` / `history.json` / `state.txt` と、退避した v0 の plist・バイナリを削除する

### 6.2 下に敷くシステム壁紙

「背景色 + タイトル (+ アクセントの下線)」だけを描いた静的 PNG を 1 回だけ設定する。統計・IP・時計は入れない。

理由:

- ログイン直後やクラッシュ復旧中など、v1 のウィンドウが出ていない間に見えるのはシステム壁紙。色とタイトルが同じ位置にあれば、v1 の起動は「統計が現れる」だけの変化になり、ちらつきに見えない
- ロック画面にはシステム壁紙が使われる。画面共有で接続してロック画面が出た段階で、どのマシンかを色とホスト名で判別できる
- Mission Control の Space サムネイル、メニューバーの色味、ウィンドウの壁紙色合いにはシステム壁紙が使われるので、背景色と揃えておくと全体が一貫する
- タイトルだけで統計がない画面は「wallmon が動いていない」ことの視覚的な合図にもなる。古い統計が残って誤認する余地がない

実現方法:

- `wallmon --write-fallback-wallpaper` というワンショットのサブコマンドを用意する。常駐時と同じレイヤーツリーを統計レイヤー非表示でオフスクリーン描画し、`~/Library/Application Support/wallmon/fallback-<背景色の16進>.png` に書き出して `NSWorkspace.setDesktopImageURL` で各ディスプレイに設定し、終了する (Caches は消されうるので置かない)
- 実行するのは移行時と、`background` / `label` を変えたときだけ。手動で `make fallback-wallpaper` を叩く。常駐プロセスは壁紙に触らない
- ファイル名に色を含めるので、色を変えたときは別パスになり確実に再読込される。ギャラリーの項目は色の変更 1 回につき 1 つ増えるだけ
- 設定されるのは各ディスプレイの現在の Space。複数 Space を使う場合は「設定 > 壁紙」の「すべてのスペースに表示」を有効にする

### 6.3 試用期間の共存と切り戻し

- v0 と v1 は同時に動かさない。v0 が動くと v1 のウィンドウの下で壁紙の再設定が続き、ギャラリー汚染もサブプロセスも止まらない
- リポジトリでは、試用期間中は v0 の `main.swift` と `com.higarin.wallmon.plist` をルートにそのまま残す。v1 は `Package.swift` と `Sources/` 以下に置くので干渉せず、README の `swiftc -O -o wallmon main.swift` も引き続き通る。v1 着手前のコミットに `v0` タグを打つ
- 導入順: まず m2 で 1 週間、問題がなければ m1 (ラック内でリモート専用のため後にする)
- 切り戻し手順 (3 コマンド):
  1. `launchctl bootout gui/$(id -u)/com.higarin.wallmon.app`
  2. `mv ~/Library/Application\ Support/wallmon/v0-rollback/com.higarin.wallmon.plist ~/Library/LaunchAgents/`
  3. `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.higarin.wallmon.plist`
- v0 は起動すると自分で壁紙を再設定するので、フォールバック壁紙を戻す操作は不要
- 試用終了後、v0 のファイル削除と README の書き換えを独立したコミットで行う

---

## 7. 設定

### 7.1 ファイルとキー

`~/.config/wallmon/config` と既存 6 キーを、書式・既定値・エラー時の扱いも含めてそのまま使う。v0 用に書いた設定ファイルは無変更で v1 でも有効で、切り戻しても v0 がそのまま読める (v0 は未知のキーを無視する)。

v1 のキー一覧:

| キー | 意味 | 既定値 | v1 での変更 |
| --- | --- | --- | --- |
| `background` | 背景色 (`#RRGGBB`) | `#1F3A5F` | なし |
| `foreground` | 文字色 | `#FFFFFF` | なし |
| `accent` | チャート・バーの色 | `#4CC2FF` | なし |
| `label` | タイトル (未指定ならコンピュータ名) | — | なし |
| `show-tailscale-ip` | Tailscale IP を表示 | `true` | なし |
| `show-lan-ip` | LAN IP を表示 | `true` | 対象が `en0` 固定から 3.2 の規則に変わる |
| `interval` | サンプリング間隔 (秒、整数 1〜60) | `2` | 新規 |

追加は `interval` の 1 つだけ。ビルドワーカーとしての負荷と更新の細かさを調整できる唯一のつまみで、v0 では plist の `StartInterval` が担っていた役割にあたる。範囲外・不正な値は既定値を使う。

追加しないもの:

- ディスプレイごとの有効/無効: 全ディスプレイに出して困る場面が現時点でない
- 履歴の長さ: `interval` から決まる (300 サンプル固定)
- ウィンドウレベル (アイコンの上/下): 1.1 の通り下で固定
- LAN インターフェース名の指定: 3.2 の規則で足りなくなったら追加する

### 7.2 決定: ファイル変更で即時反映

背景色はマシン識別の要で、色を試しながら決める作業が発生する。保存した瞬間に画面に反映される価値が高く、常駐プロセスでは再起動よりも自然なので、即時反映にする。

### 7.3 監視方法

- `~/.config/wallmon` ディレクトリのファイル記述子に `DispatchSource.makeFileSystemObjectSource(eventMask: .write)` を張る。多くのエディタは「一時ファイルに書いてリネーム」で保存するので、ファイル自体ではなくディレクトリを監視する。設定ファイルがシンボリックリンク (Nix の home-manager など) で、リンクごと差し替えられる場合もこれで検知できる
- イベントは 200 ms デバウンスしてから再読込し、main キューで適用する
- 保険として、30 秒ごとの低速サンプリング時に設定ファイルの `stat` (inode と mtime) を前回と比較し、変わっていれば再読込する。起動時にディレクトリが存在しなかった場合や、監視が外れた場合もこれで拾える
- 適用内容: 色はレイヤーの色を差し替え、`label` と `show-*` は再レイアウト、`interval` はタイマーを再設定する (履歴は保持する)
- パースは v0 と同じく行単位で寛容に扱い、不正な値のキーは既定値になる。編集途中の保存で表示が壊れることはない

---

## 8. ビルドとパッケージング

### 8.1 決定: SwiftPM の実行ターゲット + Makefile

Xcode プロジェクトは作らない。`swift build -c release` と `make` だけで完結する。

```
Package.swift                     swift-tools-version 5.9, platforms: macOS 14
Sources/
  WallmonCore/                    ライブラリ (AppKit 非依存、テスト対象)
    Config.swift                  設定のパース
    HostStats.swift               CPU / メモリ / ディスク / Load
    NetworkAddresses.swift        getifaddrs と LAN / Tailscale の選択規則
    RingBuffer.swift
    Sampler.swift                 タイマーと Snapshot 生成
  wallmon/                        実行ターゲット
    main.swift                    起動、単一インスタンスロック、サブコマンド
    AppDelegate.swift
    DesktopWindowManager.swift    ディスプレイごとのウィンドウ管理
    DashboardView.swift           レイヤーツリーとレイアウト
    ConfigWatcher.swift
Tests/WallmonCoreTests/
Resources/Info.plist
Resources/com.higarin.wallmon.app.plist   LaunchAgent のテンプレート
Makefile
```

選択規則 (LAN / Tailscale) は「インターフェース一覧 → 選ばれたアドレス」の純粋関数として切り出し、実機の `getifaddrs` 結果を模した入力でテストする。

`swift test` には XCTest を含むツールチェーンが必要。m1 は Xcode ビルドを行うマシンで Xcode が入っているので、`xcode-select` で Xcode を選択していれば GUI を開かずに実行できる。

### 8.2 `.app` バンドルの組み立て

`make bundle` が行う処理:

```sh
swift build -c release
mkdir -p build/wallmon.app/Contents/MacOS
cp .build/release/wallmon build/wallmon.app/Contents/MacOS/wallmon
cp Resources/Info.plist build/wallmon.app/Contents/Info.plist
codesign --force --sign - --identifier com.higarin.wallmon build/wallmon.app
```

`Info.plist` のキー:

| キー | 値 |
| --- | --- |
| `CFBundleIdentifier` | `com.higarin.wallmon` |
| `CFBundleName` / `CFBundleExecutable` | `wallmon` / `wallmon` |
| `CFBundlePackageType` | `APPL` |
| `CFBundleShortVersionString` / `CFBundleVersion` | `1.0.0` / `1` |
| `CFBundleInfoDictionaryVersion` | `6.0` |
| `LSMinimumSystemVersion` | `14.0` |
| `LSUIElement` | `true` (Dock・アプリ切替に出さない) |
| `NSHighResolutionCapable` | `true` |
| `NSPrincipalClass` | `NSApplication` |

コード側でも `NSApp.setActivationPolicy(.accessory)` を呼び、開発中にバンドルなしのバイナリ (`swift run`) を直接実行しても Dock に出ないようにする。

バンドルにする目的は、バンドル ID による識別 (ログの subsystem、「ログイン項目」での表示名、アクティビティモニタでの表示) を安定させること。リソースファイルは持たない。

### 8.3 署名

ad-hoc 署名 (`codesign --sign -`) で足りる。

- Apple Silicon では署名のない実行ファイルは起動できないが、ad-hoc 署名で条件を満たす。バンドル組み立て後に署名し直すのは `Info.plist` を署名に含めるため
- 自分のマシンでビルドしたバイナリには quarantine 属性が付かないので、Gatekeeper の確認も公証も不要。m1 と m2 はそれぞれでビルドする (`rsync` / `scp` でコピーしても quarantine は付かない)
- Developer ID 証明書やローカルの自己署名証明書が必要になるのは、TCC の許可やキーチェーン項目をビルド間で維持したい場合。v1 はどちらも使わない

### 8.4 LaunchAgent からの参照

- インストール先は `~/Applications/wallmon.app` (sudo 不要)
- launchd は `ProgramArguments` 内の `~` や環境変数を展開しないので、`make install` がテンプレートの `__HOME__` を実際のホームディレクトリに置換して `~/Library/LaunchAgents/` に書き出す (v0 の README で手作業だった置換を自動化する)
- `make uninstall` は `bootout` → plist 削除 → アプリ削除を行う

---

## 9. リスクと対策

| リスク | 対策 |
| --- | --- |
| デスクトップレベルでの重なり順が OS バージョンで変わり、壁紙の背後に回る・ウィジェットやステージマネージャと干渉する | 実装計画の手順 5 で実機 (m1・m2 の実 OS) の確認項目として最初に潰す。背後に回る場合はレベルをデスクトップ + 1 にする (アイコンは + 20 なので下のまま)。構成変更・Space 切替・復帰時に前面化を呼び直す |
| デスクトップレベルのウィンドウで `occlusionState` の通知が期待通りに来ない | 来ない場合は常時描画にフォールバックする。描画コスト自体が小さいので予算内に収まる見込み。手順 7 で確認 |
| 画面共有の接続・切断でディスプレイ構成が短時間に何度も変わり、ウィンドウが欠ける・ずれる | 突き合わせ方式 (あるべき集合との差分適用) + デバウンスにして、通知の順序や回数に依存しない。手順 8 で接続・切断・解像度変更を繰り返して確認 |
| `CATextLayer` の字面が v0 と微妙に違う (ベースライン、太さ) | `--render-png` で v1 の描画を PNG に出し、v0 の PNG と並べて比較・補正する。どうしても合わないレイヤーだけ、小さな `draw(in:)` レイヤーで `NSAttributedString` 描画に置き換える |
| Tailscale IP の誤検出・未検出 (3.3) | fd7a プレフィックスによる優先。未検出時は行が消えるだけに留める。必要になればローカル API を追加 |
| 「設定 > ログイン項目」でバックグラウンド項目をオフにすると起動しなくなる | README に明記。`launchctl print` で状態を確認できることを記載 |
| スクリーンショットのウィンドウ選択や、ウィンドウ管理ツールが wallmon のウィンドウを対象として拾う | 通常はレベルと枠なし属性で除外される。問題が出たツールごとに除外設定を README に追記する |
| クラッシュループ | `ThrottleInterval` 10 秒で頻度が抑えられる。表示はフォールバック壁紙になり、色とホスト名での識別は維持される |

---

## 10. 決めてほしい点

各項目に推奨の既定を付ける。回答がなければ推奨で進める。

| # | 質問 | 推奨 |
| --- | --- | --- |
| 1 | デスクトップアイコンとの上下関係 | アイコンの下 (1.1) |
| 2 | システム壁紙に何を敷くか: (A) 背景色 + タイトルの静的画像 / (B) 背景色のみの単色 / (C) 何もしない | A (6.2)。ロック画面でもホスト名が読める |
| 3 | サンプリング間隔と履歴期間 | 2 秒 × 300 サンプル = 10 分。v0 と同じ 10 分を、5 倍の細かさで表示する |
| 4 | 複数ディスプレイ時にすべてへ表示するか | すべてに表示。設定キーは追加しない |
| 5 | 再起動をまたいだ履歴の保持 | 保持しない。ディスク書き込み 0 を優先する |
| 6 | 見た目を v0 と揃えるか、この機会に変えるか | v1.0 は v0 と同じ見た目にする。差分があると移行の検証 (並べて比較) ができなくなる。変更は v1.0 の後に別途 |
| 7 | LAN IP の選択規則 (`en0` 優先、なければ番号最小の `en*`、リンクローカル除外) で m1・m2 とも正しいアドレスになるか | この規則で進め、手順 3 で両マシンの出力を確認する。外れる場合のみインターフェース指定キーを追加 |
| 8 | 試用の順序と期間 | m2 で 1 週間 → m1。その後 v0 を削除 |
| 9 | インストール先 | `~/Applications/wallmon.app` |

---

## 11. 実装計画

各手順は単独で動作確認でき、テストが通る状態でコミットする。規模の目安: S = 半日以内、M = 半日〜1 日、L = 1〜2 日。

| # | 手順 | 確認方法 | 規模 |
| --- | --- | --- | --- |
| 0 | 作業ブランチを作成する。作業ツリーに残っている v0 の未コミット変更 (壁紙ファイル 2 枚の交互利用) を先にコミットし、`v0` タグを打つ | `git status` が clean、v0 が従来通り動く | S |
| 1 | SwiftPM の骨組みと `WallmonCore`。設定パーサを v0 から移植し、`interval` を追加 | `swift build` が通る。パーサの単体テスト (色・真偽値・引用符付き label・不正値・未知キー・範囲外 interval) | S |
| 2 | CPU・メモリ・ディスク・Load の取得。`wallmon --print-stats` で 1 秒おきに標準出力へ出すデバッグ用サブコマンド | `top -l 2`、`vm_stat`、`df` の値と並べて誤差 ±2 ポイント以内。差分計算の単体テスト (初回は値なし、tick 逆行時は値なし) | M |
| 3 | `getifaddrs` と LAN / Tailscale の選択規則 | 選択規則の単体テスト (リンクローカル除外、`en0` 優先、`utun` + CGNAT、fd7a 優先、候補なし)。m1・m2 で `--print-stats` の IP が `ipconfig getifaddr` / `tailscale ip -4` と一致 | S |
| 4 | リングバッファ、`Sampler` (高速・低速タイマー、`NWPathMonitor`)、`Snapshot` | リングバッファの単体テスト。`--print-stats` を `Sampler` 経由に切り替え、10 分放置して 300 件で頭打ちになること | M |
| 5 | デスクトップレベルのウィンドウ (主ディスプレイ 1 枚、背景色のみ) | 実機で確認: 壁紙の上・アイコンの下に出る / アイコンのクリック・右クリック・ドラッグが効く / Mission Control で動かない / Space を切り替えても出ている / フルスクリーンアプリの上に出ない / Dock とアプリ切替に出ない / 画面共有越しに見える | M |
| 6 | レイヤーツリーとレイアウトの移植。固定値の `Snapshot` を表示。`wallmon --render-png <path>` でオフスクリーン描画を PNG に出力 | v0 が生成した PNG と並べて、位置・サイズ・色が一致すること (ベースライン補正を含む)。1x と 2x の両方で確認 | L |
| 7 | `Sampler` とレイヤーを接続してライブ更新。可視性による描画停止、スリープ復帰時のリセット、App Nap 無効化 | 2 秒ごとに値とチャートが動く。フルスクリーンアプリの背後で描画が止まり、戻ると即時更新される (ログで確認)。スリープ復帰後に異常値が履歴に入らない | M |
| 8 | 複数ディスプレイとディスプレイ構成変更への追従。ディスプレイ 0 枚での起動 | 外部ディスプレイの抜き差し、解像度・スケール変更、画面共有 (標準 / 高パフォーマンス) の接続・切断を繰り返してウィンドウの欠け・ずれ・残骸がないこと | M |
| 9 | 設定のライブリロード (ディレクトリ監視 + 30 秒ごとの `stat`) | エディタで保存 / `mv` で差し替え / シンボリックリンク差し替え / ファイル削除のそれぞれで 1 秒以内 (監視) または 30 秒以内 (保険) に反映される | S |
| 10 | `.app` の組み立て、ad-hoc 署名、LaunchAgent テンプレート、単一インスタンスロック、Makefile (`bundle` / `install` / `restart` / `uninstall` / `test`) | `make install` 後にログアウト → ログインで自動起動。`kill -9` で 10 秒以内に復帰。二重起動した側が終了コード 0 で終わる | M |
| 11 | フォールバック壁紙のサブコマンド (`--write-fallback-wallpaper`) と `make fallback-wallpaper` | wallmon を止めた状態で、色とタイトルが同じ位置に出る。ロック画面に出る。再実行してもギャラリーの項目が増えない | S |
| 12 | 予算の実測 | m2 で 24 時間稼働させ、`top -pid` の CPU 平均、`footprint` のメモリ、ウェイクアップ数を 4.2 の表と照合。Xcode ビルド中の値も採る | S |
| 13 | m2 へ移行 (6.1) して 1 週間試用 → m1 へ移行 | 6.1 の確認項目。切り戻し手順を m2 で 1 回実際に通す | S |
| 14 | v0 の `main.swift` と plist を削除し、README と `config.example` を v1 の内容に書き換える | README の手順だけでクリーンな状態から導入できること | S |

手順 5 を早い段階に置いているのは、デスクトップレベルのウィンドウの挙動が設計全体の前提であり、ここが成立しなければ以降の作業が無駄になるため。手順 1〜4 は UI なしで進められるので、手順 5 と並行してもよい。

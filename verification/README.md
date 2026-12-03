# YAMAI 検証ガイド

同梱の成果物を検査する場合は次のコマンドから始める。自作のホストやプレイヤーを評価する場合は「適合35項目との対応」で目的の行を選ぶ。各行に仕様の節、テストデータの番号、確認する振る舞いを示した。対象は Protocol Version と `riichi-4p` revision がともに `1.0-draft.1` の組である。[適合35項目との対応](#適合35項目との対応)・[release manifest](../release-manifest.json)

## 目的別の入口

| 目的 | 参照先 | 確認できること |
|---|---|---|
| 同梱データの整合を調べる | [実行方法](#実行方法) | 版・hash・Schema・公式例の整合 |
| 数学的な証明を確認する | [Rocq による証明](#rocq-による証明) | 定理と公式例の照合、その前提と範囲 |
| 有限状態を探索する | [Quint モデル](quint/README.md) | 有限境界内の安全性・到達性・時間的性質 |
| 自作のホストやプレイヤーを試す | [適合35項目との対応](#適合35項目との対応) | 対象機能のケースと期待する振る舞い |
| 復旧の検査記録を作る | [復旧時の記録と局結果](#復旧時の記録と局結果) | 元の時計・履歴・要求 ID の記録方法 |

**同梱データや形式モデルの検査成功だけでは、対象実装の適合性は確認できない。** 実装の入出力と状態を公式データに照らして検査し、完全適合の表明には [仕様書 §17](../docs/yamai-protocol.md#17-適合性) を満たす必要がある。

## 実行方法

### Nix で公式データと証明を検査する

リポジトリのルートで、公式データと Rocq の証明を次のコマンドで検査する。Nix の system 名は環境に合わせる（例は Apple Silicon macOS）。

```sh
nix build path:.#checks.aarch64-darwin.official-data \
          path:.#checks.aarch64-darwin.rocq-proofs --no-link --print-out-paths
```

`official-data.log` には、21 個の JSON Schema による構造検査の件数と、7 個の入力から再計算した profile hash が残る。検査対象は manifest・registry の版と索引、本文の JSON 例、公式ベクトルの交渉・方向別メッセージ・要求、session の ledger と配送バイト列の対応、採点データの構造である。`types.log` には補助ツールの TypeScript 型検査、`tests.log` には文書生成とデータ検査のテスト結果が残る。[配布物と hash の内訳](../docs/artifacts.md)

### Node.js で公式データを検査する

Nix を使わずに公式データを検査する場合は Node.js 22.18 以降と npm を用意し、リポジトリのルートで実行する。この手順では Rocq・Quint の検査は実行しない。

```sh
npm ci --prefix verification/schema
npm run typecheck --prefix verification/schema
node verification/schema/check.mts
```

### Quint を含む全検査を実行する

```sh
nix flake check path:. --no-update-lock-file
```

6 つの Quint モデルも検査する。個別モデルの実行方法と検査の前提は [Quint の検査対象と有限境界](quint/README.md) を参照する。

## Rocq による証明

出力ディレクトリの `proofs.log` には、Rocq の版、コンパイルしたモジュール、`rocq check -o` の結果が残る。追加公理・型の階層の無効化・停止性や正値性検査の迂回があると検査は失敗する。Rocq 9.1 と標準ライブラリ、GNU Make、Node.js 22.18 以降がある環境では、同じ検査を `sh verification/rocq/check.sh` で実行できる。[検査スクリプト](rocq/check.sh)

証明は draft 1 の操作を関数として定義し、初期状態からの遷移と任意長の有限履歴について成り立つ性質を示す。例えば `reachable_resume` は、先に未来の番号を受け取ったり途中で再接続したりしても、正準履歴の指定区間を順に再送すれば各メッセージが受理され、終端の受信状態がその位置のホストの投影と一致することを示す。

| 仕様 | 証明した性質 | 定理とソース |
|---|---|---|
| §6.2–6.4 | 成功した交渉では版・profile・revision・hash の組が提示表に存在し、双方の必須機能が有効。席を指定しない新規 play では最小空席を割り当てる | [welcome_checks、welcome_capabilities、resume_after_capabilities](rocq/Negotiation.v)・[allocate_first_free](rocq/Views.v) |
| §8–9 | 期限ちょうど・遅延 timer は元の期限で default を固定する。明示選択は合法かつ期限前で、再入力は時計と選択を保存する。後着通知は既知のものを除き各 action ID に一度だけ予約する | [timeout_wins、reachable_selection、fixed_under_retries、stale_notifications_unique](rocq/Requests.v) |
| §8.1–8.5 | 他家 3 席の通常解決には全員の選択が必要。ロン・鳴き・座席距離の優先関係と採否が一致する。個別期限をすべて覆う共通期限で host が timer を処理すれば解決し、一つの判断の commit は高々 1 回 | [normal_commit_requires_all、priority_agreement、deadline_progress、at_most_one_commit](rocq/Reactions.v) |
| §3.2、§5、§13.2–13.3 | 到達状態の適用済み位置・投影・保持済みバイト列が履歴と一致。重複は再適用せず、飛び越しには回復許可と終端を覆う snapshot が必要。再接続時に回復終端を巻き戻さず、再送中の追記は固定区間を変えない | [reachable_prefix、initial_snapshot_mode、only_recovery_can_skip、resume_frontier、replay_fixed、reachable_resume](rocq/Delivery.v) |
| §3.2、§8.1.2、§8.4–8.5 | 結果 event の展開へ渡す ID は採用席の確定済み request/action の組に一致する。終端 ACK は再送しても元の番号・バイト列で結果より先にあり、DETACHED 席の ledger には追記しない | [effect_uses_frozen_ids、resolved_ack_replays、transaction_replay、detached_ledger](rocq/Transactions.v) |
| §13.1、§15.1 | 更新済み token は以後のどの再開でも復活しない。4 種の予算のいずれかを超える transaction は全体を拒否し、その session を閉じる。再開を含む履歴でも累積消費は単調 | [old_token_never_active、over_limit_atomic、reachable_accounts、cumulative_trace](rocq/Sessions.v) |
| §11、§13.3 | 公開情報・公開手牌枚数・当該 view に開示する情報が等しい二つの局面は、手牌、自摸・配牌の last_event、自席専用状態を含めて同じ snapshot に投影される | [snapshot_noninterference](rocq/Views.v) |
| §7.6 | 通常手の分解は指定個数の面子を返し、在庫が尽きた牌は待ちに含まれない。支払いは100点単位で、役・符の候補から本場・供託を除く和了点が最大の候補を選ぶ | [面子分解・待ち・支払い](rocq/HandScoring.v)・[best_hand_points](rocq/HandValue.v) |
| §15.1 | 4 種の予算についてちょうど上限まで受理し、超過分を加算する前に session を閉じる | [exact_limits、overflow_is_atomic](rocq/Budgets.v) |
| §7.4–7.6、付録 A | リーチ成立、席間支払い、複数和了の供託配分と流局繰越を経ても、4 席の点数と供託額の和は開始時の総額に等しい。終局後の対局状態は凍結される | [settlement_conserves、points_and_sticks_conserved、ended_frozen](rocq/Game.v) |

### 要求処理と公式例の照合

検査時に公式の `request_lifecycle` 正例（現版は V35〜V50 の 16 件）から入力時刻・候補 ID・方針・期待値を読み、Rocq の関数を評価する。単独要求では選択 ID・選択元・経過時間・残り bank、3 席の反応ではさらに各終端 ACK の status と採用結果を照合する。例えば V35 と V36 は同じ 3 ms の期限に対する 2,999 µs と 3,000 µs の入力、V42 は原因席が 2 の場合の頭ハネを区別する。[照合コード](rocq/RequestVectors.v)・[公式ベクトル](../test-vectors/protocol/1.0-draft.1/vectors.json)

### 証明の前提と範囲

配送の証明で扱う状態は、検査済みメッセージから決定的に更新できる、その session の確定済みの投影である。ホストが正準履歴から checkpoint を生成し、再送に必要な区間を保持する。選択・時計は発行完了を共通起点とし、host が入力と timer を直列に処理する。進行の定理の前提は、期限後の timer の実行、または固定した再送区間の配送である。時刻・seq・トレース長に探索用の上限は置かない。

### 採点の照合と実装試験に残る範囲

採点正例 80 件では、共通ルールに各例の上書きを適用する。和了では手牌・和了牌・与えられた局面から全分解を調べ、採用席、役・bonus の ID と値、符・翻、基本点、和了点を期待値と比較する。通常流局では各席の手牌から聴牌を判定する。全例で、各席の元の点数に差額を加えた結果と、供託込みの総点数保存を照合する。[採点の投影](rocq/ScoringVectors.v)・[公式採点データ](../test-vectors/riichi-4p/1.0-draft.1/scoring.json)

Rocq は和了入力の待ちと捨て牌も照合する。N06 の申告済みフリテンと N42 のリーチ後の見逃しではロンを拒否し、正例 `timing_riichi_rinshan_cancels_ippatsu` のフリテン中の嶺上ツモは許可する。局面に至るイベント履歴の完全な再生、本場・責任払いを含む個々の支払い、および採点負例 42 件の拒否理由は、実装側の適合試験で確認する。試験23は、手牌・ルール・イベントから精算まで再計算する独立の採点系を求める。[仕様書 §17](../docs/yamai-protocol.md#17-適合性)

## 適合35項目との対応

左端の番号は仕様書 §17 の試験番号である。V 番号はプロトコルのケース ID の接頭辞、N 番号は採点の負例 ID の接頭辞を指す。例えば項目 1 の V63 と V64 は、どちらも提示外の版を選ぶが、V64 には余分な標準 member もある。自作のホストが前者を `unsupported_version`、後者を `invalid_message` で拒否し、それぞれの正例で交渉できるかを確かめる。[適合要件](../docs/yamai-protocol.md#17-適合性)・[ケースの取り出し方](../docs/artifacts.md#ケース番号から入力を探す)・[採点 fixture](../test-vectors/riichi-4p/1.0-draft.1/scoring.json)

| §17 | 主な本文 | 公式データ・形式モデル | 検証する境界 |
|---|---|---|---|
| 1 | §6.3/6.4 | V63–V74、V133–V134/V330 | 構造・版・profile・ルール拒否の順序、新規replayの開始点 |
| 2 | §4.2/4.3/12 | V02/V06/V417 | UTF-8/CRLFの分割、複数frame、EOF、空のWebSocket text messageはinvalid_json |
| 3 | §5/13 | V105–V108/V113 | 連続prefix、同一byte再送、衝突時の原子的拒否 |
| 4 | §8/9 | V35–V50/V100–V103/V331–V341/V414 | 正常・後着・重複・別IDの再送、採用・不採用・取消しと結果、後着attemptごとのstale通知は一度だけ |
| 5 | §7.3/10 | V176–V196/V235–V246/V253/V258–V259/V272/V425–V429 | 全鳴き、宣言と成立、槍槓時の取消し、槍槓不可でも3seatの反応要求 |
| 6 | §8.3/10.3 | V197–V200/V247–V249 | 複合リーチ、鳴かれた打牌、供託の一回控除 |
| 7 | §7.3 | V192–V196/V256/V258–V260 | 赤牌の物理枚数、consumed multiset、同値牌の自摸切り区別 |
| 8 | §8.4 | V41–V43/V48/V334–V337/V340–V341、採点複数ロンfixture | 明示選択だけを数え、頭ハネ距離・三家和と優先順位を確定 |
| 9 | §7.2 | V201–V210/V227–V234/V245–V246 | 九種九牌、見逃し、途中流局の優先順、通常流局 |
| 10 | §8.5/9.1 | V35–V39/V44/V46/V50 | strict deadline、0期限、既定選択、rejected後の時計 |
| 11 | §11/12 | V22/V143–V150/V419–V420/V423–V424 | 自分・他家・public・full での牌の投影、未来の seq にある投影違反、観戦・replay からの action を終局後も fatal として拒否 |
| 12 | §4.1/7.2/15 | V05/V06/V70–V72/V119/V274–V275、N29、全候補fixture | byte/深さ/512候補上限、切り詰め禁止、点数ルールの個別・組合せ上限 |
| 13 | §10.2 | V211–V226/V239–V244 | 槓種ごとの公開時点、保留ドラと連続槓 |
| 14 | §7.5、§7.6.3–7.6.8 | V14/V23/V343–V350/V359–V360/V374–V383/V389–V391/V394–V408、採点fixture・N30–N36 | 全分解からの役・符・bonus・役満・支払い、槍槓の物理在庫、役IDの重複・排他・必要面子数と牌種条件・有効ルール・公開履歴、複合役満の両立、和了牌・可視手牌・公開副露との牌種照合、公開字牌面子で確定する役の欠落禁止と小三元・小四喜の雀頭、20符・25符の双方向条件と公開面子からの符下限、槓子数と三槓子・四槓子の一致、大四喜・四暗刻ロンの倍化 |
| 15 | §13.2/13.3 | V105–V115/V124/V432–V433 | 欠落で適用しない、有限再送、snapshot floor |
| 16 | §13.1/13.2/13.3 | V85–V93/V135–V140/V418/V431–V433/V436 | token の一回使用・期限・再発行禁止、失敗時の非消費、再切断後の再送終端と点数 |
| 17 | §7.4/11 | V17/V104/V123/V125 | 終局後の次session、旧action無視、同点順位 |
| 18 | §13.3 | V53–V62/V271/V351–V358/V367–V370/V384–V388/V393/V409–V410/V425–V429 | 未使用seq、手牌枚数、待ち要求、状態と残量、局間復元後の次局開始、連続prefixと同じ原因eventの欠落回復での確定状態・IDの保持、未受信requestの復元、game単位のbank非増加、元記録位置・終局結果の保持、原因eventの巻戻し・別payload・非event参照の拒否 |
| 19 | §9/13 | V19/V55/V60/V62/V109–V110/V361–V366/V371–V373、delivery形式モデル | 固定選択・元の時計、空範囲を含む再配送、snapshotの残期間と後続selection/ACKの経過時間が逆行しないこと、rejected後も観測した経過時間を保持、個別・group時計が同じ固定時点を表しselectionがその時点以前であること |
| 20 | §7.6.7/7.6.8 | V20、採点multiple-ron/pao fixture | 本場配分、責任役満成分、供託の別会計 |
| 21 | §7.2 | V151–V175 | トビ・連荘・アガリ止め・延長の順序 |
| 22 | §6.2/11 | V28/V30/V51/V78–V82/V94–V95/V143–V150/V412–V413/V415–V416/V423–V424/V434–V435 | mode/view/target、観戦のrequest/ACK禁止、初期snapshotとwelcomeの点数一致・seq=1 |
| 23 | §7.6 | 採点fixture・索引、N37–N42 | 全登録役、全符項目、限界点、支払いの再計算。投影省略時も第一巡と全seatの槓数、嶺上と一発、通常流局の全手牌と槓数の整合を検査 |
| 24 | §6/14/19 | V63–V93/V127–V142 | revision対応表、hash、capabilityと拡張Schemaのsession分離 |
| 25 | §8.1/8.4 | V31–V50/V52/V60/V254–V256/V430、request形式モデル | 他家3人、個別/共通期限、選択後に一度だけ競合解決 |
| 26 | §8.5/10、§7.6.7.3/7.6.8.2 | V26/V38/V250–V253/V338–V339、pao/penalty採点fixture | 公開meld順・責任seat、chomboによる取消しと結果、0点を含む支払い |
| 27 | §7.2/7.5、§7.6.8 | V27/V57–V58/V151–V175、noten_0–noten_4 | 聴牌人数、供託繰越・配分・終了時残本数 |
| 28 | §10.2/11、§7.6.5 | V211–V226/V124、裏ドラ採点fixture | 嶺上和了前の公開、裏ドラ枚数、元記録cursor |
| 29 | §9/15 | V31–V50/V116–V122/V139/V141/V430 | 猶予、切り捨て前の期限、予約済み出力、再送時の持ち時間と session の累積資源予算 |
| 30 | §3.3/6.3/6.4/8.1/12 | V63–V103/V108/V261/V273/V342/V392/V411–V413 | Applyの原子性、初期化前の非fatal診断拒否、errorの方向・優先順、途中観戦の必須capabilityとlimitの競合、同一seqの衝突と不正payloadの競合、mode違反を欠番より先に拒否、同内容の過去eventへの原因参照 |
| 31 | §3.2/5/13 | V105–V115/V261–V262 | wire ledger、再送byte、transactionの非交錯 |
| 32 | §8.1.1/8.4/9 | V35–V50/V263/V267/V331–V341 | 全3選択、strict deadline、ACKと結果の同一transaction・優先順位 |
| 33 | §6.2/13 | V85–V93/V136/V266/V268–V270 | 明示seat、最小空席、resumeでの再指定禁止、replay target |
| 34 | §7.2/10.3 | V151–V175/V241–V249 | 連続槓・リーチの取消し、延長の上限と通し番号 |
| 35 | §11/13.3 | V53–V62/V143–V150/V264–V265 | snapshot・last_eventを含む全viewの非漏洩 |

### 接続・配送・復旧の実装試験

| 調べる動作 | ケース | 確認できる違い |
|---|---|---|
| 最初の受信と後着通知 | V411–V416 | 最初の番号に許されるメッセージ、mode 違反と欠番の判定順、同一バイト列の再送と別番号での二重通知。復旧を挟む同一入力や、欠落した観戦初期 snapshot の再送も照合する |
| 空の WebSocket テキストメッセージ | V417 | 空のテキストは JSON として拒否する。実フレームの処理、Close の送信、失敗後の受信停止は transport 実装の結合試験で確認する |
| 再開に使う接続 | V418 | ホストが信頼した局所接続は許可する。信頼の自己申告を含む入力は拒否し、元のトークン・期限・接続所有権を保持する。`secure_transport` と `trusted_local_transport` は検査用のホスト側入力 |
| 未来の番号と不正な送信方向 | V419–V424 | 未来の配牌・自摸にも view を適用する。プレイヤー発の `action` に付いた `seq`・`original_seq` と、観戦・牌譜からの `action` は fatal になる。要求 ID の既知・未知や、対局中・終局後の違いも照合する |
| 観戦開始と初期 snapshot | V434 | 開始後の参加と判明していれば `seq=1` の `start_game` を拒否する。進行状態が不明なら最初の public snapshot を受理できる |
| 再開の許可と初期化 | V435・V436 | `play` の履歴を `seq=1` の snapshot から開始できない。`seq=1` の履歴を覆う `seq=2` の回復 snapshot は有効。必須機能と上限を満たしても `resume` が無効なら `resume_unavailable` になる |

V434 の receiver trace にある `initial_snapshot` と交渉時の `context.game_started` は検査用の観測値である。新規観戦で `true` は開始後、`false` は開始前、省略は不明を表す。

V140 は交渉拒否後の別接続での token 利用、V431〜V433 は token の再発行禁止、再切断後の再送終端、終端位置の点数を扱う。実装試験では元の適用位置、未解決の要求、時計、ledger を記録して正例と負例の処理後に比較する。閉鎖前に記録した ACK の再配送は元の seq とバイト列で照合する。

### 行動要求と局面の実装試験

V430 は、他家 3 席への要求で、共通期限が猶予時間・timeout・bank の合計を覆う場合と 1 ms 足りない場合を区別する。現在の seq と未来の seq の両方で試し、拒否時に元の時計と選択が保存されることを確認する。

V409〜V410 は嶺上の手番、またはそこから連続槓を宣言した局面の復元を扱う。V425〜V429 は、公開された河と可視の手牌から観測できるフリテン、OPEN・SELECTED の snapshot、見逃し後の扱いを照合する。採点負例 N37〜N41 には、第一自摸、一発のない嶺上和了、暗槓を含む通常流局に対応する正例がある。

合法候補は、候補の順序と `consumed` の順序を除いた集合全体を比較する。private action の引数では配列順と入れ子の構造を保持する。拡張固有の同値性と候補上限は所有 capability の要件と照合する。

## 実装で確認する境界条件

| 対象 | 主な検査 |
|---|---|
| 交渉と識別子 | version/profile/hash の組、mode/view の拒否理由、文字列全体の制約、session ごとの拡張Schema |
| JSON と方向 | 不正JSON、frame、未交渉の kind、送信方向。同じ seq や置換済み範囲でも必要な構造検査を行う |
| 要求とACK | 全3人の選択、期限ちょうどの既定選択、選択元と計時の固定、優先結果、不採用・見送り・取消しと結果eventの対応 |
| 再接続とsnapshot | 不変の再送範囲、範囲内のsnapshot、未使用seq、終端要求を復活させないこと、transaction途中の置換拒否、連続prefixの状態照合、残時間・選択・ACKの時計の単調性 |
| 牌と公開履歴 | 河と副露の一致、赤五を含む加槓、槓宣言牌の在庫、リーチ成立、複合打牌、槓ドラ公開時点 |
| 局進行 | 通常・途中流局、次局、延長の場風循環、配牌回数、局内・局間・終局での復元 |
| 採点と精算 | 全和了fixture、複数ロンの共有局面、役・符・本場・供託・責任払い、表裏表示牌を含む物理牌在庫 |
| 原子性 | 不正入力の拒否で既存状態を部分更新しないこと、失敗した再開でtokenを消費しないこと |
| hash | identity hashだけを正規化し、同じ文字列を持つ注釈・配列・nested member・wireの他のbyteを保持すること |

公式ベクトルの `schema_negative: true` は、JSON Schema 検査でも拒否する負例を指定する。状態に依存する負例では、実装の応答と処理後の状態を期待値と比較する。

§8.1.2 の DETACHED は host 内部の席状態である。閉鎖前の選択と元の期限、閉鎖後に続く判断は Quint の有限モデルで検査する。実際の transport では、接続閉鎖後の wire 出力、通常の切断からの再開、再送時の元のバイト列を個別に確認する。[DETACHED 席のモデル](quint/README.md#detached-seatの有限検査)

## 復旧時の記録と局結果

ここでいう capture は検査用の通信記録を指す。wire に送るメッセージと、検査のために添える注釈を区別する。

### 元の時計と再配送時刻を分ける

resume の capture では、元のrequest発行・選択と、同じledgerを再配送した時刻を区別する。過去のaccepted/defaulted ACKや診断を再送するために、新しい接続で元のactionを再入力してはならない。OPEN requestへ再開後に入力する場合も元の時計を使い、再配送でG/T/Bを付与し直さない。交渉順序とreplay範囲の完了前に送られたactionも別途検査する。

### 再開時点の要求状態を記録する

再開後の新しい入力・終端処理の時計を照合する capture では、ホストが保持した元の状態を `context.resume_state.request_states` に記録する。request IDをキーとし、値は元の `issued_at_ms` と `selection`（OPENならnull、固定済みなら `action_id`・`source`・`elapsed_ms`・`time_bank_ms`）を持つ。sourceはuserまたはdefaultであり、wireへ追加するmemberではない。この注釈を使用する場合、元の発行時刻、resume checkpointの `context.now_ms` とcaptureの `at_ms` は同じ単調時計を使い、checkpointはjoinとwelcomeの間に置く。

過去のledgerを再送するだけなら、この元入力の注釈は不要である。過去のOPEN snapshotがcheckpoint時点の固定済み選択より前である場合も、元の履歴をそのまま検査する。新しいsnapshotについてはcheckpoint以後・capture以前という範囲を照合し、配送時刻そのものをsnapshot固定時刻と推測しない。元時計を必要とする新しい処理に十分な証拠がないcaptureは不合格とし、再配送を新しい発行として補わない。これは検査用captureの条件であり、注釈がないことだけを理由にwireの相手へerrorを送る要件ではない。

### 適用済み履歴と再送終端を確認する

`join.resume.last_seq` が正の場合、`ledger` に収録した適用済みprefixを元のwelcomeの下で復元し、そこから新しいwelcomeを検査する。例えばlast_seq=5で自身の終端ACKまで届いていれば、1〜5はledgerに残し、新transportの `messages` には6からの結果eventを記録する。これによりACKと結果のtransaction、既存requestと時計も検査できる。prefixを収録せずに回復を示す場合は、欠落全体を覆う有効なsnapshotで状態を復元できる。正常に完結するcaptureでは、通知した再送終端までの適用または置換を確認する。途中切断までの観測はreceiver traceで扱い、fatal終了時には未配送のsuffixを要求しない。

### 要求の識別と局結果

group descriptorはseatとrequest IDの対応を保持し、配列順だけの変更を別groupやrequestの変更と判定しない。lifecycle fixture内のrequest payloadにも、wireのrequest Schemaと同じ型・数値範囲・member制約を適用する。意味検査だけの通過や、期待値が同じ計算実装に従うことを、構造検査の代わりにしない。

request IDの試験では、自分宛ての要求とgroup descriptorで観測した他seatの要求を区別する。観測済みIDをseat・原因event・groupへ結び付け、別判断や別seatでの再利用をsnapshot・resume後も拒否する。同じpending requestのsnapshot復元とdescriptor配列の並べ替えは許可し、他seatのIDを観測しただけで自分宛てのstale ACKを許可しない。snapshotで省略された過去要求へのstale ACKにも、既知の所有者と終端IDの再利用禁止を適用する。

局結果の試験では、最終通常自摸のsnapshotが海底資格を保持すること、同じリーチ宣言打牌へのpenaltyで供託を控除しないこと、全手牌が可視の国士無双に必要な13種が揃うことを検査する。最終嶺上、リーチ成立後の次手番のpenalty、非公開手牌が残るviewは合法な対照例として区別する。これらは観測可能な必要条件の検査であり、受信者による非公開手牌の復元を要求しない。

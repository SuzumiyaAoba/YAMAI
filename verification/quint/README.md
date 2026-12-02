# YAMAI の Quint 検証モデル

このディレクトリには、YAMAI `1.0-draft.1` の通信と対局の進行を小さな有限状態で調べる 6 つの Quint モデルがある。例えば「3 席の応答が揃う前に ACK が出るか」は要求モデルで、「切断中に確定した ACK が再開後に届くか」は再送モデルで調べる。実際の通信バイト列や手牌を使う検査は検証ガイドにある。[検証ガイド](../README.md#実行方法)

## 6モデルの範囲

| モデル | 検証する対象 | 有限境界と解釈 |
|---|---|---|
| [yamai_protocol.qnt](yamai_protocol.qnt) | session、選択固定→優先順位→ACK→結果、timeout、切断・再開、snapshot、供託の保存則 | seq上限12、期限2、2人の変動する反応者。3人目はnoneで確定済みとし、その定数の通信を射影から除く。seqはこの射影の通信順序を数える |
| [yamai_protocol_extended.qnt](yamai_protocol_extended.qnt) | version/profile/hash/capabilityの交渉、gap/重複/衝突、要求、未配送の履歴範囲、snapshot、終局 | seq上限8、2人の変動する反応者と1人の確定済みnone。交渉値・payload同一性は有限tag。安全性と到達性を検査する |
| [yamai_request_liveness.qnt](yamai_request_liveness.qnt) | 1人の自摸判断または**3人全員**の反応group、個別期限、3種類のron policy、ACK順序、原子的な結果公開 | 1 decision/run、放銃者0、他家1～3、各peerの相対seq 0～3、期限0～2、接続は常時安定 |
| [yamai_resume_delivery.qnt](yamai_resume_delivery.qnt) | 1peerの履歴・受信位置、有限replay範囲、追加backlog、snapshot、切断中の内部処理、一度だけの適用 | 初期化済みの局面以降の相対seqで最大6message、1decision、切断1回、gap1回、snapshot1回。他のgroup memberはothers_readyで要約する。履歴はmessage種別の固定tagを保持する |
| [yamai_session_ledgers.qnt](yamai_session_ledgers.qnt) | session ごとの seq、取消し後の後着診断、終局前に受け付けて終局後に記録する通知、適用済み位置が履歴の末尾にある再開、観戦の初期 snapshot、replay の最初の番号 | 2 席の ledger の seq 上限はそれぞれ 8 と 6。1 局・1 回の取消しを扱い、3 人目の反応者と牌山・時計・payload を省略する。内部状態 `Cancelled` は wire の終端 status `stale` に対応する |
| [yamai_detached_seats.qnt](yamai_detached_seats.qnt) | fatal終了seatの恒久無効化、選択/時計の保存、以後の自動defaultと存続seatの進行 | 4seat、3decision（反応2回と単独自摸番1回）、game-scoped bank。小さい整数のG/T/B、内部準備/外部記録のbarrierを射影する。牌・JSON・実際のtoken暗号・kyoku単位の補充は省略 |

実対局では打牌・槓宣言に対して他家 3 席全員に要求を発行する。基本・拡張モデルはそのうち 1 席の応答を `none` に固定し、残る 2 席を変化させる。3 席とも選択や期限が変わる場合と三家和は `yamai_request_liveness` で確認する。各席の相対 seq は同モデル、送信履歴のどこまで受信者が適用できたかは `yamai_resume_delivery` が扱う。[反応要求の発行](../../docs/yamai-protocol.md#811-要求の発行確定と時計)

## 規範との対応

| 要件 | 対応するモデル上の操作・性質 | 規範 |
|---|---|---|
| 交渉の一致と拒否 | 拡張モデルの `send_hello`、`send_join_good`、`reject_join` と `negotiation_invariant` | [§6 交渉](../../docs/yamai-protocol.md#6-版機能交渉) |
| seq の増加、欠落・重複・内容衝突 | 拡張モデルの `wire_invariant`、`host_replay_range` と再送モデルの `history`、`apply_counts` | [§5 配送番号](../../docs/yamai-protocol.md#5-共通-envelope)・[§12 エラー](../../docs/yamai-protocol.md#12-エラー) |
| 全選択の固定後に ACK と結果を記録 | 要求モデルの `Open → Closed → Decided → Acked → Resolved` と `selectionBeforeAckTest` | [§8.4 競合解決](../../docs/yamai-protocol.md#84-競合解決) |
| 個別期限、未応答席の既定選択、期限前の選択の保持 | 要求モデルの `original_deadlines`、`selected_at`、`default_member` と `request_data_invariant` | [§9.1 計時](../../docs/yamai-protocol.md#91-計時と期限境界) |
| 頭ハネ・三家和・見送り・不採用 | 要求モデルの `expected_chosen`、`expected_ack`、`sanchahoTest` | [§8.4 競合解決](../../docs/yamai-protocol.md#84-競合解決) |
| 切断中の計時と内部解決 | 再送モデルの `internal_progress` と `disconnected_internal_invariant` | [§13.2 切断中の要求](../../docs/yamai-protocol.md#132-履歴の再送による再開) |
| 再送終端の固定と一度だけの適用 | 再送モデルの `frozen_frontier`、`replay_through`、`apply_counts`。新たな出力は再送範囲の後に届く | [§5 配送番号](../../docs/yamai-protocol.md#5-共通-envelope)・[§13.2 履歴の再送](../../docs/yamai-protocol.md#132-履歴の再送による再開) |
| snapshot で選択済み要求を復元 | 再送モデルの `snapshot_phase`、`snapshot_choice`、`selectedSnapshotTest` | [§13.3 置換](../../docs/yamai-protocol.md#133-状態の置換による再開) |
| 終局後に未配送結果や保留通知を届ける | 基本モデルの `endedReplayTest`、拡張モデルの `endedResumeTest`、session ledger モデルの `queuedStaleAfterEndTest` | [§9.2 後着通知](../../docs/yamai-protocol.md#92-再送後着actionの判定順)・[§13.2 再開](../../docs/yamai-protocol.md#132-履歴の再送による再開) |
| 致命的エラーで閉じた席の次の判断 | DETACHED モデルの `closed_session_is_permanent`、`clocks_and_selection`、`twoFutureDecisionsTest` | [§8.1.2 自動応答](../../docs/yamai-protocol.md#812-fatal終了seatの自動応答) |
| 局結果・終局前に要求を解決 | 拡張モデルの `terminalization_invariant`、`end_kyoku`、`end_game` | [§7.5 局結果](../../docs/yamai-protocol.md#75-end_kyoku)・[付録 A 状態機械](../../docs/yamai-protocol.md#appendix-a-セッション状態機械) |
| 供託を含む点数保存 | 基本・拡張モデルの `score_conservation`。リーチ時の控除と精算後の総額を検査する | [§7.6.8 局精算](../../docs/yamai-protocol.md#768-局精算との関係) |

## 実行方法

環境はrootの[flake.nix](../../flake.nix)と[flake.lock](../../flake.lock)で固定する。リポジトリのルートで全検査を実行する。

```sh
nix flake check path:. --no-update-lock-file
```

特定のモデルを調べる場合は、次から該当する 1 行を選ぶ。各検査は共通の `official-data` と `quint-toolchain` を依存先に持つ。最初の 4 モデルは検査を複数の Nix 出力に分け、最後の witness 検査が必要な先行検査を引き込む。残りの 2 モデルはモデルごとに一つの出力へまとめる。`aarch64-darwin` は実行環境の system 名に置き換える。

```sh
nix build path:.#checks.aarch64-darwin.quint-model-witnesses --no-link --print-out-paths
nix build path:.#checks.aarch64-darwin.quint-model-extended-witnesses --no-link --print-out-paths
nix build path:.#checks.aarch64-darwin.quint-request-liveness-witnesses --no-link --print-out-paths
nix build path:.#checks.aarch64-darwin.quint-resume-delivery-witnesses --no-link --print-out-paths
nix build path:.#checks.aarch64-darwin.quint-session-ledgers --no-link --print-out-paths
nix build path:.#checks.aarch64-darwin.quint-detached-seats --no-link --print-out-paths
```

上の `-witnesses` コマンドが表示するディレクトリには、具体的な操作列と到達例のログがある。先行する安全性・時間的性質のログは、それぞれの検査名を指定した `nix build` が表示するディレクトリにある。

| 確かめたい結果 | Nix 検査と出力ファイル |
|---|---|
| 不変条件がすべての有限到達状態で成り立つか | 対象モデルの安全性検査（例 `quint-resume-delivery`）の `quint-verify.log` |
| 公平性などの前提の下で、未解決要求や配送が進むか | 対象モデルの `-temporal` 検査の `quint-verify-temporal.log`。DETACHED モデルは `quint-detached-seats` の出力内の `quint-temporal.log` |
| 想定した操作列を実行できたか、指定の状態に到達したか | `-witnesses` 検査の `quint-tests.log` と `quint-witness.log`。session ledger と DETACHED はそれぞれの出力内の同名ファイル |

例えば再送モデルを変更した直後は、次のコマンドで構文、型、安全性、具体的な操作列を個別に確認できる。

```sh
nix develop --command quint parse verification/quint/yamai_resume_delivery.qnt
nix develop --command quint typecheck verification/quint/yamai_resume_delivery.qnt
nix develop --command quint verify verification/quint/yamai_resume_delivery.qnt --backend tlc --invariants protocol_invariant
nix develop --command quint test verification/quint/yamai_resume_delivery.qnt
```

TLC は初期状態と遷移から有限到達グラフを検査する。`quint test` はモデルに書いた具体的な操作列（run）を実行し、`quint run --witnesses` は指定した状態に到達する例を探索する。各検査に渡す不変条件、時間的性質、探索条件はモデルごとに確認できる。[flake.nix](../../flake.nix)

## 時間的性質と前提

| モデル | 時間的性質 |
|---|---|
| baseline | host_seq_bounded、ended_state_is_quiescent、group_resolves_under_weak_fairness、timeout_closes_under_weak_fairness、resume_returns_under_weak_fairness |
| request | stable_connection_is_preserved、group_resolves_under_stable_connection、timeout_closes_under_stable_connection、late_ack_survives_default_under_stable_connection |
| delivery | internal_terminalization_under_fairness、gap_replay_under_eventual_stable_connection、pending_delivery_under_eventual_stable_connection |
| detached | detached_seat_does_not_block_progress |

要求モデルは接続を安定状態に固定し、時計を進める `tick` と、既定選択・解決を行う `progress` に弱公平性を仮定する。弱公平性とは、実行可能なままの操作に、いずれ実行の機会が来るという前提である。再送モデルでは、切断中もホスト内部の処理は進む。受信側の適用が追いつく性質には、内部処理と配送の弱公平性に加え、ある時点以降は接続が維持されるという条件がある。[要求モデル](yamai_request_liveness.qnt)・[再送モデル](yamai_resume_delivery.qnt)

TLCだけで前提状態の到達性は保証されないため、witnessと具体的runを併用する。requestのsanchahoTestは三家和へ至る操作列を検査する。deliveryのfrozenFrontierTailTestは空のreplay範囲を確定した後にACK/結果を生成し、その追加分を後から正常配送できることを確認する。

## 検証の限界

6モデルを合成する形式的なrefinement/composition theoremは定義していない。モデル同士の名前が似ていることから、相互の性質を自動的に導いてはならない。各モデルの有限境界と前提の下での結果として扱う。

実際のJSON/UTF-8/frame、byte-for-byteの全履歴、暗号学的token、認証・認可、全visibility、実時間・ネットワークlatency、host crash、複数game、無限の切断再接続、全てのエラー・冪等性・chombo、牌の所有と合法手は完全にはモデル化していない。baseline/extended は25点×4人、供託1点で点数保存を検査する。具体的な手牌の役・符・点数は Rocq で公式の和了例と照合し、本場・責任払いは適合試験の採点データで扱う。[採点の検証範囲](../README.md#rocq-による証明)

形式検査の成功を、独立実装同士の相互運用試験や安定版の公開条件の充足と表明してはならない。

## 並列実行時の検証サーバー

Nix 環境の Quint ラッパーは `verify` / `compile` ごとに loopback ポートを選んで Apalache に接続する。明示した `--server-endpoint` も使用できる。JVM の起動待ちは最大 300 試行、gRPC reflection の問い合わせ期限は 30 秒である。`quint-toolchain` の `quint-backend-check.log` で最小モデルが Quint、Apalache、TLC を通過した結果を確認できる。

## DETACHED seatの有限検査

`yamai_detached_seats` は、準備前・OPEN・SELECTEDでのfatal閉鎖を扱い、閉鎖時の選択/時計/ledgerを保存する。次の反応groupと自摸番の2判断が通常期限のdefaultで解決されることを安全性・時間的性質・10個の具体的runで確認する。prepare/start/tick/default/resolve/next_decisionが弱公平に進むことと、存続sessionに必要な出力容量があることを前提とする。モデルでは game 単位の bank を扱う。局ごとの補充と複数席が閉鎖した実装の動作は、対象ホストの試験で確認する。

固定seed20261001、70step、1,000sampleのRust実行で5witness全ての到達を要求する。TLCによる有限到達グラフ全体の安全性/temporal検査とは別の到達性確認である。実装全体のrefinementや暗号学的token管理を証明するものではない。

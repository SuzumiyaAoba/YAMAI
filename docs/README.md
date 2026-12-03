# YAMAI draft 1 仕様案内

YAMAI は、4人リーチ麻雀のホスト、AI プレイヤー、観戦・牌譜クライアントが共通の状態と結果を交換するためのプロトコルである。Protocol Version と `riichi-4p` profile revision はともに `1.0-draft.1`。

AI プレイヤーを作るなら、自席に届く合法手から一つ選び、その結果が手牌と河に反映されるまでを付録 B で追える。ホストを作るなら、同じ例で、どの時点で要求を発行し、どの出力を送信履歴に一緒に記録するかを確認できる。[付録 B の完全な通信例](yamai-protocol.md#appendix-b-最小交換例)・[§3.2 ホストの送信履歴](yamai-protocol.md#32-送信履歴と原子的な処理)

## この案内の読み方

- **初めて読む:** [対象範囲](#対象範囲) → [通信の流れ](#通信の流れ) → [状態と識別子](#状態と識別子)
- **実装する:** [実装目的別の参照先](#実装目的別の参照先)から担当機能の仕様へ進む
- **検証する:** [検証ガイド](../verification/README.md)でデータ検査と実装試験を選ぶ
- **HTML で読む:** [検査と HTML](#検査と-html)で生成方法と出力先を確認する

### 文書の役割

| 文書 | 読む場面 | 位置付け |
|---|---|---|
| [プロジェクトの README](../README.md) | 初めてリポジトリを開いたとき | 概要と入口 |
| この仕様案内 | 全体像や担当機能の参照先を探すとき | 読み方のガイド |
| [YAMAI 仕様書](yamai-protocol.md) | メッセージや振る舞いを実装するとき | 規範本文 |
| [成果物の仕様](artifacts.md) | Schema・registry・ベクトルを組み込むとき | 版・配置・hash の契約 |
| [検証ガイド](../verification/README.md) | 検査を実行し、結果の範囲を確認するとき | 手順と適合試験の対応表 |
| [Quint モデルの解説](../verification/quint/README.md) | 有限状態モデルを調べるとき | モデルの境界・前提・実行手順 |

**実装の判断は規範本文を基準にする。** 認証・認可の実装計画やレビューは参考資料であり、仕様を追加・変更するものではない。レビュー内の件数・hash は実施時点の記録として読む。

## 対象範囲

| 領域 | 定義する内容 |
|---|---|
| 接続 | JSON Lines / WebSocket、JSON の制約、資源上限 |
| 交渉 | Protocol Version、profile revision/hash、capability、mode/view、座席・対象 |
| 対局 | 4人リーチ麻雀のルール、牌、合法候補、行動とイベント、点数・局進行 |
| 配送 | session ごとの順序、不変の送信履歴、重複・欠落・衝突の判定 |
| 復旧 | play の resume、有限範囲の再送、snapshot による状態置換 |
| 適合性 | 必須試験、公式テストベクトル、実行検査と形式モデルの範囲 |

3人麻雀、AI の推論方法、アカウント、資格情報の発行方式、レーティングおよび課金は定義しない。公開サービスはゲーム・記録・座席・view・resume token・ログの認可を別の security/authorization profile で定義する。

## 実装目的別の参照先

| 目的 | 主に読む節 |
|---|---|
| 通信クライアント | 仕様書 [§4 JSON と transport](yamai-protocol.md#4-json-と-transport)、[§5 envelope](yamai-protocol.md#5-共通-envelope)、[§6 交渉](yamai-protocol.md#6-版機能交渉) |
| AI の行動選択 | [§7.3 牌](yamai-protocol.md#73-牌)、[§8.1 候補の受信](yamai-protocol.md#81-request)、[§8.2 選択の返し方](yamai-protocol.md#82-action)、[§9 ACK と期限](yamai-protocol.md#9-ack-と-timeout) |
| 対局ホスト | [§3 状態モデル](yamai-protocol.md#3-プロトコルモデル)、[§7.3.2 合法候補の生成](yamai-protocol.md#732-合法候補の生成)、[§10 イベント順序](yamai-protocol.md#10-イベント順序) |
| 採点と局精算 | [§7.5 局結果](yamai-protocol.md#75-end_kyoku)、[§7.6 役・符・支払い](yamai-protocol.md#76-riichi-4p-の採点規範完全定義)、[計算例](yamai-protocol.md#76a-計算例)、[採点入力と期待結果](../test-vectors/riichi-4p/1.0-draft.1/scoring.json) |
| 観戦・牌譜 | [§11 mode と view](yamai-protocol.md#11-visibility-と-mode)、[§13 snapshot](yamai-protocol.md#13-再接続と-snapshot) |
| エラーと再接続 | [§12 エラー](yamai-protocol.md#12-エラー)、[§13 再接続](yamai-protocol.md#13-再接続と-snapshot)、[§15 資源上限](yamai-protocol.md#15-資源安全要件) |
| 拡張機能 | [§14 拡張](yamai-protocol.md#14-拡張)、[§19 識別子](yamai-protocol.md#19-識別子と-registry) |
| 公開サービスの認証・認可 | [§18.6 主体・対局・座席・記録の認可](yamai-protocol.md#186-サービスの認証認可との境界)、[§13.1 再開用トークンの確定と失効](yamai-protocol.md#131-resume-token) |
| 適合性の確認 | [§17 適合性](yamai-protocol.md#17-適合性)、[成果物の仕様](artifacts.md)、[検証ガイド](../verification/README.md) |

## 通信の流れ

```mermaid
sequenceDiagram
    participant H as Host
    participant P as Player
    H->>P: hello（版・profile・機能・受信上限）
    P->>H: join（選択した組・mode・view）
    H->>P: welcome（session・座席・rules）
    H->>P: event（確定した状態）
    H->>P: request（候補・期限・request_id）
    P->>H: action（request_id・action_id）
    Note over H: 選択を確定し、競合を解決
    H->>P: ack（選択の結果）
    H->>P: event（対局状態への反映）
```

この図は `play` で自席の選択が採用された場合を示す。`event` を受けたプレイヤーは局面を更新する。`request` が届いたら、その `legal_actions` から一つ選んで ID を返す。打牌は `ack` に続く `dahai` イベントで手牌と河に反映する。鳴きやロンでは他家 3 席の選択をホストが集め、優先順位を決めてから各席へ結果を返す。[§8.4 競合解決](yamai-protocol.md#84-競合解決)

## 状態と識別子

| 値 | 意味 |
|---|---|
| `game_id` | 対局を識別する |
| `session_id` | mode・view と配送状態を識別する |
| `seq` | `welcome` 後にホストが session の送信履歴へ記録する番号。最初は 1 で、新規記録ごとに 1 増える |
| `request_id` | ホストが発行した要求を識別する。同じ要求の再送・復元でも同じ ID を使う |
| `action_id` | その要求の合法候補を識別する。応答では `request_id` と組にして返す |
| `profile_revision` / `profile_hash` | 交渉するルール・採点成果物の同一性を表す |

game の状態、session の配送位置、要求の選択・計時は独立して保持する。同じ `seq` の再送には元の JSON payload の byte 列を使い、再直列化しない。受信側は連続して完全に適用した位置だけを進める。

### 切断したプレイヤーが再開するとき

例えば `seq=4` の要求まで適用して `action` を返し、`seq=5` の ACK と `seq=6` の打牌を受け取る前に接続が切れたとする。元の状態と有効な再開用トークンを持つプレイヤーは、新しい接続で `hello` を受け、`join.resume.last_seq=4` で再開を求める。

ホストが `welcome` で再送範囲を 5〜6 に固定した場合、プレイヤーは元の番号で ACK と打牌を一度ずつ適用する。切断中も時計は進む。再送範囲の末尾まで適用するか、許可された snapshot で復元した後、その時点でも `OPEN` の自席の要求だけに回答する。[§13.2 履歴の再送](yamai-protocol.md#132-履歴の再送による再開)・[§13.3 snapshot の適用](yamai-protocol.md#133-状態の置換による再開)

## モードと情報公開

| `join.mode` | `join.view` の値 | 参加・復旧の指定 | 配信の開始位置 |
|---|---|---|---|
| `play`（新規） | `"seat"` | `room` と `seat` は任意。座席を省略すると最小の空席を割り当てる | `seq=1` の `start_game` |
| `play`（再開） | `"seat"` | `resume.token` で元の座席を特定し、`resume.last_seq` で適用済みの位置を示す | 同じ session の未適用区間、または交渉済みの回復用 snapshot |
| `spectate` | `"public"` | `target` に game を指定 | 開始前の参加は `start_game`。開始後は `seq=1` の public snapshot からライブ配信 |
| `replay` | `"public"`、`"full"`、座席指定（例 `{"seat":2}`） | `target` に game または recording を指定 | 新しい session で `start_game` から、参加時に固定した記録の末尾まで |

行動を選べるのは `play` の自席だけである。非公開の自摸牌は `null`、非公開手牌は枚数だけのオブジェクト（例 `{"count":13}`）で表す。公開範囲は再送、snapshot、診断にも適用する。`public` を選んだ接続でも、サービスは対象を閲覧する権限を確認する。[仕様書 §11](yamai-protocol.md#11-visibility-と-mode)

## 検査と HTML

公式データの版・hash と仕様書の JSON 例は Nix の `official-data` で検査する。`rocq-proofs` は状態遷移の定理を検査し、公式の要求処理と採点の正例を Rocq の定義と照合する。[検証ガイド](../verification/README.md#実行方法)

リポジトリのルートで実行する。Node.js 22.18 以降を用意し、npm の `npx` で mdxr `0.2.0` を取得する。手元に同版の実行ファイルがある場合は、`--mdxr` にそのパスを渡せる。

```sh
node scripts/render_docs.mts
```

生成後は `docs/index.html` を開く。通信図と状態遷移図の描画には CDN から Mermaid を読み込む。オフラインでも通信順と状態遷移を本文で確認できる。

| Markdown 原本 | ルートからの HTML の場所 |
|---|---|
| [プロジェクトの概要](../README.md) | `index.html` |
| [この仕様案内](README.md) | `docs/index.html` |
| [YAMAI 仕様書](yamai-protocol.md) | `docs/yamai-protocol.html` |
| [成果物の仕様](artifacts.md) | `docs/artifacts.html` |
| [検証ガイド](../verification/README.md) | `verification/index.html` |
| [Quint モデルの解説](../verification/quint/README.md) | `verification/quint/index.html` |

手元の `docs/` に `auth-implementation-plan.mdx`（認証・認可の計画）、`spec-review.mdx`（仕様レビュー）、`codebase-review.mdx`（コードレビュー）がある場合は、それぞれ同名の HTML を生成し、この案内の HTML 版にリンクを表示する。レビュー内の件数・hash は各レビュー時点の記録である。[リリースに含まれる文書](artifacts.md#manifest-の契約)

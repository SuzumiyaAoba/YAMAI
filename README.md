# YAMAI — draft 1

YAMAI（Yet Another Mahjong AI Interface）は、4人リーチ麻雀の対局ホストと AI プレイヤーの通信規約です。ホストが合法手を提示し、AI が一つ選ぶと、ホストが打牌・鳴き・和了などの結果を各席に通知します。このリポジトリには、その通信を実装するための仕様書と、実装の挙動を照合するためのテストデータがあります。

| 項目 | 値 |
|---|---|
| Protocol Version | `1.0-draft.1` |
| Profile | `riichi-4p@1.0-draft.1` |
| Release ID | `yamai-1.0-draft.1` |
| 通信形式 | UTF-8 の JSON オブジェクトを JSON Lines または WebSocket のテキストメッセージで送信 |
| モード | `play` / `spectate` / `replay` |

## はじめに

このリポジトリは **仕様書と検証用データ・モデル**を提供します。対局ホストや AI プレイヤーの実装そのものではありません。現在は draft 1 です。

| やりたいこと | 読む順序 |
|---|---|
| 全体像を知る | [仕様案内](docs/README.md) → 下の通信例 |
| AI・ホストを実装する | [最小交換例](docs/yamai-protocol.md#appendix-b-最小交換例) → [実装目的別の参照先](docs/README.md#実装目的別の参照先) → [成果物の仕様](docs/artifacts.md) |
| データや実装を検証する | [検証ガイド](verification/README.md) → [適合35項目との対応](verification/README.md#適合35項目との対応) |
| ブラウザーで読む | [HTML の生成手順](#検証と閲覧) |

## 最初の打牌を確かめる

公式ベクトル V261 には、座席 0 の AI が自摸した `9s` を切るまでの通信が記録されています。`jq` を用意し、リポジトリのルートで次を実行すると、AI が返す `action`、ホストが返す `ack`、河に打牌を反映する `dahai` の順に読めます。[付録 B の最小交換例](docs/yamai-protocol.md#appendix-b-最小交換例)

```sh
jq -r '.V261_session_immutable_wire_ledger.positive.trace.messages[]
  | select(.message.kind == "action" or .message.kind == "ack" or .message.event.type == "dahai")
  | .wire' test-vectors/protocol/1.0-draft.1/vectors.json
```

自作のクライアントやホストでは、担当する機能の正例と負例を入力し、返したメッセージと拒否理由を期待値と照合します。[適合35項目との対応](verification/README.md#適合35項目との対応)

## ドキュメント

| 文書 | 内容 |
|---|---|
| [仕様案内](docs/README.md) | 対象範囲、通信の流れ、実装目的別の参照先 |
| [YAMAI 仕様書](docs/yamai-protocol.md) | 通信、状態遷移、麻雀ルール、採点、復旧、適合性の規範本文 |
| [成果物の仕様](docs/artifacts.md) | ファイル構成、版の一致、profile hash、検査層の関係 |
| [検証ガイド](verification/README.md) | 実行方法、適合35項目と検査の対応、検証範囲 |
| [Quint モデル](verification/quint/README.md) | 6つの有限状態モデル、安全性・到達性・時間的性質 |
| [Rocq による証明](verification/README.md#rocq-による証明) | 交渉、要求の競合解決、再送と snapshot、点数保存を含む定理と検査方法 |

`riichi-4p` は、配牌から局の精算、終局までのルールを定めます。AI の思考方法はプレイヤー側で選べます。公開サービスで座席・観戦・牌譜へのアクセスを許可する条件は、サービス側の認証・認可 profile で定めます。[仕様の対象範囲](docs/README.md#対象範囲)・[公開サービスの認可要件](docs/yamai-protocol.md#186-サービスの認証認可との境界)

## 成果物

実装には、同じ版の Schema、識別子、公式テストベクトルを組にして使います。対象ファイルと profile hash は [release-manifest.json](release-manifest.json) で確認できます。

| 成果物 | Protocol | `riichi-4p` |
|---|---|---|
| JSON Schema | [メッセージ](schemas/protocol/1.0-draft.1/message.schema.json) | [ルール](schemas/riichi-4p/1.0-draft.1/riichi-4p-rules.schema.json)、[採点結果](schemas/riichi-4p/1.0-draft.1/scoring-result.schema.json) |
| Registry | [メッセージと識別子](registry/protocol/1.0-draft.1/registry.json) | [役・符・点数](registry/riichi-4p/1.0-draft.1/registry.json) |
| テストベクトル | [索引](test-vectors/protocol/1.0-draft.1/manifest.json)、[正例・負例](test-vectors/protocol/1.0-draft.1/vectors.json) | [採点入力と期待結果](test-vectors/riichi-4p/1.0-draft.1/scoring.json) |

## 検証と閲覧

同梱データの版・profile hash・JSON Schema は Nix の `official-data`、Rocq の定理と公式例は `rocq-proofs` で検査できます。[実行方法](verification/README.md#実行方法)

文書をブラウザーで読むには、リポジトリのルートで次を実行します。Node.js 22.18 以降、npm の `npx` を使います。mdxr `0.2.0` の初回取得にはネットワーク接続が必要です。

```sh
node scripts/render_docs.mts
```

生成後は `docs/index.html` を開くと、実装したい機能から仕様書の該当節へ移れます。手元に認証・認可の実装計画やレビュー記録があれば、同じ案内から読めます。[原本と生成先の対応](docs/README.md#検査と-html)

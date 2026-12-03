# YAMAI draft 1 成果物の仕様

実装に組み込むファイルは、`yamai-1.0-draft.1` の release manifest から選ぶ。メッセージの形は JSON Schema、使用できる識別子は registry、特定の局面で期待する振る舞いは公式テストベクトルで確認できる。通信・対局・採点の規範は仕様書で定める。[release manifest](../release-manifest.json)・[YAMAI 仕様書](yamai-protocol.md)

## 実装に組み込む手順

1. [版と適用範囲](#版と適用範囲)を確認し、release manifest に列挙された同じ版の成果物を揃える。
2. [配置と参照](#配置と参照)から、受信段階・送信方向に合う Schema を選ぶ。
3. [ケース番号から入力を探す](#ケース番号から入力を探す)手順で正例・負例を取り出す。
4. [検証と適合表明](#検証と適合表明)に従って同梱データを検査し、対象実装の振る舞いも照合する。

**Schema への適合は構造検査の一部であり、状態遷移や採点の正しさまで保証するものではない。** 各検査の役割は [文書と検査の責務](#文書と検査の責務) を参照する。

## 版と適用範囲

| 識別子 | 値 | 固定する対象 |
|---|---|---|
| Protocol Version | `1.0-draft.1` | メッセージ、交渉、状態遷移、message Schema と参照先 |
| Profile | `riichi-4p` | 4人リーチ麻雀のルールと採点 |
| Profile revision | `1.0-draft.1` | profile の規範と派生成果物 |
| Profile hash | `sha256:` に続く64桁の小文字hex | 下記7入力の正規化された内容 |
| Release ID / 公開時の必須 tag | `yamai-1.0-draft.1` | manifest に列挙した成果物一式 |
| WebSocket subprotocol | `yamai.1.draft1` | WebSocket 上で選択するプロトコル |

`profile_hash` の確定値は [release manifest](../release-manifest.json) と [protocol registry](../registry/protocol/1.0-draft.1/registry.json) に記録する。Protocol Version、profile 名、revision、hash の組を交渉で検査し、値を個別に照合しただけで対応する組とみなしてはならない。

release manifest の `published` は `false` であり、本成果物は draft 1 である。公開された組を取得する場合は manifest の `required_git_tag` に従い、全成果物を同じ commit と tag から取得する。

## 文書と検査の責務

| 成果物 | 役割 |
|---|---|
| [仕様書](yamai-protocol.md) | 通信と `riichi-4p` の規範本文。派生成果物と競合する場合の基準 |
| JSON Schema | 型、必須member、範囲、列挙、参照関係の機械検査 |
| Registry | profile、capability、message、event、action、error、rule、役・符の識別子と許可値 |
| 公式ベクトル | 正例と負例、交渉、状態遷移、再送、秘匿、要求、局進行の具体的入力と期待結果 |
| Stateful trace | 時刻付きメッセージ、wire ledger、request、ACK、transaction、snapshot の照合 |
| 採点 fixture | 完全な手牌・ルール・局面と、役・符・支払い・点数の期待結果 |
| 公式データの検査 | 版・索引・profile hash の照合、JSON Schema と本文例の構造検査 |
| Quint モデル | 有限境界と環境仮定の下での安全性・到達性・時間的性質 |
| [Rocq モデルと証明](../verification/README.md#rocq-による証明) | 仕様の操作と任意長の履歴についての定理、公式の要求・採点例との照合 |
| HTML | Markdown・MDXから生成する閲覧用文書。認証の実装計画・レビューは参考文書であり、規範本文を追加しない |

フレーム境界、実時間での応答、対戦相手からの入力を含む状態遷移は、対象実装に公式データを与えて確認する。適合試験23では、実装側で用意した独立の採点系を使う。[適合性](yamai-protocol.md#17-適合性)

## 配置と参照

| 区分 | Protocol | `riichi-4p` |
|---|---|---|
| Schema ディレクトリ | `schemas/protocol/1.0-draft.1/` | `schemas/riichi-4p/1.0-draft.1/` |
| Registry | [registry.json](../registry/protocol/1.0-draft.1/registry.json) | [registry.json](../registry/riichi-4p/1.0-draft.1/registry.json) |
| テスト入力 | [manifest.json](../test-vectors/protocol/1.0-draft.1/manifest.json)、[vectors.json](../test-vectors/protocol/1.0-draft.1/vectors.json) | [scoring.json](../test-vectors/riichi-4p/1.0-draft.1/scoring.json) |

Schema ID は `urn:yamai:schema:protocol:1.0-draft.1:<name>` または `urn:yamai:schema:riichi-4p:1.0-draft.1:<name>`。registry ID は同じ名前空間の `urn:yamai:registry:...` とする。検査では `$ref` を同じ release のローカル Schema 集合から解決し、メッセージが指定する外部参照を取得しない。

受信する段階と方向に応じて Schema の入口を選ぶ。

| 検査する入力 | 使用する Schema | 続いて照合するもの |
|---|---|---|
| ホストに届いた交渉中の `join` | [join-proposal](../schemas/protocol/1.0-draft.1/negotiation/join-proposal.schema.json) | 提示された版・profile・revision/hash の組、mode/view、機能、上限、座席・対象または再開条件 |
| この版の `join` や、送信方向を問わないメッセージの構造例 | [message](../schemas/protocol/1.0-draft.1/message.schema.json) | 9 種の標準 `kind` のいずれかに適合するか。接続上の順序は別途確認する |
| 送信者が分かっている通信 | ホスト発は [host-message](../schemas/protocol/1.0-draft.1/host-message.schema.json)、プレイヤー発は [player-message](../schemas/protocol/1.0-draft.1/player-message.schema.json) | 確立後は、交渉済みの mode/view、番号・要求・対局状態との整合も検査する |
| 一つの session の時刻付き通信記録 | [stateful-trace](../schemas/protocol/1.0-draft.1/stateful-trace.schema.json) | ホストの送受信記録 `messages` と番号付き送信履歴 `ledger` の対応、transaction の順序 |

V63 の負例は、構造が正しい `join` でホストが提示していない版を選ぶため、`unsupported_version` となる。V64 の負例は版の不一致に加えて未知の標準 member を持つため、先に構造違反の `invalid_message` となる。[交渉の検査順](yamai-protocol.md#64-交渉の検査順と境界)

## Profile hash

`profile_hash` は次の7 member を持つ object を作り、RFC 8785 の JCS で正規化して、UTF-8 byte 列に SHA-256 を適用した値である。入力ファイルは vector manifest の `profile_hash_inputs` と release manifest の `profile_hash_scope.inputs` にも記録する。

| 投影member | 入力ファイル |
|---|---|
| `profile_schema` | [profile/riichi-4p.schema.json](../schemas/protocol/1.0-draft.1/profile/riichi-4p.schema.json) |
| `rules_schema` | [riichi-4p-rules.schema.json](../schemas/riichi-4p/1.0-draft.1/riichi-4p-rules.schema.json) |
| `scoring_vectors_schema` | [scoring-vectors.schema.json](../schemas/riichi-4p/1.0-draft.1/scoring-vectors.schema.json) |
| `protocol_registry` | [protocol registry](../registry/protocol/1.0-draft.1/registry.json) |
| `scoring_registry` | [`riichi-4p` registry](../registry/riichi-4p/1.0-draft.1/registry.json) |
| `official_vectors` | [vectors.json](../test-vectors/protocol/1.0-draft.1/vectors.json) |
| `scoring_vectors` | [scoring.json](../test-vectors/riichi-4p/1.0-draft.1/scoring.json) |

自己参照を避けるため、計算前に次の正規化を行う。

1. protocol registry の `profiles[].hash` を除外する。
2. 投影中の `hello.profiles[].hashes` の値、`join.profile_hash`、`welcome.profile_hash` のうち、正しい `sha256:` 付き64桁小文字hex文字列をゼロ hash（`sha256:` に 64 個の `0` を続けた文字列）へ置換する。
3. `wire` は JSON payload を格納した**文字列**である。その中でも、同じ位置にある identity hash の文字列 token だけを置換する。対象は復号した member 名と配列・object 内の位置から特定し、文字列内の他のバイト（空白、member 順、escape 表記を含む）を保つ。
4. 他の member・注釈・配列の値、Schema の `properties`、否定試験の型不正な値を保ったまま、投影 object 全体を JCS で直列化する。入力ファイル自体のインデントや object のキー順はこの段階で正規化される。

この置換は hash の計算用の投影にだけ行う。実際に同じ `seq` を再送するときは、交渉時の hash も含めて最初の payload と同じバイト列を使う。[仕様書 §5](yamai-protocol.md#5-共通-envelope)

規範本文、release manifest、protocol message Schema は profile hash の入力に含めない。protocol Schema とその参照先は Protocol Version で固定し、文書を含む組全体は release manifest と同一 commit/tag で特定する。hash の一致は、認証・認可や相互運用性の成立を意味しない。

## Manifest の契約

[release-manifest.json](../release-manifest.json) は、規範文書、案内文書、全 Schema、registry、テストベクトル、Rocq と Quint の形式モデルを列挙する。`artifact_contract` は本書を参照する。

[vector manifest](../test-vectors/protocol/1.0-draft.1/manifest.json) は、protocol/profile の版と hash、参照する成果物、および全公式ケースの索引 `cases` を持つ。各行の `area` は検査の主題、`id` は `vectors.json` のキー、`expect_positive` と `expect_negative` はそれぞれ正例の判定と負例で期待するエラーコードである。

### ケース番号から入力を探す

たとえば検証ガイドの「V63」は、索引では `V63_version_refusal` という ID を持つ。次の例をリポジトリのルートで実行すると、同じホストの提示に対する正例・負例の版と、負例の拒否理由を確認できる。

```sh
dir=test-vectors/protocol/1.0-draft.1
jq -r --slurpfile index "$dir/manifest.json" '
  ($index[0].cases[] | select(.id | startswith("V63_"))) as $row |
  .[$row.id] as $case |
  "positive \($case.positive.trace.join.version)",
  "negative \($case.negative.trace.join.version)",
  "expect_negative \($row.expect_negative)"
' "$dir/vectors.json"
```

```text
positive 1.0-draft.1
negative 2.0
expect_negative unsupported_version
```

V63 の `trace` は交渉の前提とメッセージをまとめた検査入力である。構文や frame を調べるケースには生の入力、複数の拒否経路を調べるケースには追加の負例もある。実装に渡す部分はケースの種類に合わせて選ぶ。[プロトコルの入力データ](../test-vectors/protocol/1.0-draft.1/vectors.json)

`V261_session_immutable_wire_ledger` で実際に送受信した JSON は各 `wire` にある。時刻付きの `messages` はホストの入出力を両方含み、`ledger` は番号付きのホスト出力を保持する。`direction`、`at_ms`、`transaction_id` は照合用の記録である。[V261 の通信を取り出す](yamai-protocol.md#appendix-b-最小交換例)

採点用の `scoring.json` では、`vectors` が点数計算などの要約例、`fixtures` が局面と期待結果を持つ正例、`negative_fixtures` が期待する拒否理由を持つ負例である。実装試験では共通の `rules` に各例の `rule_overrides` を反映し、`input` と `state` から求めた結果を `expected` と、エラーを `expected_error` と照合する。[採点データ](../test-vectors/riichi-4p/1.0-draft.1/scoring.json)

## 検証と適合表明

```sh
nix develop path:. --command node verification/schema/check.mts
```

このコマンドは profile hash を再計算し、registry と manifest の版・索引、および公式データと本文例の JSON Schema を照合する。[形式モデルの実行手順と適合項目との対応](../verification/README.md)

完全適合を表明するには [仕様書第17節](yamai-protocol.md#17-適合性) の要件を満たす。有限モデルの検査結果は境界と前提を伴って示し、実装間の相互運用試験も対象の版・profile・capability とともに確認する。

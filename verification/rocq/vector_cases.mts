import { officialData } from '../official-data.mts';

// 入力と期待値をそのままデータコンストラクターに写し、解釈と比較を Rocq に渡す。
function literal(text: string): string {
  if (/^[\x20-\x7e]*$/.test(text)) return '"' + text.replaceAll('"', '""') + '"';
  const bytes = Array.from(Buffer.from(text), n => 'Byte.x' + n.toString(16).padStart(2, '0'));
  return '(string_of_list_byte [' + bytes.join('; ') + '])';
}

function term(value: unknown): string {
  if (typeof value === 'string') return '(Text ' + literal(value) + ')';
  if (typeof value === 'boolean') return '(Flag ' + value + ')';
  if (value === null) return 'NullValue';
  if (typeof value === 'number' && Number.isSafeInteger(value)) {
    return value >= 0 ? '(Number ' + value + '%N)' : '(Negative ' + -value + '%positive)';
  }
  if (Array.isArray(value)) return '(Array [' + value.map(term).join('; ') + '])';
  if (value !== null && typeof value === 'object') {
    const fields = Object.entries(value).map(([k, v]) => '(' + literal(k) + ', ' + term(v) + ')');
    return '(Object [' + fields.join('; ') + '])';
  }
  throw new Error('Unsupported fixture value: ' + value);
}

const { vectors, scoring } = officialData();
console.log('From Stdlib Require Import Strings.String Lists.List ZArith.');
console.log('From YAMAI Require Import FixtureJson RequestVectors ScoringVectors.');
console.log('Import ListNotations. Open Scope string_scope.');
// 現版の識別子は ASCII。拡張の文字列も UTF-8 のまま Rocq に届くことを検査する。
console.log('Example fixture_text_encoding : ' + literal('東"🀄') + ' = "東""🀄".');
console.log('Proof. reflexivity. Qed.');
let count = 0;
for (const [name, { positive }] of Object.entries(vectors)) {
  if (positive.trace?.trace_type !== 'request_lifecycle') continue;
  const id = /^(V[0-9]+)(?:_|$)/.exec(name)?.[1];
  if (!id) throw new Error('Invalid request vector ID: ' + name);
  console.log('Example ' + id + ' : RequestVectors.matches ' + term(positive.trace) + '.');
  console.log('Proof. vm_compute. reflexivity. Qed.');
  count++;
}
if (!count) throw new Error('No request_lifecycle vectors');
console.error('Rocq request_lifecycle cases: ' + count);

console.log('Definition official_rules := ' + term(scoring.rules) + '.');
if (!scoring.fixtures.length) throw new Error('No positive scoring fixtures');
for (const fixture of scoring.fixtures) {
  if (!/^[a-z0-9_]+$/.test(fixture.id)) throw new Error('Invalid fixture ID: ' + fixture.id);
  console.log('Example score_' + fixture.id + ' : ScoringVectors.matches official_rules ' + term(fixture) + '.');
  console.log('Proof. vm_compute. repeat split; reflexivity. Qed.');
}
console.error('Rocq scoring cases: ' + scoring.fixtures.length);

// 既知のフリテンと、furiten=false でも履歴から確定する見逃し。
for (const id of ['N06_ron_furiten', 'N42_missed_riichi_wait']) {
  const fixture = scoring.negative_fixtures.find(f => f.id === id);
  if (!fixture) throw new Error('Missing furiten fixture: ' + id);
  console.log('Example ' + id + ' : fixture_furiten_ok ' + term(fixture) + ' = Some false.');
  console.log('Proof. vm_compute. reflexivity. Qed.');
}

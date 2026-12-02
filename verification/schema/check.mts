import assert from 'node:assert/strict';
import { statSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { localFile, officialData, readText, type ProtocolCase, type Release, type ScoringData,
  type Trace, type VectorManifest } from '../official-data.mts';
import { isObject, profileHash, readJson } from './profile-hash.mts';

const { Ajv2020 }: typeof import('ajv/dist/2020.js') = createRequire(import.meta.url)('ajv/dist/2020');
const load = (name: string) => readJson(readText(name), name);

function* requests(trace: Trace): Generator<Record<string, unknown>> {
  yield* trace.requests ?? [];
  for (const part of trace.request_lifecycles ?? []) yield* requests(part);
}

// 自己参照を除くため hash 計算時にゼロ化される、正例の交渉メッセージを別に照合する。
function checkIdentity(value: unknown, manifest: VectorManifest, where: string): void {
  if (Array.isArray(value)) {
    for (const child of value) checkIdentity(child, manifest, where);
    return;
  }
  if (!isObject(value)) return;
  if ((value.kind === 'join' || value.kind === 'welcome') && value.profile === manifest.profile &&
      value.profile_revision === manifest.profile_revision) {
    assert.equal(value.profile_hash, manifest.profile_hash, where);
  }
  if (value.kind === 'hello') {
    assert.ok(Array.isArray(value.profiles), where);
    for (const profile of value.profiles) {
      if (isObject(profile) && profile.name === manifest.profile && Array.isArray(profile.revisions) &&
          profile.revisions.includes(manifest.profile_revision)) {
        assert.ok(isObject(profile.hashes), where);
        assert.equal(profile.hashes[manifest.profile_revision], manifest.profile_hash, where);
      }
    }
  }
  if (value.message && typeof value.wire === 'string') {
    assert.deepEqual(readJson(value.wire, where), value.message, where + ': wire and message differ');
  }
  for (const child of Object.values(value)) checkIdentity(child, manifest, where);
}

// Schema で単独の記録の構造を検査した後、正準 ledger と実際の配送を照合する。
function checkLedger(trace: Trace, where: string): void {
  const { ledger, messages, ledger_start_seq: start = 1 } = trace;
  assert.ok(ledger && messages, where);
  const transactions = new Set<string>();
  for (const [i, row] of ledger.entries()) {
    const at = `${where}: ledger[${i}]`;
    assert.equal(row.seq, start + i, at + ': ledger is not contiguous');
    assert.equal(row.message.seq, row.seq, at + ': envelope seq differs');
    assert.equal(row.message.session_id, trace.session_id, at + ': wrong session');
    assert.equal(row.message.game_id, trace.game_id, at + ': wrong game');
    if (row.transaction_id !== ledger[i - 1]?.transaction_id) {
      assert.ok(!transactions.has(row.transaction_id), at + ': interleaved transaction');
      transactions.add(row.transaction_id);
    }
  }
  for (const step of messages) {
    if (step.message.seq === undefined) continue; // 交渉・player 入力は ledger 外
    const row: (typeof ledger)[number] | undefined = ledger[step.message.seq - start];
    const at = `${where}: delivery of seq=${step.message.seq}`;
    assert.ok(row, at + ': missing ledger entry');
    assert.equal(step.wire, row.wire, at + ': wire differs from ledger');
    if (step.transaction_id !== undefined) assert.equal(step.transaction_id, row.transaction_id, at);
    if (step.operation_id !== undefined) assert.equal(step.operation_id, row.operation_id, at);
  }
}

export function checkSchemas(release: Release, manifest: VectorManifest,
  vectors: Record<string, ProtocolCase>, scoring: ScoringData): number {
  const ajv = new Ajv2020({ strict: false });
  const schemaIds = release.schemas.map(file => {
    const schema = load(file);
    assert.ok(isObject(schema) && typeof schema.$id === 'string', file);
    ajv.addSchema(schema);
    return schema.$id;
  });
  for (const id of schemaIds) ajv.getSchema(id);
  const protocol = 'urn:yamai:schema:protocol:' + release.protocol.version + ':';
  const profile = 'urn:yamai:schema:riichi-4p:' + manifest.profile_revision + ':';
  const wire = ajv.getSchema(protocol + 'request')?.schema;
  assert.ok(isObject(wire) && Array.isArray(wire.required), 'Missing request schema');
  const envelope = new Set(['yamai', 'kind', 'session_id', 'game_id', 'seq']);
  const payload = ajv.compile({ ...wire, $id: protocol + 'fixture-request',
    required: wire.required.filter((key: string) => !envelope.has(key)) });
  let checked = 0;
  function check(id: string, value: unknown, where: string, valid = true) {
    const validate = ajv.getSchema(id);
    if (!validate) throw new Error('Unknown schema ' + id);
    checked++;
    if (validate(value) !== valid) throw new Error(where + ' (' + id + '): ' + ajv.errorsText(validate.errors));
  }
  check(protocol + 'vector-manifest', manifest, 'manifest');
  for (const [name, item] of Object.entries(vectors)) {
    checkIdentity(item.positive, manifest, name);
    checkIdentity(item.positive_messages, manifest, name);
    if ('kind' in item.positive) check(protocol + 'message', item.positive, name);
    for (const m of item.positive_messages ?? []) check(protocol + 'message', m, name);
    const negatives = [...(item.negative === undefined ? [] : [item.negative]),
      ...(item.negative_variants ?? []), ...(item.negative_messages ?? [])];
    for (const m of negatives) {
      if (item.schema_negative) check(protocol + 'message', m, name, false);
      if (!m.trace) continue;
      if (m.trace.trace_type === 'wire_direction') {
        check(protocol + m.trace.direction + '-message', m.trace.message, name, false);
      }
      let rejected = false;
      for (const r of requests(m.trace)) {
        checked++;
        if (!payload(r)) rejected = true;
      }
      if ((rejected && item.negative_expect !== 'invalid_message') || (!rejected && item.schema_negative)) {
        throw new Error(name + ': request payload disagrees with the designated negative outcome');
      }
    }
    const trace = item.positive.trace ?? {};
    for (const r of requests(trace)) {
      checked++;
      if (!payload(r)) throw new Error(name + ': ' + ajv.errorsText(payload.errors));
    }
    if (trace.trace_type === 'negotiation') {
      const { hello, join, welcome } = trace;
      check(protocol + 'hello', hello, name);
      check(protocol + 'join', join, name);
      check(protocol + 'welcome', welcome, name);
      assert.ok(hello && join && welcome, name);
      assert.equal(welcome.resumed, Object.hasOwn(join, 'resume'), name + ': resumed differs from join');
      const [host, player] = [hello, join].map(({ capabilities: { required, optional } }) => {
        const offered = new Set([...required, ...optional]);
        assert.equal(offered.size, required.length + optional.length, name + ': repeated capability');
        return offered;
      });
      const enabled = [...host].filter(c => player.has(c) && (join.mode === 'play' || c !== 'resume')).sort();
      assert.ok([...hello.capabilities.required, ...join.capabilities.required].every(c => enabled.includes(c)),
        name + ': required capability not enabled');
      assert.deepEqual(welcome.capabilities, enabled, name + ': capability selection differs from offers');
    }
    if (trace.trace_type === 'wire_direction') check(protocol + trace.direction + '-message', trace.message, name);
    if (trace.trace_type === 'session') {
      check(protocol + 'stateful-trace', trace, name);
      checkLedger(trace, name);
    }
    if (trace.operation === 'legal_actions') {
      assert.ok(Array.isArray(trace.expected), name);
      for (const a of trace.expected) check(protocol + 'action#/$defs/actionObject', a, name);
    }
    if (trace.operation === 'event_state') {
      assert.ok(Array.isArray(trace.input?.events), name);
      for (const e of trace.input.events) check(protocol + 'event#/properties/event', e, name);
    }
  }
  check(profile + 'scoring-vectors', scoring, 'scoring');
  let examples = 0;
  const document = readText(release.protocol.document);
  for (const block of document.matchAll(/^\x60\x60\x60json\r?\n([\s\S]*?)^\x60\x60\x60\r?$/gm)) {
    const where = release.protocol.document + ':' + document.slice(0, block.index).split('\n').length;
    const obj = readJson(block[1], where);
    assert.ok(isObject(obj), where);
    checkIdentity(obj, manifest, where);
    if ('kind' in obj) check(protocol + 'message', obj, where);
    else if ('type' in obj) check(protocol + 'event#/properties/event', obj, where);
    else if ('action_id' in obj) check(protocol + 'action#/$defs/actionCandidate', obj, where);
    else if ('hands' in obj) check(protocol + 'common#/$defs/hands', obj.hands, where);
    else throw new Error(where + ': unknown example type');
    examples++;
  }
  assert.ok(examples > 0, 'Missing normative JSON examples');
  return checked;
}

interface ProtocolRegistry {
  protocol_version: string; schema_files: string[];
  profiles: { id: string; revision: string; hash: string }[];
}
interface ScoringRegistry {
  protocol_version: string; schema_files: string[]; profile: string; scoring_vectors: string;
  scoring_fixture_count: number; scoring_negative_fixture_count: number; required_test_vectors: string[];
}
function checkRelease(release: Release, manifest: VectorManifest, vectors: Record<string, ProtocolCase>, scoring: ScoringData): string {
  for (const file of [...release.normative_documents, ...release.informational_documents,
    ...release.formal_verification.models, ...release.test_vectors, ...release.registries]) {
    assert.ok(statSync(localFile(file)).isFile(), file);
  }
  const protocolRegistry = load(release.registries[0]) as ProtocolRegistry;
  const scoringRegistry = load(release.registries[1]) as ScoringRegistry;
  const version = release.protocol.version;
  const selected = release.profiles.find(p => p.name === manifest.profile);
  assert.ok(selected, 'Unknown profile ' + manifest.profile);
  const { name, revision, profile_hash } = selected;
  for (const artifact of [protocolRegistry, scoringRegistry, manifest, scoring]) assert.equal(artifact.protocol_version, version);
  assert.equal(scoringRegistry.profile, name);
  assert.equal(manifest.profile_revision, revision);
  assert.equal(scoring.profile_revision, revision);
  assert.deepEqual(manifest.registry, release.registries);
  assert.deepEqual(release.test_vectors.toSorted(), [
    'test-vectors/protocol/' + version + '/manifest.json', manifest.vectors, manifest.scoring_vectors,
  ].sort());
  assert.equal(manifest.schema_root, release.protocol.message_schema_root);
  assert.equal(scoringRegistry.scoring_vectors, manifest.scoring_vectors);
  const manifestSchema = 'schemas/protocol/' + version + '/vector-manifest.schema.json';
  assert.deepEqual(release.schemas.toSorted(), [...protocolRegistry.schema_files, ...scoringRegistry.schema_files, manifestSchema].sort());
  assert.deepEqual(manifest.cases.map(c => c.id).sort(), Object.keys(vectors).sort());
  for (const c of manifest.cases) assert.equal(vectors[c.id].negative_expect, c.expect_negative, c.id);
  const fixtureIds = new Set(scoring.fixtures.map(f => f.id));
  const ids = [...scoring.fixtures, ...scoring.negative_fixtures].map(f => f.id);
  assert.equal(new Set(ids).size, ids.length, 'Duplicate scoring fixture ID');
  assert.equal(scoringRegistry.scoring_fixture_count, scoring.fixtures.length);
  assert.equal(scoringRegistry.scoring_negative_fixture_count, scoring.negative_fixtures.length);
  assert.deepEqual(scoring.vectors.map(v => v.id).sort(), scoringRegistry.required_test_vectors.toSorted());
  for (const vector of scoring.vectors) {
    for (const id of vector.fixture_ids ?? []) assert.ok(fixtureIds.has(id), vector.id + ': unknown fixture ' + id);
  }

  const inputs = {
    profile_schema: 'schemas/protocol/' + version + '/profile/' + name + '.schema.json',
    rules_schema: 'schemas/' + name + '/' + revision + '/' + name + '-rules.schema.json',
    scoring_vectors_schema: 'schemas/' + name + '/' + revision + '/scoring-vectors.schema.json',
    protocol_registry: release.registries[0], scoring_registry: release.registries[1],
    official_vectors: manifest.vectors, scoring_vectors: manifest.scoring_vectors,
  };
  assert.deepEqual(Object.values(inputs), release.profile_hash_scope.inputs);
  assert.deepEqual(Object.values(inputs), manifest.profile_hash_inputs);
  assert.equal(release.profile_hash_scope.canonicalization, 'RFC8785-JCS');
  assert.equal(manifest.profile_hash_canonicalization, 'RFC8785-JCS');
  const digest = profileHash({
    profile_schema: load(inputs.profile_schema), rules_schema: load(inputs.rules_schema),
    scoring_vectors_schema: load(inputs.scoring_vectors_schema), protocol_registry: protocolRegistry,
    scoring_registry: scoringRegistry, official_vectors: vectors, scoring_vectors: scoring,
  });
  assert.equal(digest, profile_hash, 'Release profile hash');
  assert.equal(digest, manifest.profile_hash, 'Vector manifest profile hash');
  assert.equal(digest, protocolRegistry.profiles.find(p => p.id === name && p.revision === revision)?.hash, 'Registry profile hash');
  return digest;
}

if (process.argv[1] && pathToFileURL(path.resolve(process.argv[1])).href === import.meta.url) {
  const { release, manifest, vectors, scoring } = officialData(readJson);
  const digest = checkRelease(release, manifest, vectors, scoring);
  const count = checkSchemas(release, manifest, vectors, scoring);
  console.log('Draft 2020-12: ' + release.schemas.length + ' schemas, ' + count + ' instance checks');
  console.log('Protocol cases: ' + manifest.cases.length + ', scoring fixtures: ' + scoring.fixtures.length +
    ' positive / ' + scoring.negative_fixtures.length + ' negative\n' + digest);
}

import assert from 'node:assert/strict';
import test from 'node:test';
import { officialData } from '../official-data.mts';
import { checkSchemas } from './check.mts';
import { normalizeWire, readJson } from './profile-hash.mts';

const { release, manifest, vectors, scoring } = officialData();

test('wire normalization replaces only the identity token at its decoded path', () => {
  const digest = 'sha256:' + 'a'.repeat(64);
  const zero = 'sha256:' + '0'.repeat(64);
  const prefix = '{"note":"' + digest + '", "kind":"hello", "profiles":[{"ha\\u0073hes":{"r": ';
  const suffix = '}, "extra":["' + digest + '"]}]}';
  assert.equal(normalizeWire(prefix + '"' + digest.replace('a', '\\u0061') + '"' + suffix),
    prefix + '"' + zero + '"' + suffix);
  const duplicate = '{"kind":"join","profile_hash":"' + digest + '","profile_ha\\u0073h":null}';
  assert.equal(normalizeWire(duplicate), duplicate);
  assert.throws(() => readJson(duplicate, 'release.json'), /duplicate member/);
});

test('a welcome cannot claim an unnegotiated resume or omit a negotiated token', () => {
  const key = 'V436_resume_requires_enabled_capability';
  const { positive, negative } = vectors[key];
  assert.ok(negative);
  const check = (input: typeof positive) => checkSchemas(release, manifest,
    { [key]: { positive: input, negative_expect: 'resume_unavailable' } }, scoring);
  check(positive);
  assert.throws(() => check(negative), /capability selection differs/);
  const fresh = structuredClone(vectors.V63_version_refusal.positive);
  const welcome = fresh.trace?.welcome;
  assert.ok(welcome);
  delete welcome.resume; // resumed=false is not permission to omit the token
  assert.throws(() => check(fresh), /welcome/);
});

test('session traces compare delivery bytes and reject interleaved transactions', () => {
  for (const [key, error] of [
    ['V261_session_immutable_wire_ledger', /wire differs from ledger/],
    ['V262_session_transaction_cannot_interleave', /interleaved transaction/],
  ] as const) {
    const { negative, negative_expect } = vectors[key];
    assert.ok(negative);
    assert.throws(() => checkSchemas(release, manifest, { [key]: { positive: negative, negative_expect } }, scoring), error);
  }
});

test('both routes check the actual request fields of a fixture', () => {
  for (const key of ['V38_chombo_cancels_offender', 'V31_group_grace_zero']) {
    for (const [field, bad] of [['timeout_ms', -1], ['time_bank_ms', true], ['decision_group_deadline_ms', 1200001]] as const) {
      const item = structuredClone(vectors[key]);
      const check = () => checkSchemas(release, manifest, { [key]: item }, scoring);
      const request = item.positive.trace?.requests?.[0];
      const negative = item.negative?.trace?.requests?.[0];
      assert.ok(request && negative);
      const prior = request[field];
      request[field] = bad;
      assert.throws(check, { message: new RegExp(key) });
      request[field] = prior;
      negative[field] = bad;
      item.negative_expect = 'invalid_message';
      check();
      item.negative_expect = 'invalid_action';
      assert.throws(check, { message: new RegExp(key) });
    }
  }
});

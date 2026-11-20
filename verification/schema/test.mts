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

import { createHash } from 'node:crypto';
import { createRequire } from 'node:module';
import type { JSONPath, Node } from 'jsonc-parser';

const { parseTree, getNodeValue, findNodeAtLocation }: typeof import('jsonc-parser') =
  createRequire(import.meta.url)('jsonc-parser');
const zero = 'sha256:' + '0'.repeat(64);
const isDigest = (value: unknown) => typeof value === 'string' && value.length === zero.length && /^sha256:[0-9a-f]{64}$/.test(value);
export const isObject = (value: unknown): value is Record<string, unknown> =>
  value !== null && typeof value === 'object' && !Array.isArray(value);

function validTree(node: Node): boolean {
  const children = node.children ?? [];
  if (node.type === 'object') {
    const names = children.map(property => property.children?.[0].value);
    if (new Set(names).size !== names.length) return false;
  }
  if (node.type === 'string' && !node.value.isWellFormed()) return false;
  return children.every(validTree);
}

function treeOf(source: string): Node | undefined {
  const errors: import('jsonc-parser').ParseError[] = [];
  const tree = parseTree(source, errors, { disallowComments: true, allowTrailingComma: false });
  return tree && !errors.length && validTree(tree) ? tree : undefined;
}

export function readJson(source: string, file: string): unknown {
  const tree = treeOf(source);
  if (!tree) throw new Error(file + ': invalid JSON or duplicate member');
  return JSON.parse(source);
}

interface Identity { parent: Record<string, unknown>; key: string; path: JSONPath }
function identities(value: Record<string, unknown>): Identity[] {
  if ((value.kind === 'join' || value.kind === 'welcome') && isDigest(value.profile_hash)) {
    return [{ parent: value, key: 'profile_hash', path: ['profile_hash'] }];
  }
  if (value.kind !== 'hello' || !Array.isArray(value.profiles)) return [];
  const result: Identity[] = [];
  for (const [i, profile] of value.profiles.entries()) {
    if (!isObject(profile) || !isObject(profile.hashes)) continue;
    for (const [revision, digest] of Object.entries(profile.hashes)) {
      if (isDigest(digest)) result.push({ parent: profile.hashes, key: revision, path: ['profiles', i, 'hashes', revision] });
    }
  }
  return result;
}

// wire の空白・escape・member 順も hash 入力なので、対象 token の範囲だけ書き換える。
export function normalizeWire(wire: string): string {
  const tree = treeOf(wire);
  if (tree?.type !== 'object') return wire;
  const tokens = identities(getNodeValue(tree)).map(({ path }) => {
    const token = findNodeAtLocation(tree, path);
    if (!token) throw new Error('Missing identity token at ' + JSON.stringify(path));
    return token;
  });
  for (const { offset, length } of tokens.sort((a, b) => b.offset - a.offset)) {
    wire = wire.slice(0, offset) + JSON.stringify(zero) + wire.slice(offset + length);
  }
  return wire;
}

function normalize(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(normalize);
  if (!isObject(value)) return value;
  const result = Object.fromEntries(Object.entries(value).map(([key, item]) =>
    [key, key === 'wire' && typeof item === 'string' ? normalizeWire(item) : normalize(item)]));
  for (const { parent, key } of identities(result)) parent[key] = zero;
  return result;
}

function canonical(value: unknown): string {
  if (Array.isArray(value)) return '[' + value.map(canonical).join(',') + ']';
  if (isObject(value)) return '{' + Object.keys(value).sort().map(key =>
    JSON.stringify(key) + ':' + canonical(value[key])).join(',') + '}';
  if (typeof value === 'number' && !Number.isSafeInteger(value)) throw new Error('Unsafe number in profile hash input');
  return JSON.stringify(value);
}

interface HashInputs {
  protocol_registry: { profiles: { hash: string }[] };
  [field: string]: unknown;
}
export function profileHash(inputs: HashInputs): string {
  const registry = inputs.protocol_registry;
  const profiles = registry.profiles.map(({ hash, ...profile }) => profile);
  const projection = { ...inputs, protocol_registry: { ...registry, profiles } };
  return 'sha256:' + createHash('sha256').update(canonical(normalize(projection))).digest('hex');
}

import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export interface Release {
  protocol: { version: string; document: string; message_schema_root: string };
  profiles: { name: string; revision: string; profile_hash: string }[];
  normative_documents: string[];
  informational_documents: string[];
  formal_verification: { models: string[] };
  test_vectors: string[];
  schemas: string[];
  registries: [string, string];
  profile_hash_scope: { inputs: string[]; canonicalization: string };
}

export interface VectorManifest {
  protocol_version: string;
  profile: string;
  profile_revision: string;
  profile_hash: string;
  profile_hash_inputs: string[];
  profile_hash_canonicalization: string;
  registry: string[];
  schema_root: string;
  vectors: string;
  scoring_vectors: string;
  cases: { id: string; expect_negative: string }[];
}

interface TraceRecord {
  wire: string;
  message: { seq?: number; session_id?: string; game_id?: string };
  transaction_id?: string;
  operation_id?: string;
}

interface CapabilityOffer {
  required: string[];
  optional: string[];
}

export interface Trace {
  trace_type?: string;
  session_id?: string;
  game_id?: string;
  ledger_start_seq?: number;
  ledger?: (TraceRecord & { seq: number; transaction_id: string; operation_id: string })[];
  messages?: TraceRecord[];
  direction?: 'host' | 'player';
  message?: unknown;
  hello?: { capabilities: CapabilityOffer };
  join?: { mode: string; capabilities: CapabilityOffer; resume?: unknown };
  welcome?: Record<string, unknown>;
  operation?: string;
  requests?: Record<string, unknown>[];
  request_lifecycles?: Trace[];
  expected?: unknown;
  input?: { events?: unknown[] };
}

interface CaseInput { kind?: string; trace?: Trace }
export interface ProtocolCase {
  positive: CaseInput;
  negative?: CaseInput;
  positive_messages?: CaseInput[];
  negative_messages?: CaseInput[];
  negative_variants?: CaseInput[];
  negative_expect: string;
  schema_negative?: boolean;
}

export interface ScoringData {
  protocol_version: string;
  profile_revision: string;
  rules: unknown;
  fixtures: { id: string }[];
  negative_fixtures: { id: string }[];
  vectors: { id: string; fixture_ids?: string[] }[];
}

const root = fileURLToPath(new URL('../', import.meta.url));
export function localFile(name: string): string {
  if (path.isAbsolute(name) || name.split('/').includes('..')) throw new Error('Invalid release path: ' + name);
  return path.join(root, name);
}
export function readText(name: string): string {
  return new TextDecoder('utf-8', { fatal: true }).decode(readFileSync(localFile(name)));
}

/** 規範データの入口を共有する。ここでは値を解釈せず、参照先のファイルを選ぶ。 */
export function officialData(decode: (source: string, name: string) => unknown = source => JSON.parse(source)) {
  const load = (name: string) => decode(readText(name), name);
  const release = load('release-manifest.json') as Release;
  const manifest = load('test-vectors/protocol/' + release.protocol.version + '/manifest.json') as VectorManifest;
  const vectors = load(manifest.vectors) as Record<string, ProtocolCase>;
  const scoring = load(manifest.scoring_vectors) as ScoringData;
  return { release, manifest, vectors, scoring };
}

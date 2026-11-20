import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { parseArgs } from 'node:util';

const project = fileURLToPath(new URL('../', import.meta.url));
const guides = {
  'auth-implementation-plan.mdx': '認証・認可機能の実装計画',
  'spec-review.mdx': '仕様レビュー（実施時点の記録）',
  'codebase-review.mdx': 'コードレビュー（実施時点の記録）',
};
const documents = new Map<string, string>([
  ['README.md', 'index.html'],
  ['docs/README.md', 'docs/index.html'],
  ['docs/yamai-protocol.md', 'docs/yamai-protocol.html'],
  ['docs/artifacts.md', 'docs/artifacts.html'],
  ['verification/README.md', 'verification/index.html'],
  ['verification/quint/README.md', 'verification/quint/index.html'],
  ...Object.keys(guides).map((name): [string, string] => ['docs/' + name, 'docs/' + name.replace(/\.mdx$/, '.html')]),
]);

export function toMdx(root: string, source: string, output: string, version: string): string {
  const nativeMdx = source.endsWith('.mdx');
  const input = readFileSync(path.join(root, source), 'utf8').replace(/\r\n?/g, '\n');
  const lines = input.split('\n');
  const title = nativeMdx ? '' : (lines.shift() ?? '').replace(/^# /, '');
  let body = lines.join('\n');
  if (source === 'docs/yamai-protocol.md') body = body.replace(/\n## 目次\n[^]*?(?=\n## 1\.)/, '\n');
  if (source === 'docs/README.md') {
    const local = Object.entries(guides)
      .filter(([name]) => existsSync(path.join(root, 'docs', name)))
      .map(([name, label]) => '- [' + label + '](' + name + ')');
    if (local.length) body += '\n\n## ローカルの参考資料\n\n' + local.join('\n') + '\n';
  }

  function link(match: string, label: string, target: string, fragment = ''): string {
    if (target.includes(':') || target.startsWith('/')) return match;
    const relative = path.normalize(path.join(path.dirname(source), target));
    if (documents.has(relative) && relative.endsWith('.mdx') && !existsSync(path.join(root, relative))) return label;
    const destination = documents.get(relative) ?? relative;
    return '[' + label + '](' + path.relative(path.dirname(output), destination).split(path.sep).join('/') + fragment + ')';
  }
  const result: string[] = [];
  if (!nativeMdx) result.push('---', 'title: ' + JSON.stringify(title), 'version: ' + JSON.stringify(version),
    'editor: "none"', '---', '', '<Toc depth="3" min="2" title="目次" open="false" />');

  const rows = body.split('\n');
  if (rows.at(-1) === '') rows.pop();
  let fence = '';
  let table = false;
  for (const [index, line] of rows.entries()) {
    if (table && !line.trimStart().startsWith('|')) {
      result.push('', '</Stack>', '');
      table = false;
    }
    const marker = /^\s*(`{3,}|~{3,})(.*)$/.exec(line);
    if (marker) {
      const [, delimiter, rest] = marker;
      if (!fence && (delimiter[0] !== '`' || !rest.includes('`'))) fence = delimiter;
      else if (fence && delimiter[0] === fence[0] && delimiter.length >= fence.length && !rest.trim()) fence = '';
      result.push(line);
      continue;
    }
    if (fence) {
      result.push(line);
      continue;
    }
    if (!table && line.trimStart().startsWith('|') && /^\s*\|(?:\s*:?-{3,}:?\s*\|)+\s*$/.test(rows[index + 1] ?? '')) {
      result.push('<Stack gap="none" className="overflow-x-auto">', '');
      table = true;
    }
    // Preserve code spans byte for byte while converting links around them.
    const spans = /(?<!`)(`+)(?!`)(.*?)(?<!`)\1(?!`)/g;
    const code = [...line.matchAll(spans)];
    const linked = line.replace(/\[([^\]]+)\]\(([^\s)#]+)(#[^)]*)?\)/g, (match, label, target, fragment, offset) =>
      code.some(span => span.index <= offset && offset < span.index + span[0].length)
        ? match : link(match, label, target, fragment));
    if (nativeMdx) {
      result.push(linked);
      continue;
    }
    const escape = (text: string) => text.replace(/(?<!\\)([{}])/g, '\\$1').replaceAll('<', '&lt;');
    let converted = '', last = 0;
    for (const span of linked.matchAll(spans)) {
      converted += escape(linked.slice(last, span.index)) + span[0];
      last = span.index + span[0].length;
    }
    result.push(converted + escape(linked.slice(last)));
  }
  if (table) result.push('', '</Stack>', '');
  return result.join('\n') + '\n';
}

function main() {
  const { values } = parseArgs({ options: { mdxr: { type: 'string' }, help: { type: 'boolean', short: 'h' } } });
  if (values.help) {
    console.log('Usage: node scripts/render_docs.mts [--mdxr PATH]');
    return;
  }
  const renderer = values.mdxr ?? 'npx';
  const prefix = values.mdxr ? [] : ['--yes', '@suzumiyaaoba/mdxr@0.2.0'];
  const { protocol }: { protocol: { version: string } } = JSON.parse(readFileSync(path.join(project, 'release-manifest.json'), 'utf8'));
  for (const [source, output] of documents) {
    if (source.endsWith('.mdx') && !existsSync(path.join(project, source))) continue;
    const intermediate = path.join(project, '.mdxr/render', source.replace(/\.mdx?$/, '.mdx'));
    mkdirSync(path.dirname(intermediate), { recursive: true });
    writeFileSync(intermediate, toMdx(project, source, output, protocol.version));
    const target = path.join(project, output);
    execFileSync(renderer, [...prefix, 'render', intermediate, '-o', target], { cwd: project, stdio: 'inherit' });
    const html = readFileSync(target, 'utf8').replace('<html lang="en">', '<html lang="ja" class="wrap-break-word">');
    writeFileSync(target, html);
    console.log(output);
  }
}

if (process.argv[1] && pathToFileURL(path.resolve(process.argv[1])).href === import.meta.url) main();

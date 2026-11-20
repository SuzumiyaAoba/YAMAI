import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import test, { type TestContext } from 'node:test';
import { toMdx } from './render_docs.mts';

function project(t: TestContext) {
  const root = mkdtempSync(path.join(tmpdir(), 'yamai-docs-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  function write(name: string, value: string) {
    mkdirSync(path.dirname(path.join(root, name)), { recursive: true });
    writeFileSync(path.join(root, name), value);
  }
  function convert(name: string, body: string) {
    write(name, body);
    const output = name.replace(/README\.md$/, 'index.html').replace(/\.mdx?$/, '.html');
    return toMdx(root, name, output, '1.0-draft.1');
  }
  return { write, convert };
}

test('links in prose resolve from the output, and examples retain their source', t => {
  const { convert } = project(t);
  const link = '[artifact](../artifacts.md)';
  const mdx = convert('docs/input/source.md', ['# Title', link, '`' + link + '`', '```md', link, '```'].join('\n'));
  assert.ok(mdx.includes('[artifact](../artifacts.html)'));
  assert.ok(mdx.includes('`' + link + '`'));
  assert.ok(mdx.includes('```md\n' + link + '\n```'));
});
test('both index pages link to rendered paths and preserve fragment IDs', t => {
  const { convert } = project(t);
  assert.ok(convert('README.md', '# YAMAI\n[案内](docs/README.md#通信の流れ)').includes('(docs/index.html#通信の流れ)'));
  assert.ok(convert('docs/README.md', '# 案内\n[概要](../README.md)').includes('(../index.html)'));
});
test('the code review can be the only local guide', t => {
  const { write, convert } = project(t);
  assert.ok(!convert('docs/README.md', '# 案内').includes('codebase-review'));
  write('docs/codebase-review.mdx', '');
  assert.ok(convert('docs/README.md', '# 案内').includes('(codebase-review.html)'));
  assert.equal(convert('docs/codebase-review.mdx', '[計画](auth-implementation-plan.mdx)').trim(), '計画');
});
test('each optional plan and review is independent', t => {
  for (const plan of [false, true]) for (const review of [false, true]) {
    const { write, convert } = project(t);
    if (plan) write('docs/auth-implementation-plan.mdx', '# 計画');
    if (review) write('docs/spec-review.mdx', '# レビュー');
    const index = convert('docs/README.md', '# 案内');
    assert.equal(index.includes('(auth-implementation-plan.html)'), plan);
    assert.equal(index.includes('(spec-review.html)'), review);
    assert.equal(index.includes('## ローカルの参考資料'), plan || review);
    if (review) assert.equal(convert('docs/spec-review.mdx', '[計画](auth-implementation-plan.mdx#受入条件)').trim(),
      plan ? '[計画](auth-implementation-plan.html#受入条件)' : '計画');
  }
});
test('a bare matching delimiter closes a code fence', t => {
  const result = project(t).convert('a.md', '# Title\n```md\n```js\n{example}\n```\n{prose}');
  assert.ok(result.includes('```js\n{example}\n```'));
  assert.ok(result.includes('\\{prose\\}'));
});
test('single-line and empty Markdown have front matter', t => {
  const { convert } = project(t);
  assert.ok(convert('a.md', '# Title').includes('title: "Title"'));
  assert.ok(convert('a.md', '').includes('title: ""'));
});
test('tables scroll while fenced examples keep literal table markup', t => {
  const { convert } = project(t);
  const table = '| A | B |\n|---|---|\n| one | two |';
  const wrapped = '<Stack gap="none" className="overflow-x-auto">\n\n' + table + '\n\n</Stack>';
  for (const ext of ['md', 'mdx']) {
    const out = convert('source.' + ext, ['# Title', table, '', '```md', table, '```', '', table].join('\n'));
    assert.equal(out.split(wrapped).length - 1, 2);
    assert.ok(out.includes('```md\n' + table + '\n```'));
    assert.ok(out.endsWith('</Stack>\n\n'));
  }
});

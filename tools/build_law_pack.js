'use strict';
// 把 china-laws 的全量 Markdown 打成 huanr 资料包。
// 用法：node tools/build_law_pack.js <源目录> [输出目录]
//   源目录：china-laws 导出的 Markdown 目录（github.com/whthomas/china-laws）
// 输出：assets/law_pack/china_laws_meta.json + chunk_XX.bin.gz
// 格式：每个 chunk 内为 [4B 卡片数][2B 分类索引][4B UTF-8 正文长度][正文字节] ...
// 一个 Markdown 文件 = 一张卡，不按条文拆分。

const fs = require('fs');
const os = require('os');
const path = require('path');
const zlib = require('zlib');
const { pipeline } = require('stream/promises');

const ROOT = path.resolve(__dirname, '..');
const DEFAULT_OUT = path.join(ROOT, 'assets', 'law_pack');
const CHUNK_SIZE = 2000;

function walk(dir, out) {
  for (const ent of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, ent.name);
    if (ent.isDirectory()) walk(p, out);
    else if (ent.isFile() && ent.name.toLowerCase().endsWith('.md')) out.push(p);
  }
  return out;
}

function parseFrontmatter(text) {
  if (!text.startsWith('---')) return { meta: {}, body: text };
  const lines = text.split(/\r?\n/);
  if (lines[0].trim() !== '---') return { meta: {}, body: text };
  let end = -1;
  for (let i = 1; i < lines.length; i++) {
    if (lines[i].trim() === '---') { end = i; break; }
  }
  if (end < 0) return { meta: {}, body: text };
  const meta = {};
  for (let i = 1; i < end; i++) {
    const m = /^([A-Za-z_][\w-]*):\s*(.*)$/.exec(lines[i]);
    if (!m) continue;
    let value = m[2].trim();
    if (value.length >= 2 &&
        ((value.startsWith('"') && value.endsWith('"')) ||
         (value.startsWith("'") && value.endsWith("'")))) {
      value = value.slice(1, -1);
    }
    meta[m[1]] = value;
  }
  return { meta, body: lines.slice(end + 1).join('\n') };
}

function cleanBody(body, meta, fallbackTitle) {
  let text = body.replace(/^\uFEFF/, '').trim();
  if (!text) return '';
  if (!text.startsWith('# ')) {
    const title = (meta.title || fallbackTitle || '未命名').replace(/\s+/g, ' ').trim();
    text = `# ${title}\n\n${text}`;
  }
  return text;
}

async function main() {
  if (!process.argv[2]) {
    console.error('用法：node tools/build_law_pack.js <源目录> [输出目录]');
    console.error('源目录：china-laws 导出的 Markdown 目录（github.com/whthomas/china-laws）');
    process.exit(1);
  }
  const src = path.resolve(process.argv[2]);
  const outDir = path.resolve(process.argv[3] || DEFAULT_OUT);
  await fs.promises.mkdir(outDir, { recursive: true });

  const files = walk(src, []).sort();
  // 先收集分类，保证索引稳定
  const categories = new Set();
  for (const file of files) {
    const rel = path.relative(src, file).replace(/\\/g, '/');
    const folder = rel.split('/')[0] || '未分类';
    const text = fs.readFileSync(file, 'utf8');
    const parsed = parseFrontmatter(text);
    const category = (parsed.meta.type && parsed.meta.type.trim()) || folder || '未分类';
    categories.add(category);
  }
  const catList = [...categories].sort();
  const catIndex = new Map(catList.map((c, i) => [c, i]));

  let written = 0;
  let skipped = 0;
  let rawBytes = 0;
  // 中间文件放系统临时目录，用完即删，不落在仓库里。
  const tmpDir = path.join(os.tmpdir(), 'huanr-law-pack');
  await fs.promises.mkdir(tmpDir, { recursive: true });

  for (let start = 0; start < files.length; start += CHUNK_SIZE) {
    const slice = files.slice(start, start + CHUNK_SIZE);
    const tmp = path.join(tmpDir, `chunk_${String(start / CHUNK_SIZE).padStart(2, '0')}.bin`);
    const ws = fs.createWriteStream(tmp);
    const countBuf = Buffer.alloc(4);
    countBuf.writeUInt32LE(slice.length, 0);
    ws.write(countBuf);
    for (const file of slice) {
      const text = fs.readFileSync(file, 'utf8');
      const parsed = parseFrontmatter(text);
      const body = cleanBody(parsed.body, parsed.meta, path.basename(file, '.md'));
      if (!body) { skipped++; continue; }
      const rel = path.relative(src, file).replace(/\\/g, '/');
      const folder = rel.split('/')[0] || '未分类';
      const category = (parsed.meta.type && parsed.meta.type.trim()) || folder || '未分类';
      const content = Buffer.from(body, 'utf8');
      const head = Buffer.alloc(6);
      head.writeUInt16LE(catIndex.get(category), 0);
      head.writeUInt32LE(content.length, 2);
      ws.write(head);
      ws.write(content);
      rawBytes += content.length;
      written++;
    }
    ws.end();
    await new Promise((resolve, reject) => {
      ws.on('finish', resolve);
      ws.on('error', reject);
    });
    const index = String(start / CHUNK_SIZE).padStart(2, '0');
    const gz = path.join(outDir, `chunk_${index}.bin.gz`);
    await pipeline(fs.createReadStream(tmp), zlib.createGzip({ level: 9 }), fs.createWriteStream(gz));
    await fs.promises.unlink(tmp);
    const size = fs.statSync(gz).size;
    console.log(`chunk_${index}: ${slice.length} files, ${(size / 1048576).toFixed(1)} MB gz`);
  }
  await fs.promises.rmdir(tmpDir).catch(() => {});

  const chunkCount = Math.ceil(files.length / CHUNK_SIZE);
  const meta = {
    id: 'china_laws',
    name: '中国法律法规（全量）',
    description: '国家法律法规数据库全量 Markdown，一个文件一张卡（不拆条文），按官方分类标记。共 ' +
      written.toLocaleString('zh-CN') + ' 条。',
    tag: '法律法规',
    source: 'github.com/whthomas/china-laws（国家法律法规数据库）',
    license: '国家法律法规数据库公开数据',
    count: written,
    chunkCount,
    chunkSize: CHUNK_SIZE,
    categories: catList,
    lazy: true,
  };
  await fs.promises.writeFile(
    path.join(outDir, 'china_laws_meta.json'),
    JSON.stringify(meta, null, 2),
    'utf8',
  );
  console.log(`TOTAL files=${files.length} cards=${written} skipped=${skipped} raw=${(rawBytes / 1048576).toFixed(1)} MB categories=${catList.length} chunks=${chunkCount}`);
}

main().catch(err => { console.error(err); process.exit(1); });

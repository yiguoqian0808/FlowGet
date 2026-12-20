const fs = require('node:fs');
const path = require('node:path');
const { parseArgs } = require('node:util');

function main() {
  const { values } = parseArgs({
    options: {
      code: { type: 'string' },
      name: { type: 'string' },
      url: { type: 'string' },
      notes: { type: 'string' },
      force: { type: 'boolean', default: false }
    }
  });
  const file = path.resolve(__dirname, '../docs/version.json');
  const previous = JSON.parse(fs.readFileSync(file, 'utf8'));
  const code = Number(values.code);
  if (!/^\d+$/.test(values.code ?? '') || !Number.isSafeInteger(code) || code <= previous.versionCode) {
    throw new Error('新版本号必须是大于当前清单版本号的整数。');
  }
  const url = new URL(values.url);
  if (url.protocol !== 'https:' || url.username || url.password || !values.name?.trim()) {
    throw new Error('请输入版本名与有效的 HTTPS 更新页。');
  }
  const minimum = previous.forceUpdate === true ? previous.versionCode : (previous.minSupportedVersionCode ?? 0);
  if (!Number.isSafeInteger(minimum) || minimum < 0 || minimum > previous.versionCode) {
    throw new Error('前一份清单的最低可用版本号无效。');
  }
  const manifest = {
    versionCode: code,
    versionName: values.name.trim(),
    forceUpdate: values.force,
    minSupportedVersionCode: values.force ? code : minimum,
    downloadUrl: url.href,
    notes: values.notes ?? ''
  };
  process.stdout.write(JSON.stringify(manifest, null, 2) + '\n');
}

try {
  main();
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}

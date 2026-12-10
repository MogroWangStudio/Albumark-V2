#!/usr/bin/env node
/**
 * 版本号单一读取口 + 同步校验。
 *
 * 版本号在仓库里出现 4 处，必须始终一致：
 *   pubspec.yaml            version: X.Y.Z+BUILD   （唯一权威来源，构建产物版本取自这里）
 *   lib/core/version.dart   const kVersion = 'X.Y.Z'
 *   rust/Cargo.toml         version = "X.Y.Z"
 *   rust/Cargo.lock         albumark_core 的 version 行
 *
 * 用法：
 *   node scripts/version.mjs --get            # 输出 X.Y.Z
 *   node scripts/version.mjs --get-build      # 输出 BUILD（Android versionCode）
 *   node scripts/version.mjs --check          # 校验 4 处一致，不一致则退出码 1
 */
import { readFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')

function read(rel) {
  return readFileSync(resolve(ROOT, rel), 'utf8')
}

/** pubspec 的 version 行：X.Y.Z 之后的 +N 是构建号（Android versionCode） */
function pubspecVersion() {
  const m = read('pubspec.yaml').match(/^version:\s*([0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?)(?:\+(\d+))?\s*$/m)
  if (!m) throw new Error('pubspec.yaml 里读不到合法的 version 行')
  return { version: m[1], build: m[2] ?? '1' }
}

function dartVersion() {
  const m = read('lib/core/version.dart').match(/const\s+kVersion\s*=\s*'([^']+)'/)
  return m ? m[1] : null
}

function cargoVersion() {
  const m = read('rust/Cargo.toml').match(/^version\s*=\s*"([^"]+)"/m)
  return m ? m[1] : null
}

function cargoLockVersion() {
  const text = read('rust/Cargo.lock')
  // 只认 albumark_core 那一段，避免匹配到依赖的版本号
  const m = text.match(/name\s*=\s*"albumark_core"[\s\S]{0,200}?version\s*=\s*"([^"]+)"/)
  return m ? m[1] : null
}

const args = process.argv.slice(2)
const { version, build } = pubspecVersion()

if (args.includes('--get')) {
  process.stdout.write(`${version}\n`)
} else if (args.includes('--get-build')) {
  process.stdout.write(`${build}\n`)
} else if (args.includes('--check')) {
  const found = {
    'pubspec.yaml': version,
    'lib/core/version.dart': dartVersion(),
    'rust/Cargo.toml': cargoVersion(),
    'rust/Cargo.lock': cargoLockVersion(),
  }
  const bad = Object.entries(found).filter(([, v]) => v !== version)
  for (const [file, v] of Object.entries(found)) {
    process.stdout.write(`${v === version ? '✓' : '✗'} ${file}: ${v ?? '（读不到）'}\n`)
  }
  if (bad.length) {
    process.stderr.write(`\n版本号不一致，权威值是 pubspec.yaml 的 ${version}\n`)
    process.exit(1)
  }
  process.stdout.write(`\n版本号一致：${version}（build ${build}）\n`)
} else {
  process.stderr.write('用法：node scripts/version.mjs [--get | --get-build | --check]\n')
  process.exit(2)
}

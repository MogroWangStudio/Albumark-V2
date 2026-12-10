#!/usr/bin/env node
// 从 Albumark V1 的 i18n 词条生成 Dart 词表。
//
// V1 的词条以「中文原文」为键、扁平 Record<string, string> 为值，简体中文
// 不需要词表（键即译文）。这里按域读入 V1 的 messages/<locale>/<域>.ts，
// 合并后写成 lib/core/i18n/messages/<locale>.dart（文件名按 Dart 惯例转
// snake_case，标识符仍按语言标签转 CamelCase）。
//
// 用法：node scripts/i18n-import.mjs [V1 仓库路径]
// 词条是纯数据（对象字面量），用 new Function 求值即可，不需要 TS 工具链。

import { readFileSync, readdirSync, writeFileSync, mkdirSync } from 'node:fs'
import { join, resolve } from 'node:path'

const v1 = resolve(process.argv[2] ?? '../Albumark')
const outDir = resolve('lib/core/i18n/messages')
const messagesDir = join(v1, 'src/i18n/messages')

/** 对象字面量 → 普通对象：取第一个 `{` 到最后一个 `}` 之间的文本求值 */
function readDict(file) {
  const text = readFileSync(file, 'utf8')
  const start = text.indexOf('{')
  const end = text.lastIndexOf('}')
  if (start < 0 || end < 0) throw new Error(`没找到词条对象：${file}`)
  // eslint-disable-next-line no-new-func
  return new Function(`return ${text.slice(start, end + 1)}`)()
}

function dartString(value) {
  const escaped = value
    .replace(/\\/g, '\\\\')
    .replace(/'/g, "\\'")
    .replace(/\$/g, '\\$')
    .replace(/\n/g, '\\n')
    .replace(/\r/g, '\\r')
  return `'${escaped}'`
}

const locales = readdirSync(messagesDir).filter((name) => !name.startsWith('.'))
mkdirSync(outDir, { recursive: true })

const totals = []
for (const locale of locales) {
  const dir = join(messagesDir, locale)
  const domains = readdirSync(dir)
    .filter((f) => f.endsWith('.ts') && f !== 'index.ts')
    .sort()
  const merged = {}
  for (const domain of domains) {
    Object.assign(merged, readDict(join(dir, domain)))
  }
  const ident = locale
    .split(/[^A-Za-z0-9]+/)
    .filter(Boolean)
    .map((part) => part[0].toUpperCase() + part.slice(1))
    .join('')
  const lines = Object.keys(merged)
    .sort()
    .map((key) => `  ${dartString(key)}: ${dartString(merged[key])},`)
  const body = [
    '// 由 scripts/i18n-import.mjs 从 Albumark V1 生成，勿手改。',
    `// ${locale} 词条：键为中文原文，简体中文（zh-CN）不需要词表。`,
    '',
    `const Map<String, String> kMessages${ident} = <String, String>{`,
    ...lines,
    '};',
    '',
  ].join('\n')
  const fileName = locale.replace(/[^A-Za-z0-9]+/g, '_').toLowerCase()
  writeFileSync(join(outDir, `${fileName}.dart`), body)
  totals.push(`${locale}: ${Object.keys(merged).length}`)
}

console.log(totals.join('\n'))

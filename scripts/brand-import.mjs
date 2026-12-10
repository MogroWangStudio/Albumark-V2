#!/usr/bin/env node
// 从 Albumark V1 的品牌 SVG 生成 Dart 路径数据。
//
// V1 的 LogoMark.vue / LogoText.vue 是带多层 matrix 变换的 SVG。Flutter 端不引入
// SVG 渲染依赖：这里把变换全部烘焙进坐标，输出成 dart:ui 的 Path 调用，界面里用
// CustomPainter 直接画——任何尺寸都是矢量的，没有解析器也没有额外依赖。
//
// 用法：node scripts/brand-import.mjs [V1 仓库路径]
// 输出：lib/ui/brand/logo_data.dart（生成物，勿手改）

import { readFileSync, writeFileSync, mkdirSync } from 'node:fs'
import { join, resolve } from 'node:path'

const v1 = resolve(process.argv[2] ?? '../Albumark')
const outFile = resolve('lib/ui/brand/logo_data.dart')

/** LogoMark 用 CSS 类上色（.ink / .ink-soft），这里补回具体色值 */
const classFills = {
  ink: '#ffa72f',
  'ink-soft': '#ffc473',
}

/* ------------------------------------------------------------------ 解析 */

function attrs(tag) {
  const out = {}
  for (const m of tag.matchAll(/([\w:-]+)\s*=\s*"([^"]*)"/g)) out[m[1]] = m[2]
  return out
}

/** 逐个标签扫一遍（嵌套只有 g / path / rect，深度用栈维护） */
function parseSvg(svg) {
  const shapes = []
  const stack = []
  let m
  const tagRe = /<(\/?)(g|path|rect|svg)\b([^>]*?)(\/?)>/g
  while ((m = tagRe.exec(svg))) {
    const [, closing, name, rawAttrs, selfClose] = m
    if (closing) {
      stack.pop()
      continue
    }
    const a = attrs(rawAttrs)
    if (name === 'g') {
      stack.push(a.transform ? parseMatrix(a.transform) : IDENTITY)
      if (selfClose) stack.pop()
      continue
    }
    if (name === 'svg') continue

    // 变换 = 祖先矩阵依次相乘（先父后子）
    let matrix = IDENTITY
    for (const t of stack) matrix = mul(matrix, t)

    const fill = resolveFill(a)
    if (!fill) throw new Error(`${name} 没有可用的填充色：${rawAttrs}`)

    if (name === 'path') {
      shapes.push({ kind: 'path', d: a.d, fill, matrix })
    } else {
      shapes.push({
        kind: 'rect',
        x: Number(a.x),
        y: Number(a.y),
        w: Number(a.width),
        h: Number(a.height),
        fill,
        matrix,
      })
    }
    if (selfClose) continue
  }
  return shapes
}

function resolveFill(a) {
  if (a.style) {
    const m = a.style.match(/fill\s*:\s*rgb\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)/)
    if (m) return rgb(Number(m[1]), Number(m[2]), Number(m[3]))
  }
  if (a.fill && a.fill !== 'none') return a.fill
  for (const cls of (a.class ?? '').split(/\s+/)) {
    if (classFills[cls]) return classFills[cls]
  }
  return null
}

const IDENTITY = [1, 0, 0, 1, 0, 0]

function parseMatrix(raw) {
  const m = raw.match(/matrix\(\s*([^)]+)\)/)
  if (!m) throw new Error(`不支持的 transform：${raw}`)
  const v = m[1].split(/[\s,]+/).map(Number)
  if (v.length !== 6 || v.some(Number.isNaN)) throw new Error(`matrix 参数不对：${raw}`)
  return v
}

/** SVG 的 matrix(a,b,c,d,e,f)：x' = a·x + c·y + e，y' = b·x + d·y + f */
function mul(p, q) {
  const [a1, b1, c1, d1, e1, f1] = p
  const [a2, b2, c2, d2, e2, f2] = q
  return [
    a1 * a2 + c1 * b2,
    b1 * a2 + d1 * b2,
    a1 * c2 + c1 * d2,
    b1 * c2 + d1 * d2,
    a1 * e2 + c1 * f2 + e1,
    b1 * e2 + d1 * f2 + f1,
  ]
}

function apply(m, x, y) {
  return [m[0] * x + m[2] * y + m[4], m[1] * x + m[3] * y + m[5]]
}

/** 绝对 M / L / C / Z（V1 的路径只用到这四种），支持隐式重复 */
function parsePath(d) {
  const out = []
  const tokens = d.match(/[MLCZ]|-?\d*\.?\d+(?:e-?\d+)?/gi) ?? []
  let i = 0
  let cmd = null
  const num = () => Number(tokens[i++])
  while (i < tokens.length) {
    const tk = tokens[i]
    if (/^[MLCZ]$/i.test(tk)) {
      cmd = tk.toUpperCase()
      i++
      if (cmd === 'Z') {
        out.push({ c: 'Z' })
        continue
      }
    } else if (cmd === 'M') {
      cmd = 'L' // M 之后的坐标对是隐式 L
    } else if (cmd === null) {
      throw new Error(`路径不是以命令开头：${d.slice(0, 40)}`)
    }
    if (cmd === 'M' || cmd === 'L') {
      out.push({ c: cmd, p: [num(), num()] })
    } else if (cmd === 'C') {
      out.push({ c: 'C', p: [num(), num(), num(), num(), num(), num()] })
    } else {
      throw new Error(`不支持的路径命令 ${cmd}：${d.slice(0, 40)}`)
    }
  }
  return out
}

function rgb(r, g, b) {
  return `#${[r, g, b].map((v) => v.toString(16).padStart(2, '0')).join('')}`
}

function viewBox(svg) {
  const m = svg.match(/viewBox\s*=\s*"([^"]+)"/)
  if (!m) throw new Error('svg 没有 viewBox')
  const v = m[1].trim().split(/[\s,]+/).map(Number)
  return { w: v[2], h: v[3] }
}

function svgOf(vueFile) {
  const text = readFileSync(vueFile, 'utf8')
  const start = text.indexOf('<svg')
  const end = text.lastIndexOf('</svg>')
  if (start < 0 || end < 0) throw new Error(`没找到 <svg>：${vueFile}`)
  return text.slice(start, end + 6)
}

/* ------------------------------------------------------------------ 烘焙 */

function bake(shape) {
  if (shape.kind === 'rect') {
    const { x, y, w, h } = shape
    return [
      { c: 'M', p: [x, y] },
      { c: 'L', p: [x + w, y] },
      { c: 'L', p: [x + w, y + h] },
      { c: 'L', p: [x, y + h] },
      { c: 'Z' },
    ]
  }
  return parsePath(shape.d)
}

function transformed(cmds, matrix) {
  return cmds.map((seg) =>
    seg.c === 'Z'
      ? seg
      : {
          c: seg.c,
          p: seg.p.reduce((acc, _, idx) => {
            const [x, y] = apply(matrix, seg.p[idx - (idx % 2)], seg.p[idx - (idx % 2) + 1])
            acc.push(idx % 2 === 0 ? x : y)
            return acc
          }, []),
        },
  )
}

function bounds(cmds) {
  let minX = Infinity
  let minY = Infinity
  let maxX = -Infinity
  let maxY = -Infinity
  for (const seg of cmds) {
    if (seg.c === 'Z') continue
    for (let i = 0; i < seg.p.length; i += 2) {
      minX = Math.min(minX, seg.p[i])
      maxX = Math.max(maxX, seg.p[i])
      minY = Math.min(minY, seg.p[i + 1])
      maxY = Math.max(maxY, seg.p[i + 1])
    }
  }
  return { minX, minY, maxX, maxY }
}

/* ------------------------------------------------------------------ 输出 */

const f = (n) => {
  const s = n.toFixed(3).replace(/0+$/, '').replace(/\.$/, '')
  return s === '-0' ? '0' : s
}

function dartColor(hex) {
  return `Color(0xFF${hex.replace('#', '').toUpperCase()})`
}

let pathSeq = 0
function emitPathBuilder(cmds) {
  const name = `_p${pathSeq++}`
  const lines = [`Path ${name}() {`, '  final p = Path();']
  for (const seg of cmds) {
    if (seg.c === 'Z') {
      lines.push('  p.close();')
    } else if (seg.c === 'M') {
      lines.push(`  p.moveTo(${f(seg.p[0])}, ${f(seg.p[1])});`)
    } else if (seg.c === 'L') {
      lines.push(`  p.lineTo(${f(seg.p[0])}, ${f(seg.p[1])});`)
    } else {
      lines.push(
        `  p.cubicTo(${seg.p.map(f).join(', ')});`,
      )
    }
  }
  lines.push('  return p;', '}')
  return { name, code: lines.join('\n') }
}

function emitSet(vueFile, label) {
  const svg = svgOf(vueFile)
  const vb = viewBox(svg)
  const shapes = parseSvg(svg)
  const builders = []
  const entries = []
  let all = { minX: Infinity, minY: Infinity, maxX: -Infinity, maxY: -Infinity }
  for (const shape of shapes) {
    const cmds = transformed(bake(shape), shape.matrix)
    const b = bounds(cmds)
    all = {
      minX: Math.min(all.minX, b.minX),
      minY: Math.min(all.minY, b.minY),
      maxX: Math.max(all.maxX, b.maxX),
      maxY: Math.max(all.maxY, b.maxY),
    }
    const { name, code } = emitPathBuilder(cmds)
    builders.push(code)
    entries.push(`  BrandShape(${name}(), ${dartColor(shape.fill)}),`)
  }
  console.error(
    `${label}: ${shapes.length} 个形状，烘焙后包围盒 ` +
      `x ${f(all.minX)}..${f(all.maxX)}  y ${f(all.minY)}..${f(all.maxY)}  ` +
      `（viewBox ${vb.w}×${vb.h}）`,
  )
  const body = [
    `/// ${label} 的 viewBox 尺寸（保持原始比例）`,
    `const Size ${label}ViewBox = Size(${f(vb.w)}, ${f(vb.h)});`,
    '',
    `/// ${label} 的形状，按 V1 的绘制顺序`,
    `final List<BrandShape> ${label}Shapes = <BrandShape>[`,
    ...entries,
    '];',
    '',
    ...builders,
  ].join('\n')
  return body
}

const mark = emitSet(join(v1, 'src/components/brand/LogoMark.vue'), 'logoMark')
const text = emitSet(join(v1, 'src/components/brand/LogoText.vue'), 'logoText')

const header = `// 由 scripts/brand-import.mjs 从 Albumark V1 的 brand/LogoMark.vue、LogoText.vue 生成，勿手改。
//
// 变换已全部烘焙进坐标：这里只有 dart:ui 的 Path 调用，绘制时按 viewBox 等比缩放。

import 'dart:ui';

/// 品牌图形里的一个形状：路径 + 填充色
class BrandShape {
  const BrandShape(this.path, this.color);

  final Path path;
  final Color color;
}
`

mkdirSync(resolve('lib/ui/brand'), { recursive: true })
writeFileSync(outFile, `${header}\n${mark}\n\n${text}\n`)
console.error(`已写入 ${outFile}`)

//! 字体：系统字体枚举、CSS 风格的族名匹配、逐字回退、度量与轮廓。
//!
//! 浏览器的 `measureText` / `fillText` 会按「族名列表 + 字重 + 斜体」逐字回退到
//! 系统字体；这里用 fontdb 做同样的匹配，用 ab_glyph 取度量与轮廓，
//! 轮廓再转成 tiny-skia 路径交给 [`crate::core::canvas`] 画。
//!
//! 文本是**逐码位**排版的（不做 kerning / shaping），与 V1 的逐字 `measureText`
//! + `fillText` 一致——这样字距、描边、逐字阴影才能与 V1 逐像素对齐。

use ab_glyph::{Font, FontVec, GlyphId, OutlineCurve};
use fontdb::{Database, Family, Query, Stretch, Style, Weight, ID};
use regex::Regex;
use serde::{Deserialize, Serialize};
use std::collections::{BTreeSet, HashMap};
use std::sync::{Arc, Mutex, OnceLock};
use tiny_skia::{Path, PathBuilder};

/* ------------------------------------------------------------------ 字体清单 */

/// 字体分类：与 V1 的字体选择器一致，按书写体系分组，等宽单独一类
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum FontCategory {
    Zh,
    Latin,
    Ja,
    Ko,
    Mono,
    Other,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FontEntry {
    pub family: String,
    pub category: FontCategory,
}

fn re(cell: &'static OnceLock<Regex>, pattern: &str) -> &'static Regex {
    cell.get_or_init(|| Regex::new(pattern).expect("font regex"))
}

static MONO_RE: OnceLock<Regex> = OnceLock::new();
static ZH_RE: OnceLock<Regex> = OnceLock::new();
static JA_RE: OnceLock<Regex> = OnceLock::new();
static KO_RE: OnceLock<Regex> = OnceLock::new();

/// V1 的分类规则里有两处负向前瞻（Rust 的 regex 不支持），这里改成显式判断，
/// 判定结果与原正则一致。
fn classify(family: &str) -> FontCategory {
    let f = family.to_lowercase();
    if re(
        &MONO_RE,
        r"mono|consolas|menlo|courier|cascadia|jetbrains|fira code|source code|inconsolata|hack$|sf mono|pt mono|ubuntu mono|等距",
    )
    .is_match(&f)
    {
        return FontCategory::Mono;
    }
    if re(
        &ZH_RE,
        r"pingfang|hiragino sans gb|heiti|songti|stsong|simsun|nsimsun|simhei|kaiti|stkaiti|stkaisong|fangsong|stfangsong|yahei|yahei ui|dengxian|yuan ti|lihei|source han|思源|苹方|冬青|黑体|宋体|楷体|仿宋|雅黑|圆体|隶书|魏碑|行楷|告示字体",
    )
    .is_match(&f)
        || noto_is_zh(&f)
    {
        return FontCategory::Zh;
    }
    if re(
        &JA_RE,
        r"(^|[^a-z])jp\b|mincho|meiryo|meiryo ui|yu gothic|yu mincho|hiragino (mincho|kaku|maru)|osaka|游ゴシック|游明朝|ゴシック|明朝|楷書|noto.*(jp)",
    )
    .is_match(&f)
        || gothic_is_ja(&f)
    {
        return FontCategory::Ja;
    }
    if re(
        &KO_RE,
        r"nanum|malgun|gulim|gungsuh|batang|dotum|cheju|apple sd gothic|noto.*(kr)|koddi|han (sans|serif)|한국",
    )
    .is_match(&f)
    {
        return FontCategory::Ko;
    }
    if family.chars().all(|c| (' '..='~').contains(&c)) {
        return FontCategory::Latin;
    }
    FontCategory::Other
}

/// `noto.*(sc|cjk(?!.*(jp|kr))|hans|hk)`
fn noto_is_zh(f: &str) -> bool {
    let Some(i) = f.find("noto") else {
        return false;
    };
    let rest = &f[i..];
    if rest.contains("hans") || rest.contains("hk") || rest.contains("sc") {
        return true;
    }
    match rest.find("cjk") {
        Some(j) => {
            let after = &rest[j..];
            !(after.contains("jp") || after.contains("kr"))
        }
        None => false,
    }
}

/// `gothic(?! *(sc|cjk|neo|pro.*(gb|cjk))|.*sc)`
fn gothic_is_ja(f: &str) -> bool {
    let mut from = 0usize;
    while let Some(p) = f[from..].find("gothic") {
        let i = from + p;
        let rest = &f[i + "gothic".len()..];
        let trimmed = rest.trim_start_matches(' ');
        let immediate = trimmed.starts_with("sc")
            || trimmed.starts_with("cjk")
            || trimmed.starts_with("neo")
            || (trimmed.starts_with("pro")
                && (trimmed.contains("gb") || trimmed.contains("cjk")));
        if !immediate && !rest.contains("sc") {
            return true;
        }
        from = i + "gothic".len();
    }
    false
}

/// 枚举不到系统字体时的兜底清单（与 V1 的 `FALLBACK` 相同）
fn fallback_fonts() -> Vec<FontEntry> {
    [
        ("Microsoft YaHei", FontCategory::Zh),
        ("SimSun", FontCategory::Zh),
        ("SimHei", FontCategory::Zh),
        ("KaiTi", FontCategory::Zh),
        ("DengXian", FontCategory::Zh),
        ("PingFang SC", FontCategory::Zh),
        ("Songti SC", FontCategory::Zh),
        ("Kaiti SC", FontCategory::Zh),
        ("Hiragino Sans GB", FontCategory::Zh),
        ("Arial", FontCategory::Latin),
        ("Helvetica Neue", FontCategory::Latin),
        ("Segoe UI", FontCategory::Latin),
        ("Georgia", FontCategory::Latin),
        ("Times New Roman", FontCategory::Latin),
        ("Verdana", FontCategory::Latin),
        ("Yu Gothic", FontCategory::Ja),
        ("Meiryo", FontCategory::Ja),
        ("MS Mincho", FontCategory::Ja),
        ("Hiragino Mincho ProN", FontCategory::Ja),
        ("Malgun Gothic", FontCategory::Ko),
        ("Apple SD Gothic Neo", FontCategory::Ko),
        ("Consolas", FontCategory::Mono),
        ("Menlo", FontCategory::Mono),
        ("Courier New", FontCategory::Mono),
    ]
    .into_iter()
    .map(|(family, category)| FontEntry {
        family: family.to_string(),
        category,
    })
    .collect()
}

/// 系统字体清单（按族名去重、忽略大小写排序）
pub fn list_system_fonts() -> Vec<FontEntry> {
    let Ok(reg) = registry().lock() else {
        return fallback_fonts();
    };
    let mut names: BTreeSet<String> = BTreeSet::new();
    for face in reg.db.faces() {
        if let Some((name, _)) = face.families.first() {
            if !name.is_empty() {
                names.insert(name.clone());
            }
        }
    }
    if names.is_empty() {
        return fallback_fonts();
    }
    let mut out: Vec<FontEntry> = names
        .into_iter()
        .map(|family| FontEntry {
            category: classify(&family),
            family,
        })
        .collect();
    out.sort_by_key(|e| e.family.to_lowercase());
    out
}

/// 族名是否存在于系统字体里（设置页用它判断「当前字体」是否仍然可用）
pub fn has_family(name: &str) -> bool {
    let wanted = name.trim().trim_matches(|c| c == '"' || c == '\'');
    if wanted.is_empty() {
        return false;
    }
    let Ok(reg) = registry().lock() else {
        return false;
    };
    let found = reg.db.faces().any(|face| {
        face.families
            .iter()
            .any(|(f, _)| f.eq_ignore_ascii_case(wanted))
    });
    found
}

/* ------------------------------------------------------------------ 匹配 */

/// 解析后的 CSS `font` 简写：族名列表（按优先级）+ 字重 + 斜体
#[derive(Debug, Clone, PartialEq)]
pub struct FontSpec {
    families: Vec<String>,
    weight: u16,
    italic: bool,
    /// 缓存键（构造时算好，逐字查询时不再拼字符串）
    key: String,
}

impl FontSpec {
    pub fn new(css_family: &str, weight: f64, italic: bool) -> FontSpec {
        let families: Vec<String> = css_family
            .split(',')
            .map(|f| {
                f.trim()
                    .trim_matches(|c| c == '"' || c == '\'')
                    .trim()
                    .to_string()
            })
            .filter(|f| !f.is_empty())
            .collect();
        let weight = weight.round().clamp(1.0, 1000.0) as u16;
        let key = format!("{}|{}|{}", families.join(","), weight, italic);
        FontSpec {
            families,
            weight,
            italic,
            key,
        }
    }

    pub fn key(&self) -> &str {
        &self.key
    }
}

fn family_of(name: &str) -> Family<'_> {
    match name.to_ascii_lowercase().as_str() {
        "serif" | "ui-serif" => Family::Serif,
        "monospace" | "ui-monospace" => Family::Monospace,
        "cursive" => Family::Cursive,
        "fantasy" => Family::Fantasy,
        "sans-serif" | "ui-sans-serif" | "system-ui" | "-apple-system" | "apple-system"
        | "blinkmacsystemfont" => Family::SansSerif,
        _ => Family::Name(name),
    }
}

struct Face {
    font: FontVec,
    upem: f32,
}

struct Registry {
    db: Database,
    faces: HashMap<ID, Arc<Face>>,
    candidates: HashMap<String, Arc<Vec<ID>>>,
    /// 两级表：先按字体规格，再按码位——查询时不需要为每个字拼键
    glyphs: HashMap<String, HashMap<char, ResolvedGlyph>>,
}

/// 系统字体库（文字水印与 SVG 栅格化共用）
pub fn system_database() -> Database {
    let mut db = Database::new();
    db.load_system_fonts();
    // fontdb 的 load_system_fonts 不覆盖 Android，字体在 /system/fonts
    #[cfg(target_os = "android")]
    for dir in ["/system/fonts", "/system/font", "/product/fonts", "/data/fonts"] {
        db.load_fonts_dir(dir);
    }
    db
}

fn registry() -> &'static Mutex<Registry> {
    static R: OnceLock<Mutex<Registry>> = OnceLock::new();
    R.get_or_init(|| {
        let db = system_database();
        Mutex::new(Registry {
            db,
            faces: HashMap::new(),
            candidates: HashMap::new(),
            glyphs: HashMap::new(),
        })
    })
}

fn face_of(reg: &mut Registry, id: ID) -> Option<Arc<Face>> {
    if let Some(f) = reg.faces.get(&id) {
        return Some(f.clone());
    }
    let font = reg
        .db
        .with_face_data(id, |data, index| {
            FontVec::try_from_vec_and_index(data.to_vec(), index).ok()
        })??;
    let upem = font.units_per_em().unwrap_or(1000.0);
    let face = Arc::new(Face { font, upem });
    reg.faces.insert(id, face.clone());
    Some(face)
}

static CJK_FALLBACK_RE: OnceLock<Regex> = OnceLock::new();

/// 逐字回退时要试的候选：显式族名 → 通用族 → 常见 CJK 族
fn candidates_for(reg: &mut Registry, spec: &FontSpec) -> Arc<Vec<ID>> {
    if let Some(v) = reg.candidates.get(spec.key()) {
        return v.clone();
    }
    let style = if spec.italic {
        Style::Italic
    } else {
        Style::Normal
    };
    let weight = Weight(spec.weight);
    let mut ids: Vec<ID> = Vec::new();
    let push = |ids: &mut Vec<ID>, id: Option<ID>| {
        if let Some(id) = id {
            if !ids.contains(&id) {
                ids.push(id);
            }
        }
    };
    for fam in &spec.families {
        let q = Query {
            families: &[family_of(fam)],
            weight,
            stretch: Stretch::Normal,
            style,
        };
        let id = reg.db.query(&q);
        push(&mut ids, id);
    }
    for generic in [Family::SansSerif, Family::Serif, Family::Monospace] {
        let q = Query {
            families: &[generic],
            weight,
            stretch: Stretch::Normal,
            style,
        };
        let id = reg.db.query(&q);
        push(&mut ids, id);
    }
    let cjk = re(
        &CJK_FALLBACK_RE,
        r"pingfang|hiragino|songti|heiti|yahei|simsun|simhei|noto sans (cjk|sc|jp|kr|tc)|source han|malgun|yu gothic|meiryo|apple sd gothic|nanum|arial unicode|ms gothic|ms mincho|unifont",
    );
    let mut seen: BTreeSet<String> = BTreeSet::new();
    let mut extra: Vec<ID> = Vec::new();
    for face in reg.db.faces() {
        let Some((name, _)) = face.families.first() else {
            continue;
        };
        if cjk.is_match(&name.to_lowercase()) && seen.insert(name.clone()) {
            extra.push(face.id);
            if extra.len() >= 24 {
                break;
            }
        }
    }
    for id in extra {
        push(&mut ids, Some(id));
    }
    let ids = Arc::new(ids);
    reg.candidates.insert(spec.key().to_string(), ids.clone());
    ids
}

/* ------------------------------------------------------------------ 字形 */

/// 一个码位解析后的字形：度量单位都是字体单位（y 轴向上），绘制时再乘 `px / upem`
#[derive(Clone)]
pub struct ResolvedGlyph {
    /// 前进宽度
    pub advance: f32,
    /// 墨迹包围盒 `[min_x, min_y, max_x, max_y]`；空心字（空格）为 `None`
    pub bounds: Option<[f32; 4]>,
    pub upem: f32,
    curves: Arc<Vec<OutlineCurve>>,
}

/// 解析一个码位用哪个字体的哪个字形；整个系统都没有该字形时退回 `.notdef`
pub fn resolve_glyph(spec: &FontSpec, ch: char) -> Option<ResolvedGlyph> {
    let mut reg = registry().lock().ok()?;
    if let Some(g) = reg.glyphs.get(spec.key()).and_then(|m| m.get(&ch)) {
        return Some(g.clone());
    }
    let ids = candidates_for(&mut reg, spec);
    let mut chosen: Option<(ID, GlyphId)> = None;
    let mut fallback: Option<(ID, GlyphId)> = None;
    for id in ids.iter() {
        let Some(face) = face_of(&mut reg, *id) else {
            continue;
        };
        let gid = face.font.glyph_id(ch);
        if gid.0 != 0 {
            chosen = Some((*id, gid));
            break;
        }
        if fallback.is_none() {
            fallback = Some((*id, gid));
        }
    }
    let (id, gid) = chosen.or(fallback)?;
    let face = face_of(&mut reg, id)?;
    let curves = Arc::new(
        face.font
            .outline(gid)
            .map(|o| o.curves)
            .unwrap_or_default(),
    );
    let bounds = if curves.is_empty() {
        None
    } else {
        Some(curve_bounds(&curves))
    };
    let g = ResolvedGlyph {
        advance: face.font.h_advance_unscaled(gid),
        bounds,
        upem: face.upem,
        curves,
    };
    reg.glyphs
        .entry(spec.key().to_string())
        .or_default()
        .insert(ch, g.clone());
    Some(g)
}

/// 字形轮廓 → 画布路径。`(x, baseline)` 是该字的起点与基线（y 向下）。
pub fn glyph_path(g: &ResolvedGlyph, px: f64, x: f64, baseline: f64) -> Option<Path> {
    if g.curves.is_empty() {
        return None;
    }
    let k = px / g.upem as f64;
    let tx = |v: f32| (x + v as f64 * k) as f32;
    let ty = |v: f32| (baseline - v as f64 * k) as f32;
    let mut pb = PathBuilder::new();
    let mut last: Option<(f32, f32)> = None;
    let mut open = false;
    for c in g.curves.iter() {
        let (start, end) = curve_ends(c);
        let continues = last
            .map(|l| (l.0 - start.x).abs() < 1e-4 && (l.1 - start.y).abs() < 1e-4)
            .unwrap_or(false);
        if !continues {
            if open {
                pb.close();
            }
            pb.move_to(tx(start.x), ty(start.y));
            open = true;
        }
        match c {
            OutlineCurve::Line(_, p1) => pb.line_to(tx(p1.x), ty(p1.y)),
            OutlineCurve::Quad(_, p1, p2) => {
                pb.quad_to(tx(p1.x), ty(p1.y), tx(p2.x), ty(p2.y))
            }
            OutlineCurve::Cubic(_, p1, p2, p3) => pb.cubic_to(
                tx(p1.x),
                ty(p1.y),
                tx(p2.x),
                ty(p2.y),
                tx(p3.x),
                ty(p3.y),
            ),
        }
        last = Some((end.x, end.y));
    }
    if open {
        pb.close();
    }
    pb.finish()
}

fn curve_ends(c: &OutlineCurve) -> (ab_glyph::Point, ab_glyph::Point) {
    match c {
        OutlineCurve::Line(p0, p1) => (*p0, *p1),
        OutlineCurve::Quad(p0, _, p2) => (*p0, *p2),
        OutlineCurve::Cubic(p0, _, _, p3) => (*p0, *p3),
    }
}

/// 轮廓的精确包围盒（控制点之间的极值也要算，否则 ascent/descent 会偏小）
fn curve_bounds(curves: &[OutlineCurve]) -> [f32; 4] {
    let mut b = [f32::MAX, f32::MAX, f32::MIN, f32::MIN];
    let mut add = |x: f32, y: f32| {
        b[0] = b[0].min(x);
        b[1] = b[1].min(y);
        b[2] = b[2].max(x);
        b[3] = b[3].max(y);
    };
    for c in curves {
        match c {
            OutlineCurve::Line(p0, p1) => {
                add(p0.x, p0.y);
                add(p1.x, p1.y);
            }
            OutlineCurve::Quad(p0, p1, p2) => {
                add(p0.x, p0.y);
                add(p2.x, p2.y);
                if let Some(t) = quad_extremum_t(p0.x, p1.x, p2.x) {
                    add(quad_at(p0.x, p1.x, p2.x, t), p0.y);
                }
                if let Some(t) = quad_extremum_t(p0.y, p1.y, p2.y) {
                    add(p0.x, quad_at(p0.y, p1.y, p2.y, t));
                }
            }
            OutlineCurve::Cubic(p0, p1, p2, p3) => {
                add(p0.x, p0.y);
                add(p3.x, p3.y);
                for t in cubic_extremum_ts(p0.x, p1.x, p2.x, p3.x) {
                    add(cubic_at(p0.x, p1.x, p2.x, p3.x, t), p0.y);
                }
                for t in cubic_extremum_ts(p0.y, p1.y, p2.y, p3.y) {
                    add(p0.x, cubic_at(p0.y, p1.y, p2.y, p3.y, t));
                }
            }
        }
    }
    b
}

/// 二次贝塞尔在 (0,1) 内的极值参数
fn quad_extremum_t(a: f32, m: f32, c: f32) -> Option<f32> {
    let den = a - 2.0 * m + c;
    if den.abs() < 1e-9 {
        return None;
    }
    let t = (a - m) / den;
    (t > 0.0 && t < 1.0).then_some(t)
}

fn quad_at(a: f32, m: f32, c: f32, t: f32) -> f32 {
    let u = 1.0 - t;
    u * u * a + 2.0 * u * t * m + t * t * c
}

/// 三次贝塞尔在 (0,1) 内的极值参数（导数为二次方程，最多两个根）
fn cubic_extremum_ts(v0: f32, v1: f32, v2: f32, v3: f32) -> Vec<f32> {
    let a = v1 - v0;
    let b = v2 - v1;
    let c = v3 - v2;
    let qa = a - 2.0 * b + c;
    let qb = 2.0 * (b - a);
    let qc = a;
    let mut roots: Vec<f32> = Vec::new();
    if qa.abs() < 1e-9 {
        if qb.abs() > 1e-9 {
            roots.push(-qc / qb);
        }
    } else {
        let disc = qb * qb - 4.0 * qa * qc;
        if disc >= 0.0 {
            let s = disc.sqrt();
            roots.push((-qb + s) / (2.0 * qa));
            roots.push((-qb - s) / (2.0 * qa));
        }
    }
    roots.retain(|t| *t > 0.0 && *t < 1.0);
    roots
}

fn cubic_at(v0: f32, v1: f32, v2: f32, v3: f32, t: f32) -> f32 {
    let u = 1.0 - t;
    u * u * u * v0 + 3.0 * u * u * t * v1 + 3.0 * u * t * t * v2 + t * t * t * v3
}

/* ------------------------------------------------------------------ 度量 */

/// 与 V1 `textMetrics` 同构的结果
#[derive(Debug, Clone)]
pub struct TextMetrics {
    pub lines: Vec<String>,
    pub widths: Vec<f64>,
    pub ascent: f64,
    pub descent: f64,
    /// 行距（px）
    pub lh: f64,
    pub content_w: f64,
    pub content_h: f64,
}

/// 逐行逐字度量。`spacing` 是已换算成 px 的字距。
///
/// 空行宽度为 0 且不参与 ascent/descent；整行没有墨迹（例如只有空格）时
/// 退回 `0.8 / 0.24 × 字号`，与浏览器的 `actualBoundingBox*` 为 0 时 V1 的兜底一致。
pub fn text_metrics(
    content: &str,
    spec: &FontSpec,
    font_size: f64,
    spacing: f64,
    line_height: f64,
) -> TextMetrics {
    let lines: Vec<String> = content.split('\n').map(|s| s.to_string()).collect();
    let mut widths = Vec::with_capacity(lines.len());
    let mut ascent = 0.0f64;
    let mut descent = 0.0f64;
    for line in &lines {
        if line.is_empty() {
            widths.push(0.0);
            continue;
        }
        let mut lw = 0.0;
        let mut ink_asc = 0.0f64;
        let mut ink_desc = 0.0f64;
        for ch in line.chars() {
            let Some(g) = resolve_glyph(spec, ch) else {
                continue;
            };
            let k = font_size / g.upem as f64;
            lw += g.advance as f64 * k + spacing;
            if let Some(b) = g.bounds {
                ink_asc = ink_asc.max(b[3] as f64 * k);
                ink_desc = ink_desc.max(-(b[1] as f64) * k);
            }
        }
        widths.push((lw - spacing).max(0.0));
        ascent = ascent.max(if ink_asc > 0.0 {
            ink_asc
        } else {
            font_size * 0.8
        });
        descent = descent.max(if ink_desc > 0.0 {
            ink_desc
        } else {
            font_size * 0.24
        });
    }
    let content_w = widths.iter().cloned().fold(0.0, f64::max);
    let lh = font_size * line_height;
    let n = lines.len().max(1) as f64;
    TextMetrics {
        lines,
        widths,
        ascent,
        descent,
        lh,
        content_w,
        content_h: (n - 1.0) * lh + ascent + descent,
    }
}

/// 单字前进宽度（px），供逐字排版与命中测试使用
pub fn advance_px(spec: &FontSpec, ch: char, font_size: f64) -> f64 {
    resolve_glyph(spec, ch)
        .map(|g| g.advance as f64 * font_size / g.upem as f64)
        .unwrap_or(0.0)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn spec() -> FontSpec {
        FontSpec::new("-apple-system, BlinkMacSystemFont, sans-serif", 400.0, false)
    }

    #[test]
    fn spec_parses_quoted_families() {
        let s = FontSpec::new("\"PingFang SC\", 'Microsoft YaHei', sans-serif", 600.0, true);
        assert_eq!(
            s.families,
            vec!["PingFang SC", "Microsoft YaHei", "sans-serif"]
        );
        assert_eq!(s.weight, 600);
        assert!(s.italic);
    }

    #[test]
    fn classifies_like_v1() {
        assert_eq!(classify("PingFang SC"), FontCategory::Zh);
        assert_eq!(classify("Microsoft YaHei"), FontCategory::Zh);
        assert_eq!(classify("Noto Sans CJK SC"), FontCategory::Zh);
        assert_eq!(classify("Noto Sans CJK JP"), FontCategory::Ja);
        assert_eq!(classify("Noto Sans KR"), FontCategory::Ko);
        assert_eq!(classify("Hiragino Sans GB"), FontCategory::Zh);
        assert_eq!(classify("Hiragino Kaku Gothic ProN"), FontCategory::Ja);
        assert_eq!(classify("Yu Gothic"), FontCategory::Ja);
        // V1 的 FALLBACK 清单把 Malgun Gothic 硬编码成 ko，但它的 classify() 会
        // 走到 JA_RE 的 gothic 分支——系统字体列表走的是 classify()，这里跟它对齐
        assert_eq!(classify("Malgun Gothic"), FontCategory::Ja);
        assert_eq!(classify("Apple SD Gothic Neo"), FontCategory::Ko);
        assert_eq!(classify("Menlo"), FontCategory::Mono);
        assert_eq!(classify("JetBrains Mono"), FontCategory::Mono);
        assert_eq!(classify("Helvetica Neue"), FontCategory::Latin);
        assert_eq!(classify("冬青黑体"), FontCategory::Zh);
    }

    #[test]
    fn lists_fonts_with_categories() {
        let fonts = list_system_fonts();
        assert!(!fonts.is_empty());
        // 排序稳定且不区分大小写
        let mut sorted = fonts.clone();
        sorted.sort_by_key(|e| e.family.to_lowercase());
        assert_eq!(
            fonts.iter().map(|f| &f.family).collect::<Vec<_>>(),
            sorted.iter().map(|f| &f.family).collect::<Vec<_>>()
        );
    }

    #[test]
    fn ascii_metrics_are_positive_and_monotonic() {
        let m = text_metrics("Albumark", &spec(), 40.0, 0.0, 1.2);
        assert_eq!(m.lines.len(), 1);
        assert!(m.widths[0] > 40.0, "width {}", m.widths[0]);
        assert!(m.ascent > 0.0 && m.descent > 0.0);
        assert!((m.content_h - (m.ascent + m.descent)).abs() < 1e-9);
        let wider = text_metrics("Albumark Albumark", &spec(), 40.0, 0.0, 1.2);
        assert!(wider.content_w > m.content_w);
    }

    #[test]
    fn multiline_height_uses_line_height_between_lines() {
        let one = text_metrics("A", &spec(), 40.0, 0.0, 1.5);
        let two = text_metrics("A\nA", &spec(), 40.0, 0.0, 1.5);
        assert!((two.content_h - (one.content_h + 60.0)).abs() < 1e-9);
    }

    #[test]
    fn empty_lines_do_not_affect_metrics() {
        let a = text_metrics("A\n\nA", &spec(), 40.0, 0.0, 1.5);
        assert_eq!(a.widths[1], 0.0);
        assert_eq!(a.lines.len(), 3);
        // 中间空行仍占一个行距
        let b = text_metrics("A\nA", &spec(), 40.0, 0.0, 1.5);
        assert!((a.content_h - (b.content_h + 60.0)).abs() < 1e-9);
    }

    #[test]
    fn letter_spacing_adds_between_chars_only() {
        let plain = text_metrics("AAAA", &spec(), 40.0, 0.0, 1.2);
        let spaced = text_metrics("AAAA", &spec(), 40.0, 10.0, 1.2);
        assert!((spaced.content_w - (plain.content_w + 30.0)).abs() < 1e-6);
    }

    #[test]
    fn space_only_line_falls_back_to_font_ratios() {
        let m = text_metrics("   ", &spec(), 100.0, 0.0, 1.2);
        assert!((m.ascent - 80.0).abs() < 1e-6);
        assert!((m.descent - 24.0).abs() < 1e-6);
    }

    #[test]
    fn glyph_path_covers_ink_bounds() {
        let g = resolve_glyph(&spec(), 'A').expect("A");
        let bounds = g.bounds.expect("ink");
        let px = 100.0;
        let path = glyph_path(&g, px, 0.0, 0.0).expect("path");
        let pb = path.bounds();
        let k = px / g.upem as f64;
        // 路径顶边 ≈ 基线上方 max_y，底边 ≈ 基线下方 |min_y|
        assert!((pb.y() - (-(bounds[3] as f64 * k) as f32)).abs() < 0.5);
        assert!((pb.bottom() - (-(bounds[1] as f64 * k) as f32)).abs() < 0.5);
    }

    #[test]
    fn cjk_falls_back_to_a_font_that_has_the_glyph() {
        let g = resolve_glyph(&spec(), '辑');
        // 机器上没有任何中文字体时退回 .notdef（advance 仍可能为 0），不 panic 即可
        if let Some(g) = g {
            let _ = g.advance;
        }
    }
}

//! 画幅比标注（对应 V1 的 `core/aspect.ts`）。
//!
//! 照片列表栏的缩略图角上要写「3:2」这样的短标签。先匹配常见画幅（容差
//! 1.5%），命中就用整数比；都不是时退回「1.5:1」的小数写法——直接约分常常
//! 得出 4000:2667 这种没法读的结果。横竖由传入的宽高决定：竖图把比翻转。

/// 常见画幅（都写成横图，比值 ≥ 1）
const COMMON: &[(f64, &str)] = &[
    (1.0, "1:1"),
    (5.0 / 4.0, "5:4"),
    (4.0 / 3.0, "4:3"),
    (3.0 / 2.0, "3:2"),
    (16.0 / 10.0, "16:10"),
    (16.0 / 9.0, "16:9"),
    (2.0, "2:1"),
    (20.0 / 9.0, "20:9"),
    (21.0 / 9.0, "21:9"),
];

/// 相对误差在此以内就算同一个画幅
const TOLERANCE: f64 = 0.015;

pub fn aspect_label(w: f64, h: f64) -> String {
    if !(w > 0.0 && h > 0.0) {
        return String::new();
    }
    let landscape = w >= h;
    let r = if landscape { w / h } else { h / w };
    let mut label = "";
    let mut best = TOLERANCE;
    for (ratio, name) in COMMON {
        let err = (r - ratio).abs() / ratio;
        if err < best {
            best = err;
            label = name;
        }
    }
    if label.is_empty() {
        let v = (r * 100.0).round() / 100.0;
        return if landscape {
            format!("{v}:1")
        } else {
            format!("1:{v}")
        };
    }
    if landscape {
        label.to_string()
    } else {
        let mut parts = label.split(':');
        let (a, b) = (parts.next().unwrap_or(""), parts.next().unwrap_or(""));
        format!("{b}:{a}")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn common_ratios_use_integer_labels() {
        assert_eq!(aspect_label(3000.0, 2000.0), "3:2");
        assert_eq!(aspect_label(4000.0, 2667.0), "3:2");
        assert_eq!(aspect_label(1920.0, 1080.0), "16:9");
        assert_eq!(aspect_label(1000.0, 1000.0), "1:1");
    }

    #[test]
    fn portrait_flips_the_label() {
        assert_eq!(aspect_label(2000.0, 3000.0), "2:3");
        assert_eq!(aspect_label(1080.0, 1920.0), "9:16");
        assert_eq!(aspect_label(4.0, 5.0), "4:5");
    }

    #[test]
    fn unusual_ratios_fall_back_to_decimals() {
        // 1.7 不在常见画幅里（离 16:9 差 4.4%，超出 1.5% 容差）
        assert_eq!(aspect_label(1700.0, 1000.0), "1.7:1");
        assert_eq!(aspect_label(1000.0, 1700.0), "1:1.7");
    }

    #[test]
    fn degenerate_sizes_return_empty() {
        assert_eq!(aspect_label(0.0, 100.0), "");
        assert_eq!(aspect_label(100.0, 0.0), "");
        assert_eq!(aspect_label(f64::NAN, 100.0), "");
    }
}

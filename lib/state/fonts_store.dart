// 字体清单：对应 V1 的 src/stores/fonts.ts。
//
// V1 走浏览器的 Local Font Access API：要先有用户手势、还要授权，被拒时退回
// 一份常用字体清单。V2 由 Rust 直接枚举系统字体（fontdb），没有权限这一层，
// 枚举不到时 Rust 侧自己退回同一份常用清单。所以这里只剩「拉一次、缓存住、
// 按书写体系分组」——分类与排序都在 Rust 里做完，与 V1 的规则逐条对齐。

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge.dart' as bridge;

/// 字体分类：按书写体系分组，等宽单独一类方便选等宽字体做排版
enum FontCategory {
  zh('中文'),
  latin('西文'),
  ja('日文'),
  ko('韩文'),
  mono('等宽'),
  other('其他');

  const FontCategory(this.label);

  /// 分组标题（中文原文，界面层再过 t()）
  final String label;

  static FontCategory parse(String? raw) {
    for (final c in FontCategory.values) {
      if (c.name == raw) return c;
    }
    return FontCategory.other;
  }
}

class FontEntry {
  const FontEntry({required this.family, required this.category});

  final String family;
  final FontCategory category;
}

class FontsState {
  const FontsState({
    this.fonts = const [],
    this.loaded = false,
    this.loading = false,
  });

  final List<FontEntry> fonts;

  /// 已尝试过读取（成功或失败都算），不必再拉
  final bool loaded;
  final bool loading;

  /// 分类 → 字体列表（保持字母序），空分组不出现
  List<({FontCategory category, List<FontEntry> items})> get grouped => [
    for (final category in FontCategory.values)
      if (fonts.any((f) => f.category == category))
        (
          category: category,
          items: [
            for (final f in fonts)
              if (f.category == category) f,
          ],
        ),
  ];

  FontsState copyWith({List<FontEntry>? fonts, bool? loaded, bool? loading}) =>
      FontsState(
        fonts: fonts ?? this.fonts,
        loaded: loaded ?? this.loaded,
        loading: loading ?? this.loading,
      );
}

final fontsProvider = NotifierProvider<FontsStore, FontsState>(FontsStore.new);

class FontsStore extends Notifier<FontsState> {
  @override
  FontsState build() => const FontsState();

  /// 读取系统字体清单。首次调用可能上百毫秒（桌面端要扫字体目录），之后
  /// 走 Rust 侧缓存；重复调用是空操作，界面可以放心地在启动时和每次打开
  /// 字体选择器时都调一遍。
  Future<void> ensureFonts() async {
    if (state.loaded || state.loading) return;
    state = state.copyWith(loading: true);
    try {
      final raw = await bridge.listSystemFonts();
      final list = <FontEntry>[];
      for (final e in jsonDecode(raw) as List) {
        final json = (e as Map).cast<String, Object?>();
        final family = json['family'] as String? ?? '';
        if (family.isEmpty) continue;
        list.add(
          FontEntry(
            family: family,
            category: FontCategory.parse(json['category'] as String?),
          ),
        );
      }
      state = state.copyWith(fonts: list, loaded: true, loading: false);
    } catch (_) {
      // 读不到就保持空清单：字体下拉里还有「系统默认」可用
      state = state.copyWith(loaded: true, loading: false);
    }
  }

  /// 族名是否存在于系统字体里（设置页判断「当前字体」是否仍然可用）
  Future<bool> hasFamily(String name) => bridge.hasFontFamily(name);
}

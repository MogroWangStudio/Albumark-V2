// 界面语言。
//
// 与 V1 一致：词条以「中文原文」为键，简体中文不需要词表（键即译文），
// 其余语种各一张扁平表；缺失翻译时原样回落到中文，界面永远不会显示裸键名。
// 插值用 `{0}`、`{1}`（按参数顺序替换），例如 `t('已保存模板「{0}」', [name])`。
//
// 词表由 scripts/i18n-import.mjs 从 V1 生成，勿手改。

import 'package:flutter/widgets.dart';

import 'messages/de.dart';
import 'messages/en.dart';
import 'messages/es.dart';
import 'messages/fr.dart';
import 'messages/ja.dart';
import 'messages/ko.dart';
import 'messages/zh_tw.dart';

/// 支持的语言：新增语言时同步词表与 `messages/<locale>.dart`
enum AppLocale {
  zhCN('zh-CN', '简体中文'),
  zhTW('zh-TW', '繁體中文'),
  en('en', 'English'),
  fr('fr', 'Français'),
  de('de', 'Deutsch'),
  es('es', 'Español'),
  ja('ja', '日本語'),
  ko('ko', '한국어');

  const AppLocale(this.tag, this.label);

  /// BCP 47 标签（设置里落盘的值）
  final String tag;

  /// 语言选择器里显示的自称
  final String label;

  /// 标签拆成「语言 - 地区」：Flutter 的 Locale 不接受 `zh-TW` 这种整串
  Locale get locale {
    final parts = tag.split('-');
    return parts.length > 1
        ? Locale(parts.first, parts[1])
        : Locale(parts.first);
  }

  static AppLocale? byTag(String? tag) {
    if (tag == null) return null;
    for (final l in AppLocale.values) {
      if (l.tag == tag) return l;
    }
    return null;
  }
}

/// 全局界面语言：独立于 store 的共享响应式值。
///
/// i18n 只读它，settings store 负责写入与持久化——这样 core 层（如原生文件
/// 对话框标题）也能安全调用 `t()`，不会形成「settings → platform → i18n →
/// settings」的循环依赖。
final ValueNotifier<AppLocale> currentLocale = ValueNotifier<AppLocale>(
  AppLocale.zhCN,
);

const Map<AppLocale, Map<String, String>> _dicts =
    <AppLocale, Map<String, String>>{
      AppLocale.zhTW: kMessagesZhTW,
      AppLocale.en: kMessagesEn,
      AppLocale.fr: kMessagesFr,
      AppLocale.de: kMessagesDe,
      AppLocale.es: kMessagesEs,
      AppLocale.ja: kMessagesJa,
      AppLocale.ko: kMessagesKo,
    };

final RegExp _placeholder = RegExp(r'\{(\d+)\}');

String _format(String template, List<Object?> args) {
  if (args.isEmpty) return template;
  return template.replaceAllMapped(_placeholder, (m) {
    final v = args[int.parse(m.group(1)!)];
    return v == null ? m.group(0)! : '$v';
  });
}

/// 不依赖 widget 上下文的纯函数版本（store / core 场景直接调用）
String translate(
  AppLocale locale,
  String key, [
  List<Object?> args = const [],
]) {
  if (locale == AppLocale.zhCN) return _format(key, args);
  return _format(_dicts[locale]?[key] ?? key, args);
}

/// 非组件上下文（store / core）使用：跟随全局语言
String t(String key, [List<Object?> args = const []]) =>
    translate(currentLocale.value, key, args);

/// 按系统语言挑一个受支持的语言；都不匹配时回落到简体中文
AppLocale detectLocale(List<Locale> systemLocales) {
  for (final raw in systemLocales) {
    final tag = raw.toLanguageTag().toLowerCase();
    // 繁体地区（中国台湾 / 中国香港 / 中国澳门）优先给繁體中文，其余中文给简体
    if (tag.startsWith('zh')) {
      final hant =
          RegExp(r'^zh-(tw|hk|mo)').hasMatch(tag) || tag.contains('hant');
      return hant ? AppLocale.zhTW : AppLocale.zhCN;
    }
    if (tag.startsWith('ja')) return AppLocale.ja;
    if (tag.startsWith('ko')) return AppLocale.ko;
    if (tag.startsWith('fr')) return AppLocale.fr;
    if (tag.startsWith('de')) return AppLocale.de;
    if (tag.startsWith('es')) return AppLocale.es;
    if (tag.startsWith('en')) return AppLocale.en;
  }
  return AppLocale.zhCN;
}

/// 把当前语言注入 widget 树：语言一变，依赖它的界面自动重建。
class I18nScope extends InheritedWidget {
  const I18nScope({super.key, required this.locale, required super.child});

  final AppLocale locale;

  static AppLocale of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<I18nScope>()!.locale;

  @override
  bool updateShouldNotify(I18nScope oldWidget) => oldWidget.locale != locale;
}

/// 组件里用的翻译入口（依赖 [I18nScope]）；store / core 层继续用 [t]
String tr(BuildContext context, String key, [List<Object?> args = const []]) =>
    translate(I18nScope.of(context), key, args);

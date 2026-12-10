// Toast：顶部居中的短提示，对应 V1 的 src/stores/toast.ts。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

enum ToastTone { info, success, error }

class ToastItem {
  const ToastItem({
    required this.id,
    required this.message,
    required this.tone,
  });

  final int id;
  final String message;
  final ToastTone tone;
}

/// 单条提示的存活时间
const Duration toastLifetime = Duration(milliseconds: 3400);

/// 同时最多叠几条
const int toastMaxStacked = 4;

final toastProvider = NotifierProvider<ToastStore, List<ToastItem>>(
  ToastStore.new,
);

class ToastStore extends Notifier<List<ToastItem>> {
  int _seq = 0;
  final Map<int, Timer> _timers = {};

  @override
  List<ToastItem> build() {
    ref.onDispose(() {
      for (final t in _timers.values) {
        t.cancel();
      }
      _timers.clear();
    });
    return const [];
  }

  void show(String message, {ToastTone tone = ToastTone.info}) {
    final id = ++_seq;
    final next = [...state, ToastItem(id: id, message: message, tone: tone)];
    // 超出的从最旧的一条开始丢
    state = next.length > toastMaxStacked
        ? next.sublist(next.length - toastMaxStacked)
        : next;
    _timers[id] = Timer(toastLifetime, () => dismiss(id));
  }

  void info(String message) => show(message);
  void success(String message) => show(message, tone: ToastTone.success);
  void error(String message) => show(message, tone: ToastTone.error);

  void dismiss(int id) {
    _timers.remove(id)?.cancel();
    state = state.where((t) => t.id != id).toList(growable: false);
  }
}

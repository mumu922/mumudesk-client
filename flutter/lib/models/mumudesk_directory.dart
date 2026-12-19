import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'platform_model.dart';

class MuMuDirectory extends ChangeNotifier {
  DateTime? _checked;
  Map<String, dynamic>? snapshot;
  bool busy = false;
  bool failed = false;

  Future<void> refresh({bool manual = false}) async {
    final now = DateTime.now();
    if (busy || (!manual && _checked != null &&
        now.difference(_checked!).inSeconds.abs() < 290)) return;
    busy = true;
    _checked = now;
    notifyListeners();
    try {
      final raw = await bind.mainGetCommon(key: 'mumudesk-directory')
          .timeout(const Duration(seconds: 18));
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (!const ['online', 'cache', 'builtin'].contains(data['source']) ||
          data['nodes'] is! List || data['checked_at'] is! int) {
        throw const FormatException();
      }
      snapshot = data;
      failed = false;
    } catch (_) {
      failed = true;
      snapshot = null;
    } finally {
      busy = false;
      notifyListeners();
    }
  }
}

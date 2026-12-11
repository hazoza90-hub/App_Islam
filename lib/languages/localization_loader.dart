import 'dart:convert';
import 'package:flutter/services.dart';

class LocalizationLoader {
  static final Map<String, Map<String, String>> _cache = {};
  static final Map<String, Map<String, String>> _rawCache = {};

  static const String _fallbackAr = 'ar';
  static const String _fallbackEn = 'en';

  static Future<Map<String, String>> _loadRaw(String langCode) async {
    if (_rawCache.containsKey(langCode)) {
      return _rawCache[langCode]!;
    }
    try {
      final jsonString =
          await rootBundle.loadString('assets/translations/$langCode.json');
      final Map<String, dynamic> jsonMap = json.decode(jsonString);
      final map = jsonMap.map(
        (key, value) => MapEntry(key, value.toString()),
      );
      _rawCache[langCode] = map;
      return map;
    } catch (_) {
      return const {};
    }
  }

  static Future<Map<String, String>> load(String langCode) async {
    // لو موجود في الكاش رجعه فوراً
    if (_cache.containsKey(langCode)) {
      return _cache[langCode]!;
    }

    final arMap = await _loadRaw(_fallbackAr);
    final enMap = await _loadRaw(_fallbackEn);

    Map<String, String> merged;
    if (langCode == _fallbackAr) {
      merged = <String, String>{...enMap, ...arMap};
    } else if (langCode == _fallbackEn) {
      merged = <String, String>{...arMap, ...enMap};
    } else {
      final langMap = await _loadRaw(langCode);
      merged = <String, String>{...arMap, ...enMap, ...langMap};
    }

    _cache[langCode] = merged;
    return merged;
  }

  static void clearCache() {
    _cache.clear();
    _rawCache.clear();
  }
}
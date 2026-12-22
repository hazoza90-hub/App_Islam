import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:islamic_app/screens/channels/services/youtube_service.dart';

/// Immutable metadata entry loaded once from `assets/json/channels.json`
/// for instant 0ms lookups (channel logo, formatted subscribers, category,
/// and full scholar map for opening [ScholarProfileYoutubeScreen]).
@immutable
class ChannelMetadata {
  final String channelId;
  final String name;
  final String avatarUrl;
  final String subscribersRaw;
  final String subscribersFormatted;
  final String category;
  final String handle;
  final String url;
  final Map<String, dynamic> scholar;

  const ChannelMetadata({
    required this.channelId,
    required this.name,
    required this.avatarUrl,
    required this.subscribersRaw,
    required this.subscribersFormatted,
    required this.category,
    required this.handle,
    required this.url,
    required this.scholar,
  });
}

/// Fast in-memory registry for scholar/channel metadata and topic filtering.
class ChannelMetadataRegistry {
  static const String topicForYou = 'لك';
  static const String topicAll = 'الكل';

  /// Feed topic filter chips (explicitly excludes 'حديثة').
  static const List<String> feedTopics = <String>[
    topicForYou,
    topicAll,
    'قرآن وتفسير',
    'فقه وفتاوى',
    'عقيدة وسيرة',
    'مواعظ ورقائق',
    'محاضرات ودروس',
    'شبهات ومحاورات',
  ];

  static const Map<String, List<String>> _topicTitleKeywords = {
    'قرآن وتفسير': [
      'قرآن',
      'قران',
      'تفسير',
      'تلاوة',
      'تجويد',
      'سورة',
      'آية',
      'اية',
      'حفظ',
      'ترتيل',
      'معاني',
      'تدبر',
    ],
    'فقه وفتاوى': [
      'فقه',
      'فتوى',
      'فتاوى',
      'حكم',
      'أحكام',
      'احكام',
      'حلال',
      'حرام',
      'صلاة',
      'صيام',
      'زكاة',
      'حج',
      'سؤال',
      'جواب',
      'طهارة',
      'مسألة',
    ],
    'عقيدة وسيرة': [
      'عقيدة',
      'توحيد',
      'إيمان',
      'ايمان',
      'سيرة',
      'غزوة',
      'صحابة',
      'صحابي',
      'تابعين',
      'تاريخ',
      'نبي',
      'رسول',
      'أسماء الله',
      'صفات',
    ],
    'مواعظ ورقائق': [
      'موعظة',
      'مواعظ',
      'رقائق',
      'وعظ',
      'تزكية',
      'توبة',
      'قلوب',
      'قلب',
      'زهد',
      'مؤثر',
      'مؤثرة',
      'دعاء',
      'أذكار',
      'ذكر',
      'بكاء',
      'خشوع',
      'الجنة',
      'النار',
      'الآخرة',
    ],
    'محاضرات ودروس': [
      'محاضرة',
      'محاضرات',
      'درس',
      'دروس',
      'شرح',
      'دورة',
      'كتاب',
      'خطبة',
      'جمعة',
      'تعليم',
      'مجلس',
      'علم',
      'سلسلة',
    ],
    'شبهات ومحاورات': [
      'شبهات',
      'شبهة',
      'محاورة',
      'محاورات',
      'مناظرة',
      'رد على',
      'يرد على',
      'نقاش',
      'ملحد',
      'إلحاد',
      'الحاد',
      'نصارى',
      'شيعي',
      'شيعة',
      'تفنيد',
      'حوار',
    ],
  };

  static const Map<String, List<String>> _topicScholarCategories = {
    'قرآن وتفسير': ['قران كريم', 'قرآن كريم', 'قرآن وتفسير', 'تفسير'],
    'فقه وفتاوى': ['فقه وفتاوى', 'فقه', 'فتاوى'],
    'عقيدة وسيرة': ['عقيدة', 'تاريخ', 'سيرة'],
    'مواعظ ورقائق': ['وعظ', 'تزكية', 'رقائق', 'حكاوي'],
    'محاضرات ودروس': ['تعليم', 'دعاة', 'علم متنوع'],
    'شبهات ومحاورات': ['محاورات', 'محوارات', 'شبهات', 'غرائب واسئلة'],
  };

  static final Map<String, ChannelMetadata> _byChannelId = {};
  static final Map<String, ChannelMetadata> _byHandle = {};
  static final Map<String, ChannelMetadata> _byName = {};
  static List<Map<String, dynamic>> _rawScholars = const [];
  static bool _loaded = false;
  static Future<void>? _loadFuture;

  static bool get isLoaded => _loaded;
  static List<Map<String, dynamic>> get scholars => _rawScholars;

  /// Loads `assets/json/channels.json` lazily once.
  static Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loadFuture ??= _loadFromAssets();
  }

  static Future<void> _loadFromAssets() async {
    try {
      final jsonStr = await rootBundle.loadString('assets/json/channels.json');
      final decoded = json.decode(jsonStr) as List<dynamic>;
      final scholars =
          decoded.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      loadFromScholars(scholars);
    } catch (e) {
      debugPrint('ChannelMetadataRegistry load error: $e');
    } finally {
      _loadFuture = null;
    }
  }

  /// Synchronously populates the lookup maps from parsed scholar maps.
  static void loadFromScholars(List<Map<String, dynamic>> scholars) {
    _byChannelId.clear();
    _byHandle.clear();
    _byName.clear();
    _rawScholars = List<Map<String, dynamic>>.unmodifiable(scholars);

    for (final s in scholars) {
      final name = s['name']?.toString().trim() ?? '';
      final category = s['category']?.toString().trim() ?? '';
      final scholarImage = s['image']?.toString().trim() ?? '';
      final platforms = s['platforms'] as List<dynamic>? ?? const [];

      Map<String, dynamic>? ytPlatform;
      for (final p in platforms) {
        if (p is Map) {
          final pm = Map<String, dynamic>.from(p);
          if (pm['icon'] == 'youtube') {
            ytPlatform = pm;
            break;
          }
        }
      }

      final channelId = ytPlatform?['channelId']?.toString().trim() ?? '';
      final handle = ytPlatform?['handle']?.toString().trim() ?? '';
      final url =
          ytPlatform != null ? extractYoutubePlatformUrl(ytPlatform) : '';
      final platformImg = ytPlatform?['channel_image']?.toString().trim() ?? '';
      final avatarUrl = platformImg.isNotEmpty ? platformImg : scholarImage;
      final subscribersRaw = ytPlatform?['subscribers']?.toString().trim() ?? '';
      final subscribersFormatted = formatSubscribers(subscribersRaw);

      final meta = ChannelMetadata(
        channelId: channelId,
        name: name,
        avatarUrl: avatarUrl,
        subscribersRaw: subscribersRaw,
        subscribersFormatted: subscribersFormatted,
        category: category,
        handle: handle,
        url: url,
        scholar: s,
      );

      if (channelId.isNotEmpty) {
        _byChannelId[channelId] = meta;
      }
      if (handle.isNotEmpty) {
        _byHandle[_normalizeKey(handle)] = meta;
      }
      if (name.isNotEmpty) {
        _byName[_normalizeKey(name)] = meta;
      }
    }

    _loaded = true;
  }

  /// Instant 0ms lookup by `channelId`, `handle`, or `channelTitle`.
  static ChannelMetadata? lookup({
    String channelId = '',
    String channelTitle = '',
    String handle = '',
  }) {
    final cid = channelId.trim();
    if (cid.isNotEmpty) {
      final hit = _byChannelId[cid];
      if (hit != null) return hit;
    }

    final normHandle = _normalizeKey(handle);
    if (normHandle.isNotEmpty) {
      final hit = _byHandle[normHandle];
      if (hit != null) return hit;
    }

    final normTitle = _normalizeKey(channelTitle);
    if (normTitle.isNotEmpty) {
      final exact = _byName[normTitle];
      if (exact != null) return exact;

      // Loose containment fallback (e.g. "عثمان الخميس" vs "الشيخ عثمان الخميس")
      for (final entry in _byName.entries) {
        if (entry.key.length >= 4 &&
            (entry.key.contains(normTitle) || normTitle.contains(entry.key))) {
          return entry.value;
        }
      }
    }

    return null;
  }

  /// Builds a minimal scholar map for opening [ScholarProfileYoutubeScreen]
  /// even if a channel is not present in `channels.json`.
  static Map<String, dynamic> buildFallbackScholar({
    required String channelId,
    required String channelTitle,
    String avatarUrl = '',
    String subscribers = '',
  }) {
    return <String, dynamic>{
      'name': channelTitle.isNotEmpty ? channelTitle : 'قناة يوتيوب',
      'title': 'قناة يوتيوب',
      'category': '',
      'country': '',
      'flag': '',
      'image': avatarUrl,
      'platforms': [
        {
          'name': 'يوتيوب',
          'icon': 'youtube',
          'color': '#FF0000',
          'url':
              channelId.isNotEmpty
                  ? 'https://www.youtube.com/channel/$channelId'
                  : '',
          'link':
              channelId.isNotEmpty
                  ? 'https://www.youtube.com/channel/$channelId'
                  : '',
          'handle': '',
          'channelId': channelId,
          'channel_image': avatarUrl,
          'subscribers': subscribers,
        },
      ],
    };
  }

  /// Formats raw subscriber counts like `"369k"`, `"5.68 مليون"`, `"1.24M"`
  /// into a clean YouTube-style Arabic label like `"369K مشترك"`.
  static String formatSubscribers(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';

    final normalized = trimmed.replaceAll(',', '').replaceAll('،', '').trim();
    final lower = normalized.toLowerCase();

    String compact = normalized;
    if (lower.contains('مليون')) {
      final numPart =
          normalized.replaceAll(RegExp(r'[^\d.]'), '').trim();
      compact = numPart.isNotEmpty ? '${numPart}M' : normalized;
    } else if (lower.contains('ألف') || lower.contains('الف')) {
      final numPart =
          normalized.replaceAll(RegExp(r'[^\d.]'), '').trim();
      compact = numPart.isNotEmpty ? '${numPart}K' : normalized;
    } else if (lower.endsWith('k')) {
      compact = '${normalized.substring(0, normalized.length - 1).trim()}K';
    } else if (lower.endsWith('m')) {
      compact = '${normalized.substring(0, normalized.length - 1).trim()}M';
    } else if (lower.endsWith('b')) {
      compact = '${normalized.substring(0, normalized.length - 1).trim()}B';
    } else {
      final value = int.tryParse(normalized);
      if (value != null && value >= 1000) {
        if (value >= 1000000) {
          final m = value / 1000000;
          compact = '${m.toStringAsFixed(m >= 10 ? 1 : 2).replaceAll(RegExp(r'\.?0+$'), '')}M';
        } else {
          final k = value / 1000;
          compact = '${k.toStringAsFixed(k >= 100 ? 0 : 1).replaceAll(RegExp(r'\.?0+$'), '')}K';
        }
      }
    }

    if (compact.contains('مشترك')) return compact;
    return '$compact مشترك';
  }

  /// Extracts formatted YouTube subscriber count from a scholar map.
  static String extractScholarSubscribers(Map<String, dynamic> scholar) {
    final platforms = scholar['platforms'] as List<dynamic>? ?? const [];
    for (final p in platforms) {
      if (p is Map) {
        final pm = Map<String, dynamic>.from(p);
        if (pm['icon'] == 'youtube') {
          final subs = pm['subscribers']?.toString().trim() ?? '';
          if (subs.isNotEmpty) return formatSubscribers(subs);
        }
      }
    }
    return '';
  }

  /// Extracts the best YouTube channel URL from a platform map, checking
  /// both `'url'` and `'link'`, and falling back to `channelId` or `handle`.
  static String extractYoutubePlatformUrl(Map<String, dynamic> platform) {
    final directUrl = platform['url']?.toString().trim() ?? '';
    if (directUrl.isNotEmpty) return directUrl;

    final link = platform['link']?.toString().trim() ?? '';
    if (link.isNotEmpty) return link;

    final channelId = platform['channelId']?.toString().trim() ?? '';
    if (channelId.isNotEmpty) {
      return 'https://www.youtube.com/channel/$channelId';
    }

    final handle = platform['handle']?.toString().trim() ?? '';
    if (handle.isNotEmpty) {
      final normalized = handle.startsWith('@') ? handle : '@$handle';
      return 'https://www.youtube.com/$normalized';
    }

    return '';
  }

  /// Extracts best YouTube channel logo URL from a scholar map.
  static String extractScholarAvatar(Map<String, dynamic> scholar) {
    final platforms = scholar['platforms'] as List<dynamic>? ?? const [];
    for (final p in platforms) {
      if (p is Map) {
        final pm = Map<String, dynamic>.from(p);
        if (pm['icon'] == 'youtube') {
          final chImg = pm['channel_image']?.toString().trim() ?? '';
          if (chImg.isNotEmpty) return chImg;
        }
      }
    }
    return scholar['image']?.toString().trim() ?? '';
  }

  /// Checks whether [video] matches a topic filter chip.
  static bool matchesTopic({
    required YoutubeVideo video,
    required String topic,
    String scholarCategory = '',
  }) {
    final trimmed = topic.trim();
    if (trimmed.isEmpty || trimmed == topicForYou || trimmed == topicAll) {
      return true;
    }

    final text = '${video.title} ${video.description}'.toLowerCase();
    final keywords = _topicTitleKeywords[trimmed];
    if (keywords != null) {
      for (final kw in keywords) {
        if (text.contains(kw.toLowerCase())) return true;
      }
    }

    final resolvedCategory =
        scholarCategory.isNotEmpty
            ? scholarCategory.trim()
            : (lookup(
                  channelId: video.channelId,
                  channelTitle: video.channelTitle,
                )?.category ??
                '');

    if (resolvedCategory.isNotEmpty) {
      final cats = _topicScholarCategories[trimmed];
      if (cats != null && cats.contains(resolvedCategory)) {
        return true;
      }
    }

    return false;
  }

  static String _normalizeKey(String input) {
    return input
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'^(الشيخ|د\.|دكتور|أ\.|الدكتور|فضيلة الشيخ)\s+'), '')
        .replaceAll(RegExp(r'[أإآ]'), 'ا')
        .replaceAll('ة', 'ه')
        .replaceAll('ى', 'ي')
        .replaceAll(RegExp(r'\s+'), ' ');
  }

  @visibleForTesting
  static void resetForTesting() {
    _byChannelId.clear();
    _byHandle.clear();
    _byName.clear();
    _rawScholars = const [];
    _loaded = false;
    _loadFuture = null;
  }
}

import 'dart:ui';

import 'radio_station.dart';

// ══════════════════════════════════════════════════════
// أنواع المحتوى
// ══════════════════════════════════════════════════════

enum MediaType { audio, video, both }

enum VideoSource { direct, youtube, tiktok }

// ══════════════════════════════════════════════════════
// نموذج القسم
// ══════════════════════════════════════════════════════

class RecitationCategory {
  final String id;
  final String title;
  final String emoji;
  final String description;
  final List<Color> gradientColors;
  final List<RecitationItem> items;
  final String? imageUrl;

  const RecitationCategory({
    required this.id,
    required this.title,
    required this.emoji,
    required this.description,
    required this.gradientColors,
    required this.items,
    this.imageUrl,
  });

  factory RecitationCategory.fromJson(Map<String, dynamic> json) {
    return RecitationCategory(
      id: _str(json['id']),
      title: _str(json['title']),
      emoji: _str(json['emoji']),
      description: _str(json['description']),
      gradientColors: _parseColors(json['gradientColors']),
      imageUrl: sanitizeImageUrl(_strOrNull(json['imageUrl'])),
      items: _parseList(
        json['items'],
            (e) => RecitationItem.fromJson(e),
      ),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'emoji': emoji,
    'description': description,
    'gradientColors': gradientColors
        .map((c) => '#${c.toARGB32().toRadixString(16).substring(2).toUpperCase()}')
        .toList(),
    'imageUrl': imageUrl,
    'items': items.map((item) => item.toJson()).toList(),
  };
}

// ══════════════════════════════════════════════════════
// نموذج القسم الفرعي
// ══════════════════════════════════════════════════════

class RecitationSubSection {
  final String title;
  final String emoji;
  final List<RecitationSubItem> items;

  const RecitationSubSection({
    required this.title,
    required this.emoji,
    required this.items,
  });

  int get itemsCount => items.length;

  factory RecitationSubSection.fromJson(Map<String, dynamic> json) {
    return RecitationSubSection(
      title: _str(json['title']),
      emoji: _str(json['emoji']),
      items: _parseList(
        json['items'],
            (e) => RecitationSubItem.fromJson(Map<String, dynamic>.from(e)),
      ),
    );
  }

  Map<String, dynamic> toJson() => {
    'title': title,
    'emoji': emoji,
    'items': items.map((i) => i.toJson()).toList(),
  };

}

// ══════════════════════════════════════════════════════
// نموذج العنصر الرئيسي
// ══════════════════════════════════════════════════════

class RecitationItem {
  final String title;
  final String subtitle;
  final String emoji;
  final String? imageUrl;
  final String? imageAsset;
  final IslamicRadioStation? station;
  final String? audioUrl;
  final String? playlistUrl;
  final List<RecitationSubItem>? subItems;
  final List<RecitationSubSection>? subSections;

  // حقول الفيديو
  final String? videoUrl;
  final VideoSource? videoSource;
  final MediaType mediaType;
  final String? publishedAt;

  RecitationItem({
    required this.title,
    required this.subtitle,
    required this.emoji,
    this.imageUrl,
    this.imageAsset,
    this.station,
    this.audioUrl,
    this.playlistUrl,
    this.subItems,
    this.subSections,
    this.videoUrl,
    this.videoSource,
    this.mediaType = MediaType.audio,
    this.publishedAt,
  });

  DateTime? get publishedDate =>
      publishedAt == null ? null : DateTime.tryParse(publishedAt!);

  bool get hasVideo => videoUrl != null && videoUrl!.isNotEmpty;
  bool get hasAudio => audioUrl != null && audioUrl!.isNotEmpty;
  bool get hasPlayableAudio =>
      hasAudio && !isYouTube && !isVideoOnly;

  bool get isVideoOnly => mediaType == MediaType.video;
  bool get isAudioOnly => mediaType == MediaType.audio;
  bool get hasBothMediaTypes => mediaType == MediaType.both;
  bool get isYouTube => videoSource == VideoSource.youtube;
  bool get isDirectVideo => videoSource == VideoSource.direct;
  bool get isTikTok => videoSource == VideoSource.tiktok;

  bool get hasSubItems {
    return (subItems != null && subItems!.isNotEmpty) ||
        (subSections != null && subSections!.isNotEmpty);
  }

  int get subItemsCount {
    int count = subItems?.length ?? 0;
    if (subSections != null) {
      for (final section in subSections!) {
        count += section.items.length;
      }
    }
    return count;
  }

  List<RecitationSubItem>? _cachedAllSubItems;
  List<RecitationSubItem> get allSubItems {
    if (_cachedAllSubItems != null) return _cachedAllSubItems!;
    final all = <RecitationSubItem>[];
    if (subItems != null) all.addAll(subItems!);
    if (subSections != null) {
      for (final section in subSections!) {
        all.addAll(section.items);
      }
    }
    _cachedAllSubItems = all;
    return all;
  }

  List<RecitationSubItem> get videoSubItems {
    return allSubItems.where((s) => s.hasVideo).toList();
  }

  List<RecitationSubItem> get audioSubItems {
    return allSubItems
        .where((s) => s.hasAudio && !s.isVideoOnly && !s.isYouTube)
        .toList();
  }

  factory RecitationItem.fromJson(Map<String, dynamic> json) {
    final rawSubItems = json['subItems'] as List?;
    final rawSubSections = json['subSections'] as List?;
    final audioUrl = _strOrNull(json['audioUrl']);
    final rawVideoUrl = _strOrNull(json['videoUrl']);
    final isYt = _isYouTubeUrl(rawVideoUrl) || _isYouTubeUrl(audioUrl);
    final effectiveVideoUrl = rawVideoUrl ?? (isYt ? audioUrl : null);
    final videoSource =
        isYt ? VideoSource.youtube : _parseVideoSource(json['videoSource']);

    return RecitationItem(
      title: _str(json['title']),
      subtitle: _str(json['subtitle']),
      emoji: _str(json['emoji']),
      imageUrl:
          sanitizeImageUrl(_strOrNull(json['imageUrl'])) ??
          youtubeThumbnailUrl(effectiveVideoUrl),
      imageAsset: _strOrNull(json['imageAsset']),
      station: null, // JSON لا يحمل station — يُضاف برمجيًا إذا لزم
      audioUrl: isYt ? null : audioUrl,
      playlistUrl: _strOrNull(json['playlistUrl']),
      videoUrl: effectiveVideoUrl,
      videoSource: videoSource,
      mediaType: isYt ? MediaType.video : _parseMediaType(json['mediaType']),
      publishedAt: _strOrNull(json['publishedAt']),
      subItems: rawSubItems == null || rawSubItems.isEmpty
          ? null
          : rawSubItems
          .map((e) =>
          RecitationSubItem.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      subSections: rawSubSections == null || rawSubSections.isEmpty
          ? null
          : rawSubSections
          .map((e) =>
          RecitationSubSection.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
    'title': title,
    'subtitle': subtitle,
    'emoji': emoji,
    'imageUrl': imageUrl,
    'imageAsset': imageAsset,
    'audioUrl': audioUrl,
    'playlistUrl': playlistUrl,
    'videoUrl': videoUrl,
    'videoSource': videoSource?.name,
    'mediaType': mediaType.name,
    if (publishedAt != null) 'publishedAt': publishedAt,
    'subItems': subItems?.map((s) => s.toJson()).toList(),
    'subSections': subSections?.map((s) => s.toJson()).toList(),
  };
}

// ══════════════════════════════════════════════════════
// نموذج العنصر الفرعي
// ══════════════════════════════════════════════════════

class RecitationSubItem {
  final String title;
  final String subtitle;
  final String emoji;
  final String audioUrl;
  final String? imageUrl;
  final int? durationSeconds;
  final bool isLive;

  // حقول الفيديو
  final String? videoUrl;
  final VideoSource? videoSource;
  final MediaType mediaType;
  final String? publishedAt;

  const RecitationSubItem({
    required this.title,
    required this.subtitle,
    required this.emoji,
    required this.audioUrl,
    this.imageUrl,
    this.durationSeconds,
    this.isLive = false,
    this.videoUrl,
    this.videoSource,
    this.mediaType = MediaType.audio,
    this.publishedAt,
  });

  DateTime? get publishedDate =>
      publishedAt == null ? null : DateTime.tryParse(publishedAt!);

  bool get hasVideo => videoUrl != null && videoUrl!.isNotEmpty;
  bool get hasAudio => audioUrl.isNotEmpty;
  bool get hasPlayableAudio =>
      hasAudio && !isYouTube && !isVideoOnly;

  bool get isVideoOnly => mediaType == MediaType.video;
  bool get isYouTube => videoSource == VideoSource.youtube;
  bool get isDirectVideo => videoSource == VideoSource.direct;
  bool get isTikTok => videoSource == VideoSource.tiktok;

  String get bestPlayUrl {
    if (hasVideo) return videoUrl!;
    return audioUrl;
  }

  String get mediaEmoji {
    if (isVideoOnly) return '🎬';
    if (hasVideo) return '🎙️';
    return emoji;
  }

  String get durationStr {
    if (durationSeconds == null) return '';
    final m = (durationSeconds! ~/ 60).toString().padLeft(2, '0');
    final s = (durationSeconds! % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  factory RecitationSubItem.fromJson(Map<String, dynamic> json) {
    final audioUrl = _str(json['audioUrl']);
    final rawVideoUrl = _strOrNull(json['videoUrl']);
    final isYt = _isYouTubeUrl(rawVideoUrl) || _isYouTubeUrl(audioUrl);
    final effectiveVideoUrl =
        rawVideoUrl ?? (isYt && audioUrl.isNotEmpty ? audioUrl : null);
    final videoSource =
        isYt ? VideoSource.youtube : _parseVideoSource(json['videoSource']);

    return RecitationSubItem(
      title: _str(json['title']),
      subtitle: _str(json['subtitle']),
      emoji: _str(json['emoji']),
      audioUrl: isYt ? '' : audioUrl,
      imageUrl:
          sanitizeImageUrl(_strOrNull(json['imageUrl'])) ??
          youtubeThumbnailUrl(effectiveVideoUrl),
      durationSeconds: json['durationSeconds'] == null
          ? null
          : (json['durationSeconds'] is int
          ? json['durationSeconds']
          : int.tryParse(json['durationSeconds'].toString())),
      isLive: json['isLive'] == true,
      videoUrl: effectiveVideoUrl,
      videoSource: videoSource,
      mediaType: isYt ? MediaType.video : _parseMediaType(json['mediaType']),
      publishedAt: _strOrNull(json['publishedAt']),
    );
  }

  Map<String, dynamic> toJson() => {
    'title': title,
    'subtitle': subtitle,
    'emoji': emoji,
    'audioUrl': audioUrl,
    'imageUrl': imageUrl,
    'durationSeconds': durationSeconds,
    if (isLive) 'isLive': true,
    'videoUrl': videoUrl,
    'videoSource': videoSource?.name,
    'mediaType': mediaType.name,
    if (publishedAt != null) 'publishedAt': publishedAt,
  };

}

// ══════════════════════════════════════════════════════
// دوال مساعدة مشتركة
// ══════════════════════════════════════════════════════

String _str(dynamic value, {String fallback = ''}) {
  if (value == null) return fallback;
  return value.toString();
}

String? _strOrNull(dynamic value) {
  if (value == null) return null;
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

bool _isYouTubeUrl(String? url) {
  if (url == null || url.isEmpty) return false;
  final lower = url.toLowerCase();
  return lower.contains('youtube.com') || lower.contains('youtu.be');
}

/// ينظّف روابط الصور من علامات الاقتباس الزائدة، يستبدل روابط hozifa460 الميتة
/// بصور موثقة أو null، ويرفض أي رابط لا يبدأ بـ https://.
String? sanitizeImageUrl(String? rawUrl) {
  if (rawUrl == null) return null;
  var cleaned = rawUrl.trim();
  while (cleaned.isNotEmpty &&
      (cleaned.startsWith("'") || cleaned.startsWith('"'))) {
    cleaned = cleaned.substring(1).trimLeft();
  }
  while (cleaned.isNotEmpty &&
      (cleaned.endsWith("'") || cleaned.endsWith('"'))) {
    cleaned = cleaned.substring(0, cleaned.length - 1).trimRight();
  }
  if (cleaned.isEmpty) return null;

  final lower = cleaned.toLowerCase();
  if (lower.contains('hozifa460')) {
    if (lower.contains('abd_elbaset')) {
      return 'https://ar.assabile.com/media/portraits/2-200.webp';
    }
    if (lower.contains('menshaw')) {
      return 'https://ar.assabile.com/media/portraits/3-200.webp';
    }
    if (lower.contains('alhosary')) {
      return 'https://ar.assabile.com/media/portraits/27-200.webp';
    }
    if (lower.contains('mshary') || lower.contains('alefasy')) {
      return 'https://ar.assabile.com/media/portraits/1-200.webp';
    }
    if (lower.contains('maher')) {
      return 'https://ar.assabile.com/media/portraits/33-200.webp';
    }
    if (lower.contains('shuraim') || lower.contains('sherim')) {
      return 'https://ar.assabile.com/media/portraits/11-200.webp';
    }
    if (lower.contains('ajamy')) {
      return 'https://ar.assabile.com/media/portraits/13-200.webp';
    }
    if (lower.contains('dosari')) {
      return 'https://ar.assabile.com/media/portraits/52-200.webp';
    }
    return null;
  }

  if (!cleaned.startsWith('https://')) return null;
  return cleaned;
}

List<T> _parseList<T>(dynamic raw, T Function(dynamic) mapper) {
  if (raw is! List) return const [];
  return raw.map(mapper).toList();
}

List<Color> _parseColors(dynamic raw) {
  if (raw is! List || raw.isEmpty) {
    return const [Color(0xFF1F2937), Color(0xFF374151)];
  }

  return raw.map<Color>((e) {
    if (e is int) return Color(e);
    return _tryParseColor(e.toString()) ?? const Color(0xFF1F2937);
  }).toList();
}

Color? _tryParseColor(String value) {
  try {
    var hex = value.trim().toUpperCase();
    hex = hex.replaceAll('#', '').replaceAll('0X', '');

    if (hex.length == 6) {
      hex = 'FF$hex';
    }
    if (hex.length != 8) return null;
    return Color(int.parse(hex, radix: 16));
  } catch (_) {
    return null;
  }
}

VideoSource? _parseVideoSource(dynamic value) {
  switch ((value ?? '').toString().toLowerCase()) {
    case 'direct':
      return VideoSource.direct;
    case 'youtube':
      return VideoSource.youtube;
    case 'tiktok':
      return VideoSource.tiktok;
    default:
      return null;
  }
}

/// ✅ كشف تلقائي لنوع الفيديو من الرابط
VideoSource detectVideoSource(String? url) {
  if (url == null || url.isEmpty) return VideoSource.direct;

  final lower = url.toLowerCase();

  if (lower.contains('youtube.com') ||
      lower.contains('youtu.be') ||
      lower.contains('youtube')) {
    return VideoSource.youtube;
  }

  if (lower.contains('tiktok.com') ||
      lower.contains('vm.tiktok') ||
      lower.contains('vt.tiktok')) {
    return VideoSource.tiktok;
  }

  return VideoSource.direct;
}

MediaType _parseMediaType(dynamic value) {
  switch ((value ?? '').toString().toLowerCase()) {
    case 'video':
      return MediaType.video;
    case 'both':
      return MediaType.both;
    case 'audio':
    default:
      return MediaType.audio;
  }
}

/// رابط الصورة المصغرة عالية الدقة من يوتيوب (1280x720 بنسبة 16:9 بدون فراغات سوداء).
String youtubeHdThumbnail(String videoId) =>
    'https://i.ytimg.com/vi/$videoId/hq720.jpg';

/// رابط الصورة الاحتياطية من يوتيوب (320x180 بنسبة 16:9 بدون فراغات سوداء ومضمونة لكل فيديو).
String youtubeFallbackThumbnail(String videoId) =>
    'https://i.ytimg.com/vi/$videoId/mqdefault.jpg';

/// استخراج معرّف فيديو يوتيوب من أي رابط يوتيوب شائع.
String? extractYouTubeIdFromUrl(String? url) {
  if (url == null || url.trim().isEmpty) return null;
  final trimmed = url.trim();
  final uri = Uri.tryParse(trimmed);
  String? id;
  if (uri != null) {
    final host = uri.host.toLowerCase();
    if (host.contains('youtu.be')) {
      id = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : null;
    } else if (host.contains('youtube.com') ||
        host.contains('youtube-nocookie.com')) {
      id = uri.queryParameters['v'];
      if ((id == null || id.isEmpty) && uri.pathSegments.length >= 2) {
        final seg = uri.pathSegments.first.toLowerCase();
        if (seg == 'shorts' || seg == 'embed' || seg == 'live' || seg == 'v') {
          id = uri.pathSegments[1];
        }
      }
    } else if (host.contains('ytimg.com')) {
      final viIdx = uri.pathSegments.indexOf('vi');
      if (viIdx >= 0 && viIdx + 1 < uri.pathSegments.length) {
        id = uri.pathSegments[viIdx + 1];
      }
    }
  }
  if (id != null && RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(id)) {
    return id;
  }
  final regMatch = RegExp(
    r'(?:v=|youtu\.be/|youtube\.com/(?:shorts|live|embed|v)/|ytimg\.com/vi/)([A-Za-z0-9_-]{11})',
    caseSensitive: false,
  ).firstMatch(trimmed);
  return regMatch?.group(1);
}

/// يولد رابط الصورة الرسمية من يوتيوب (16:9 HD بدون شريطين أسودين) عند غيابها من JSON.
String? youtubeThumbnailUrl(String? url) {
  if (url == null ||
      url.trim().isEmpty ||
      detectVideoSource(url) != VideoSource.youtube) {
    return null;
  }

  final id = extractYouTubeIdFromUrl(url);
  if (id == null) return null;
  return youtubeHdThumbnail(id);
}

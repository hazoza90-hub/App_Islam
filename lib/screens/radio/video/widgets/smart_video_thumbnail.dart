// lib/screens/radio/video/widgets/smart_video_thumbnail.dart

import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_thumbnail/video_thumbnail.dart';
import '../../models/recitation_models.dart';
import '../../widgets/cached_image_widget.dart';
import '../services/video_download_service.dart';

// كاش في الذاكرة فقط للصور المصغرة المولّدة محلياً
class ThumbnailMemoryCache {
  static final ThumbnailMemoryCache _instance =
      ThumbnailMemoryCache._internal();
  factory ThumbnailMemoryCache() => _instance;
  ThumbnailMemoryCache._internal();

  static const int _maxEntries = 30;
  final Map<String, Uint8List> _cache = {};
  final List<String> _accessOrder = [];

  Uint8List? get(String url) {
    if (!_cache.containsKey(url)) return null;
    _accessOrder.remove(url);
    _accessOrder.add(url);
    return _cache[url];
  }

  void set(String url, Uint8List bytes) {
    if (_cache.containsKey(url)) {
      _accessOrder.remove(url);
    } else if (_cache.length >= _maxEntries) {
      final oldest = _accessOrder.removeAt(0);
      _cache.remove(oldest);
    }
    _cache[url] = bytes;
    _accessOrder.add(url);
  }

  bool has(String url) => _cache.containsKey(url);

  void clear() {
    _cache.clear();
    _accessOrder.clear();
    debugPrint('🗑️ ThumbnailMemoryCache: cleared');
  }

  int get count => _cache.length;
}

class SmartVideoThumbnail extends StatefulWidget {
  final String? imageUrl;
  final String? videoUrl;
  final String emoji;
  final Color primary;
  final double size;
  final double? width;
  final double? height;
  final BorderRadius borderRadius;
  final BoxFit fit;

  const SmartVideoThumbnail({
    super.key,
    required this.imageUrl,
    required this.videoUrl,
    required this.emoji,
    required this.primary,
    required this.size,
    this.width,
    this.height,
    required this.borderRadius,
    this.fit = BoxFit.cover,
  });

  @visibleForTesting
  static String? extractYouTubeId(String url) => extractYouTubeIdFromUrl(url);

  /// يُسمح بتوليد thumbnail فقط للملفات المحملة محلياً على الجهاز.
  /// ممنوع تماماً استدعاء VideoThumbnail على روابط http/https لتجنب سحب MBs لكل بطاقة.
  @visibleForTesting
  static bool shouldGenerateThumbnail({
    required String? videoUrl,
    required String? localPath,
    bool Function(String path)? fileExists,
  }) {
    final trimmed = videoUrl?.trim() ?? '';
    if (trimmed.isEmpty) return false;
    if (extractYouTubeId(trimmed) != null) return false;

    final exists = fileExists ?? (p) => File(p).existsSync();
    final isHttp =
        trimmed.startsWith('http://') || trimmed.startsWith('https://');
    if (isHttp) {
      return localPath != null && localPath.isNotEmpty && exists(localPath);
    }
    return exists(trimmed);
  }

  @override
  State<SmartVideoThumbnail> createState() => _SmartVideoThumbnailState();
}

class _SmartVideoThumbnailState extends State<SmartVideoThumbnail> {
  Uint8List? _thumbBytes;
  String? _youtubeThumbUrl;
  String? _youtubeFallbackUrl;
  bool _generating = false;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant SmartVideoThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl ||
        oldWidget.videoUrl != widget.videoUrl) {
      _thumbBytes = null;
      _youtubeThumbUrl = null;
      _youtubeFallbackUrl = null;
      _generating = false;
      _resolve();
    }
  }

  void _resolve() {
    final url = widget.videoUrl?.trim();
    final ytId =
        (url != null && url.isNotEmpty)
            ? SmartVideoThumbnail.extractYouTubeId(url)
            : (widget.imageUrl != null
                ? SmartVideoThumbnail.extractYouTubeId(widget.imageUrl!)
                : null);

    if (ytId != null) {
      _youtubeThumbUrl = youtubeHdThumbnail(ytId);
      _youtubeFallbackUrl = youtubeFallbackThumbnail(ytId);
      return;
    }

    // 1. imageUrl يدوي صالح لغير يوتيوب
    if (CachedImageWidget.isValidImageUrl(widget.imageUrl)) return;

    if (url == null || url.isEmpty) return;

    // 2. لا نولّد thumbnail عبر الشبكة أبداً — فقط إذا كان الفيديو محمّلاً محلياً
    final localPath = _getLocalPath(url);
    if (!SmartVideoThumbnail.shouldGenerateThumbnail(
      videoUrl: url,
      localPath: localPath,
    )) {
      return;
    }

    final resolvedLocal = localPath ?? url;
    final cached = ThumbnailMemoryCache().get(url);
    if (cached != null) {
      _thumbBytes = cached;
      return;
    }

    _generateFromLocal(url, resolvedLocal);
  }

  Future<void> _generateFromLocal(String cacheKey, String localFilePath) async {
    if (_generating) return;
    _generating = true;

    try {
      final bytes = await VideoThumbnail.thumbnailData(
        video: localFilePath,
        imageFormat: ImageFormat.JPEG,
        maxWidth: 480,
        quality: 85,
        timeMs: 3000,
      );

      if (bytes != null && bytes.isNotEmpty) {
        ThumbnailMemoryCache().set(cacheKey, bytes);
        if (mounted && widget.videoUrl?.trim() == cacheKey) {
          setState(() => _thumbBytes = bytes);
        }
      }
    } catch (_) {
    } finally {
      _generating = false;
    }
  }

  String? _getLocalPath(String videoUrl) {
    try {
      final isHttp =
          videoUrl.startsWith('http://') || videoUrl.startsWith('https://');
      if (!isHttp && File(videoUrl).existsSync()) {
        return videoUrl;
      }
      final videoId = VideoDownloadService.videoIdFromUrl(videoUrl);
      final dl = Provider.of<VideoDownloadService>(context, listen: false);
      final path = dl.getLocalPath(videoId);
      if (path != null && File(path).existsSync()) return path;
    } catch (_) {}
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.width ?? widget.size;
    final h = widget.height ?? widget.size;

    // ترقية أي hqdefault مخزن سابقاً إلى hq720 مع fallback إلى mqdefault لإزالة الفراغات السوداء
    String? displayUrl = _youtubeThumbUrl;
    String? fallbackUrl = _youtubeFallbackUrl;

    if (displayUrl == null && CachedImageWidget.isValidImageUrl(widget.imageUrl)) {
      displayUrl = widget.imageUrl!.trim();
    }

    if (displayUrl != null && displayUrl.isNotEmpty) {
      return CachedImageWidget(
        imageUrl: displayUrl,
        fallbackImageUrl: fallbackUrl,
        width: w,
        height: h,
        borderRadius: widget.borderRadius,
        fit: widget.fit,
        placeholder: _fallback(w, h),
        errorWidget: _fallback(w, h),
      );
    }

    // صورة مصغرة مولدة من ملف محلي فقط
    if (_thumbBytes != null) {
      return ClipRRect(
        borderRadius: widget.borderRadius,
        child: Image.memory(
          _thumbBytes!,
          width: w,
          height: h,
          fit: widget.fit,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => _fallback(w, h),
        ),
      );
    }

    // بطاقة بوستر أنيقة وفورية (0 بايت شبكة)
    return _fallback(w, h);
  }

  Widget _fallback(double w, double h) {
    final shortest = w < h ? w : h;
    return Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [
            widget.primary.withValues(alpha: 0.34),
            widget.primary.withValues(alpha: 0.14),
            const Color(0xFF0F172A).withValues(alpha: 0.85),
          ],
        ),
        borderRadius: widget.borderRadius,
        border: Border.all(
          color: widget.primary.withValues(alpha: 0.25),
          width: 1,
        ),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: shortest * 0.58,
            height: shortest * 0.58,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.primary.withValues(alpha: 0.16),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.emoji.isNotEmpty ? widget.emoji : '🎥',
                style: TextStyle(fontSize: (shortest * 0.32).clamp(18, 34)),
              ),
              const SizedBox(height: 3),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  color: Colors.white.withValues(alpha: 0.9),
                  size: 14,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

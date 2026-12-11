// lib/screens/radio/widgets/cached_image_widget.dart

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

class CachedImageWidget extends StatelessWidget {
  final String? imageUrl;
  final String? imageAsset;
  final double? width;
  final double? height;
  final BoxFit fit;
  final AlignmentGeometry alignment;
  final BorderRadius? borderRadius;
  final Widget? placeholder;
  final Widget? errorWidget;

  static final CacheManager radioCacheManager = CacheManager(
    Config(
      'radioCachedImages_v1',
      stalePeriod: const Duration(days: 30),
      maxNrOfCacheObjects: 500,
    ),
  );

  const CachedImageWidget({
    super.key,
    this.imageUrl,
    this.imageAsset,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.borderRadius,
    this.placeholder,
    this.errorWidget,
  });

  /// اختصار سريع - بدل Image.network في أي مكان
  const CachedImageWidget.network(
    String url, {
    super.key,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.borderRadius,
    this.placeholder,
    this.errorWidget,
    this.imageAsset,
  }) : imageUrl = url;

  /// التحقق الفوري من صلاحية رابط الصورة ورفض الروابط الميتة قبل أي طلب شبكة.
  static bool isValidImageUrl(String? url) {
    final trimmed = url?.trim();
    if (trimmed == null || trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      return false;
    }
    if (lower.contains('hozifa460')) return false;
    final uri = Uri.tryParse(trimmed);
    return uri != null && uri.host.isNotEmpty;
  }

  /// حساب أبعاد فك التشفير في الذاكرة لتقليل استهلاك RAM وتسريع العرض.
  static int? computeMemCacheDimension(
    double? logicalSize,
    double devicePixelRatio,
  ) {
    if (logicalSize == null || !logicalSize.isFinite || logicalSize <= 0) {
      return null;
    }
    final safeDpr =
        devicePixelRatio.isFinite && devicePixelRatio > 0
            ? devicePixelRatio
            : 2.0;
    final maxCap = logicalSize <= 72 ? 220 : 400;
    return (logicalSize * safeDpr).round().clamp(48, maxCap);
  }

  @override
  Widget build(BuildContext context) {
    Widget content = _buildContent(context);

    if (borderRadius != null) {
      content = ClipRRect(
        borderRadius: borderRadius!,
        child: content,
      );
    }

    return content;
  }

  Widget _buildContent(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    int? memW = computeMemCacheDimension(width, dpr);
    final int? memH = computeMemCacheDimension(height, dpr);
    if (memW == null && memH == null) {
      memW = 400;
    }

    // 1. Asset
    if (imageAsset != null && imageAsset!.isNotEmpty) {
      return Image.asset(
        imageAsset!,
        width: width,
        height: height,
        fit: fit,
        alignment: alignment,
        cacheWidth: memW,
        cacheHeight: memH,
        errorBuilder: (_, _, _) => _buildError(),
      );
    }

    // 2. Network with immediate invalid/dead-host filtering
    if (!isValidImageUrl(imageUrl)) {
      return _buildError();
    }

    final resolvedAlignment = alignment.resolve(
      Directionality.maybeOf(context) ?? TextDirection.rtl,
    );

    return CachedNetworkImage(
      imageUrl: imageUrl!.trim(),
      cacheManager: radioCacheManager,
      width: width,
      height: height,
      fit: fit,
      alignment: resolvedAlignment,
      memCacheWidth: memW,
      memCacheHeight: memH,
      fadeInDuration: const Duration(milliseconds: 120),
      fadeOutDuration: const Duration(milliseconds: 80),
      filterQuality: FilterQuality.low,
      httpHeaders: const {'User-Agent': 'Mozilla/5.0'},
      placeholder: (_, _) => _buildPlaceholder(),
      errorWidget: (_, _, _) => _buildError(),
    );
  }

  Widget _buildPlaceholder() {
    return placeholder ??
        SizedBox(
          width: width,
          height: height,
          child: const Center(
            child: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 1.5,
                color: Colors.white38,
              ),
            ),
          ),
        );
  }

  Widget _buildError() {
    return errorWidget ??
        SizedBox(
          width: width,
          height: height,
          child: const Center(
            child: Icon(
              Icons.image_not_supported_outlined,
              color: Colors.white24,
              size: 24,
            ),
          ),
        );
  }
}

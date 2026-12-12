// lib/screens/radio/widgets/cached_image_widget.dart

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

class CachedImageWidget extends StatelessWidget {
  final String? imageUrl;
  final String? fallbackImageUrl;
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
    this.fallbackImageUrl,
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
    this.fallbackImageUrl,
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

  /// حساب عرض فك التشفير في الذاكرة فقط (بدون memCacheHeight لتجنب تشويه نسبة العرض إلى الارتفاع).
  /// السقف يصل إلى 1080px للحفاظ على جودة حادة وممتازة، وعند غياب العرض المحدد يُرجع null.
  static int? computeMemCacheDimension(
    double? logicalWidth,
    double devicePixelRatio,
  ) {
    if (logicalWidth == null || !logicalWidth.isFinite || logicalWidth <= 0) {
      return null;
    }
    final safeDpr =
        devicePixelRatio.isFinite && devicePixelRatio > 0
            ? devicePixelRatio
            : 2.0;
    return (logicalWidth * safeDpr).round().clamp(240, 1080);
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
    final int? memW = computeMemCacheDimension(width, dpr);

    // 1. Asset
    if (imageAsset != null && imageAsset!.isNotEmpty) {
      return Image.asset(
        imageAsset!,
        width: width,
        height: height,
        fit: fit,
        alignment: alignment,
        cacheWidth: memW,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _buildError(),
      );
    }

    final primaryUrl = imageUrl?.trim();
    final fallbackUrl = fallbackImageUrl?.trim();
    final hasPrimary = isValidImageUrl(primaryUrl);
    final hasFallback =
        isValidImageUrl(fallbackUrl) && fallbackUrl != primaryUrl;

    // 2. Network with immediate invalid/dead-host filtering + fallback support
    if (!hasPrimary) {
      if (hasFallback) {
        return _buildNetworkImage(
          context,
          url: fallbackUrl!,
          memWidth: memW,
          nextFallbackUrl: null,
        );
      }
      return _buildError();
    }

    return _buildNetworkImage(
      context,
      url: primaryUrl!,
      memWidth: memW,
      nextFallbackUrl: hasFallback ? fallbackUrl : null,
    );
  }

  Widget _buildNetworkImage(
    BuildContext context, {
    required String url,
    required int? memWidth,
    required String? nextFallbackUrl,
  }) {
    final resolvedAlignment = alignment.resolve(
      Directionality.maybeOf(context) ?? TextDirection.rtl,
    );

    return CachedNetworkImage(
      imageUrl: url,
      cacheManager: radioCacheManager,
      width: width,
      height: height,
      fit: fit,
      alignment: resolvedAlignment,
      memCacheWidth: memWidth,
      fadeInDuration: const Duration(milliseconds: 120),
      fadeOutDuration: const Duration(milliseconds: 80),
      filterQuality: FilterQuality.medium,
      httpHeaders: const {'User-Agent': 'Mozilla/5.0'},
      placeholder: (_, _) => _buildPlaceholder(),
      errorWidget: (_, _, _) {
        if (nextFallbackUrl != null) {
          return _buildNetworkImage(
            context,
            url: nextFallbackUrl,
            memWidth: memWidth,
            nextFallbackUrl: null,
          );
        }
        return _buildError();
      },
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

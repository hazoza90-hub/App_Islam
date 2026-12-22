// lib/screens/radio/services/redirect_url_cache.dart

import 'package:flutter/foundation.dart';

class _CachedRedirect {
  final String resolvedUrl;
  final DateTime cachedAt;

  const _CachedRedirect({
    required this.resolvedUrl,
    required this.cachedAt,
  });
}

/// Pure in-memory 45-minute cache for resolved HTTP 302 redirects
/// (primarily `archive.org/download/...` -> `dn*.archive.org/...`).
///
/// Entries are never persisted to disk and are automatically evicted on expiry
/// or invalidated immediately whenever playback using the cached URL fails,
/// so callers seamlessly fall back to the original URL.
class RedirectUrlCache {
  static final RedirectUrlCache _instance = RedirectUrlCache._internal();
  factory RedirectUrlCache() => _instance;
  RedirectUrlCache._internal();

  static const Duration defaultTtl = Duration(minutes: 45);
  static const int maxEntries = 128;

  final Map<String, _CachedRedirect> _entries = <String, _CachedRedirect>{};
  Duration _ttl = defaultTtl;
  DateTime Function() _clock = DateTime.now;

  @visibleForTesting
  int get length => _entries.length;

  @visibleForTesting
  void configureForTest({
    Duration? ttl,
    DateTime Function()? clock,
  }) {
    if (ttl != null) _ttl = ttl;
    if (clock != null) _clock = clock;
  }

  @visibleForTesting
  void resetForTesting() {
    _entries.clear();
    _ttl = defaultTtl;
    _clock = DateTime.now;
  }

  /// Returns true for HTTP/HTTPS URLs known to issue slow 302 redirects
  /// (currently `archive.org` `/download/` and `/stream/` endpoints).
  static bool isCacheableRedirectSource(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    final isArchiveHost = host == 'archive.org' || host == 'www.archive.org';
    if (!isArchiveHost) return false;
    final path = uri.path.toLowerCase();
    return path.startsWith('/download/') || path.startsWith('/stream/');
  }

  static bool _isValidHttpUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return false;
    final scheme = uri.scheme.toLowerCase();
    return (scheme == 'http' || scheme == 'https') && uri.host.isNotEmpty;
  }

  /// Returns the cached resolved URL if still within TTL, else null.
  String? getCached(String originalUrl) {
    final key = originalUrl.trim();
    if (key.isEmpty) return null;
    final entry = _entries[key];
    if (entry == null) return null;

    if (_clock().difference(entry.cachedAt) >= _ttl) {
      _entries.remove(key);
      return null;
    }

    // Touch LRU order.
    _entries.remove(key);
    _entries[key] = entry;
    return entry.resolvedUrl;
  }

  /// Returns the cached redirect target if fresh, otherwise [originalUrl].
  String resolveForRequest(String originalUrl) {
    if (!isCacheableRedirectSource(originalUrl)) return originalUrl;
    return getCached(originalUrl) ?? originalUrl;
  }

  /// Stores a resolved redirect target in RAM for [defaultTtl].
  void put(String originalUrl, String resolvedUrl) {
    final key = originalUrl.trim();
    final target = resolvedUrl.trim();
    if (!isCacheableRedirectSource(key)) return;
    if (!_isValidHttpUrl(target)) return;
    if (key == target) return;

    _entries.remove(key);
    _entries[key] = _CachedRedirect(
      resolvedUrl: target,
      cachedAt: _clock(),
    );

    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  /// Removes any cached redirect for [originalUrl] so the next attempt goes
  /// back to the original URL.
  void invalidate(String originalUrl) {
    _entries.remove(originalUrl.trim());
  }

  /// Invalidates only if the cached entry currently matches [attemptedUrl].
  void invalidateIfMatches(String originalUrl, String attemptedUrl) {
    final key = originalUrl.trim();
    final entry = _entries[key];
    if (entry != null && entry.resolvedUrl == attemptedUrl.trim()) {
      _entries.remove(key);
    }
  }

  void clear() {
    _entries.clear();
  }
}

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

class _ParsedArchiveSource {
  final String itemId;
  final String relativePath;
  final String suffix; // query + fragment, if any

  const _ParsedArchiveSource({
    required this.itemId,
    required this.relativePath,
    required this.suffix,
  });
}

/// Pure in-memory 45-minute cache for resolved HTTP 302 redirects
/// (primarily `archive.org/download/<item>/<file>` -> `dn*.archive.org/0/items/<item>/<file>`).
///
/// Caches both exact URLs and `archive.org` item-level node prefixes so sibling
/// episodes/surahs from the same item skip the 2-7s 302 hop immediately.
/// Entries are never persisted to disk and are automatically evicted on expiry
/// or invalidated immediately whenever playback using the cached URL fails,
/// so callers seamlessly fall back to the original URL.
class RedirectUrlCache {
  static final RedirectUrlCache _instance = RedirectUrlCache._internal();
  factory RedirectUrlCache() => _instance;
  RedirectUrlCache._internal();

  static const Duration defaultTtl = Duration(minutes: 45);
  static const int maxEntries = 128;
  static const int maxItemPrefixes = 64;

  final Map<String, _CachedRedirect> _entries = <String, _CachedRedirect>{};
  final Map<String, _CachedRedirect> _itemPrefixes =
      <String, _CachedRedirect>{};
  Duration _ttl = defaultTtl;
  DateTime Function() _clock = DateTime.now;

  @visibleForTesting
  int get length => _entries.length;

  @visibleForTesting
  int get itemPrefixCount => _itemPrefixes.length;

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
    _itemPrefixes.clear();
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

  static _ParsedArchiveSource? _parseArchiveSource(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    final host = uri.host.toLowerCase();
    if (host != 'archive.org' && host != 'www.archive.org') return null;

    final path = uri.path;
    final lower = path.toLowerCase();
    String rest;
    if (lower.startsWith('/download/')) {
      rest = path.substring('/download/'.length);
    } else if (lower.startsWith('/stream/')) {
      rest = path.substring('/stream/'.length);
    } else {
      return null;
    }

    final slashIdx = rest.indexOf('/');
    if (slashIdx <= 0 || slashIdx >= rest.length - 1) return null;
    final itemId = rest.substring(0, slashIdx);
    final relativePath = rest.substring(slashIdx + 1);
    final query = uri.hasQuery ? '?${uri.query}' : '';
    final fragment = uri.hasFragment ? '#${uri.fragment}' : '';
    return _ParsedArchiveSource(
      itemId: itemId,
      relativePath: relativePath,
      suffix: '$query$fragment',
    );
  }

  static String? _extractArchiveItemPrefix(String resolvedUrl, String itemId) {
    final uri = Uri.tryParse(resolvedUrl.trim());
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    final host = uri.host.toLowerCase();
    if (!host.endsWith('.archive.org')) return null;

    final path = uri.path;
    final marker = '/items/$itemId/';
    final idx = path.indexOf(marker);
    if (idx < 0) return null;
    final prefixPath = path.substring(0, idx + marker.length);
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '$scheme://${uri.host}$port$prefixPath';
  }

  /// Returns the cached resolved URL if still within TTL (checking exact URL
  /// first, then item-level `dn*.archive.org` prefix), else null.
  String? getCached(String originalUrl) {
    final key = originalUrl.trim();
    if (key.isEmpty) return null;
    final now = _clock();

    final entry = _entries[key];
    if (entry != null) {
      if (now.difference(entry.cachedAt) >= _ttl) {
        _entries.remove(key);
      } else {
        // Touch LRU order.
        _entries.remove(key);
        _entries[key] = entry;
        return entry.resolvedUrl;
      }
    }

    final parsed = _parseArchiveSource(key);
    if (parsed == null) return null;
    final prefixEntry = _itemPrefixes[parsed.itemId];
    if (prefixEntry == null) return null;
    if (now.difference(prefixEntry.cachedAt) >= _ttl) {
      _itemPrefixes.remove(parsed.itemId);
      return null;
    }

    // Touch LRU order.
    _itemPrefixes.remove(parsed.itemId);
    _itemPrefixes[parsed.itemId] = prefixEntry;
    return '${prefixEntry.resolvedUrl}${parsed.relativePath}${parsed.suffix}';
  }

  /// Returns the cached redirect target if fresh, otherwise [originalUrl].
  String resolveForRequest(String originalUrl) {
    if (!isCacheableRedirectSource(originalUrl)) return originalUrl;
    return getCached(originalUrl) ?? originalUrl;
  }

  /// Stores a resolved redirect target (and its archive.org item prefix, if
  /// applicable) in RAM for [defaultTtl].
  void put(String originalUrl, String resolvedUrl) {
    final key = originalUrl.trim();
    final target = resolvedUrl.trim();
    if (!isCacheableRedirectSource(key)) return;
    if (!_isValidHttpUrl(target)) return;
    if (key == target) return;

    final now = _clock();
    _entries.remove(key);
    _entries[key] = _CachedRedirect(resolvedUrl: target, cachedAt: now);
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }

    final parsed = _parseArchiveSource(key);
    if (parsed != null) {
      final prefix = _extractArchiveItemPrefix(target, parsed.itemId);
      if (prefix != null) {
        _itemPrefixes.remove(parsed.itemId);
        _itemPrefixes[parsed.itemId] = _CachedRedirect(
          resolvedUrl: prefix,
          cachedAt: now,
        );
        while (_itemPrefixes.length > maxItemPrefixes) {
          _itemPrefixes.remove(_itemPrefixes.keys.first);
        }
      }
    }
  }

  /// Removes any cached redirect for [originalUrl] (and its item prefix) so
  /// the next attempt goes back to the original URL.
  void invalidate(String originalUrl) {
    final key = originalUrl.trim();
    _entries.remove(key);
    final parsed = _parseArchiveSource(key);
    if (parsed != null) {
      _itemPrefixes.remove(parsed.itemId);
    }
  }

  /// Invalidates only if the cached exact entry or reconstructed item-prefix
  /// URL currently matches [attemptedUrl].
  void invalidateIfMatches(String originalUrl, String attemptedUrl) {
    final key = originalUrl.trim();
    final attempted = attemptedUrl.trim();
    final entry = _entries[key];
    if (entry != null && entry.resolvedUrl == attempted) {
      _entries.remove(key);
    }
    final parsed = _parseArchiveSource(key);
    if (parsed != null) {
      final prefixEntry = _itemPrefixes[parsed.itemId];
      if (prefixEntry != null &&
          '${prefixEntry.resolvedUrl}${parsed.relativePath}${parsed.suffix}' ==
              attempted) {
        _itemPrefixes.remove(parsed.itemId);
      }
    }
  }

  void clear() {
    _entries.clear();
    _itemPrefixes.clear();
  }
}

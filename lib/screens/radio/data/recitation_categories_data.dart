// lib/screens/radio/data/recitation_categories_data.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/recitation_models.dart';
export '../models/recitation_models.dart';
import 'radio_data.dart';

class _DecodedCacheFileEntry {
  final String fileName;
  final String filePath;
  final List<RecitationCategory> categories;
  final bool needsResave;
  final bool isListPayload;

  const _DecodedCacheFileEntry({
    required this.fileName,
    required this.filePath,
    required this.categories,
    required this.needsResave,
    required this.isListPayload,
  });
}

/// Top-level isolate worker: reads, parses, and normalizes cached category JSON
/// files completely off the UI isolate so opening Recitations never freezes.
List<_DecodedCacheFileEntry> _decodeCachedCategoryFilesWorker(
  List<String> filePaths,
) {
  final results = <_DecodedCacheFileEntry>[];
  for (final path in filePaths) {
    final name = path.split(Platform.pathSeparator).last;
    try {
      final raw = File(path).readAsStringSync();
      if (raw.trim().isEmpty) continue;
      final decoded = jsonDecode(raw);
      final cats = RecitationCategoriesData._parseJson(decoded);
      if (cats.isEmpty) continue;

      final normalizedCats = <RecitationCategory>[];
      bool idChanged = false;
      for (final orig in cats) {
        final norm = RecitationCategoriesData._normalizeLoadedCategory(orig);
        if (orig.id != norm.id) {
          idChanged = true;
        }
        normalizedCats.add(norm);
      }
      results.add(
        _DecodedCacheFileEntry(
          fileName: name,
          filePath: path,
          categories: normalizedCats,
          needsResave: idChanged,
          isListPayload: decoded is! Map,
        ),
      );
    } catch (_) {
      // Skip corrupted cache file cleanly without failing the whole batch.
    }
  }
  return results;
}

class RecitationCategoriesData {
  RecitationCategoriesData._();

  static const String _hfManifestUrl =
      'https://huggingface.co/datasets/hozifa1/Telewat_Daawa_And_Channels/resolve/main/Dawah_And_Channels/manifest.json';
  static const String _hfIndexUrl =
      'https://huggingface.co/datasets/hozifa1/Telewat_Daawa_And_Channels/resolve/main/Dawah_And_Channels/index.json';
  static const String _hfBaseUrl =
      'https://huggingface.co/datasets/hozifa1/Telewat_Daawa_And_Channels/resolve/main/Dawah_And_Channels/';
  static const String _hfYouTubeManifestUrl =
      'https://huggingface.co/datasets/hozifa1/Telewat_Daawa_And_Channels/resolve/main/Dawah_And_Channels/youtube_channels.json';
  static const String _cacheDir = 'recitations_cache';
  static const String _etagsFileName = 'etags.json';
  static const String _hfManifestCacheFileName = 'hf_manifest.json';
  static const String _hfIndexCacheFileName = 'hf_index.json';
  static const String _hfYouTubeManifestCacheFileName =
      'hf_youtube_manifest.json';
  static const String _hfYouTubeMergedFilesCacheName =
      'hf_yt_merged_files.json';
  static const Set<String> _metaCacheFiles = {
    _etagsFileName,
    _hfManifestCacheFileName,
    _hfIndexCacheFileName,
    _hfYouTubeManifestCacheFileName,
    _hfYouTubeMergedFilesCacheName,
  };
  static const int _cacheSchemaVersion = 2;
  static const String _cacheSchemaPrefsKey =
      'recitations_cache_schema_version';
  static const int _maxConcurrentRequests = 2;

  static const int _maxCategories = 500;
  static bool _backgroundSyncPaused = false;

  /// Temporarily halts background HuggingFace JSON syncing so active audio/video
  /// streaming gets full bandwidth (especially on slow connections).
  static void pauseBackgroundSync() {
    _backgroundSyncPaused = true;
  }

  /// Allows background HuggingFace JSON syncing again once media playback stops.
  static void resumeBackgroundSync() {
    _backgroundSyncPaused = false;
  }

  @visibleForTesting
  static bool get isBackgroundSyncPaused => _backgroundSyncPaused;

  // ✅ القائمة الحية - تُحدَّث واحدة واحدة
  static final List<RecitationCategory> _liveList = [];
  static final Set<String> _loadedCacheFiles = <String>{};
  static final Set<String> _loadedYouTubeCategoryIds = <String>{};
  static final Set<String> _mergedYouTubeFiles = <String>{};
  static bool _mergedYouTubeFilesLoaded = false;
  // Lazy-load catalog index: maps canonical categoryId -> remote JSON file paths.
  static final Map<String, List<String>> _catalogFilesByCategory =
      <String, List<String>>{};
  static final Map<String, _CatalogMeta> _catalogMetaByCategory =
      <String, _CatalogMeta>{};
  static final Set<String> _loadedRemoteCategories = <String>{};
  static final Map<String, Future<bool>> _inFlightCategoryLoads =
      <String, Future<bool>>{};
  static bool _catalogFetched = false;
  static bool _initialized = false;
  static bool _initializing = false;
  static Completer<void>? _initCompleter;
  static DateTime? _lastRemoteSync;
  static const Duration _remoteCooldown = Duration(minutes: 60);

  static DateTime? _lastYouTubeSync;
  static const Duration _youTubeCooldown = Duration(hours: 1);

  // ✅ Stream يُرسل كل كاتيغوري فور تحميلها
  static final StreamController<List<RecitationCategory>> _streamController =
      StreamController<List<RecitationCategory>>.broadcast();

  static Stream<List<RecitationCategory>> get stream =>
      _streamController.stream;

  // ✅ القائمة الحالية دائماً
  static List<RecitationCategory> get current => List.unmodifiable(_liveList);

  @visibleForTesting
  static void resetForTesting({
    List<RecitationCategory> categories = const [],
    bool initialized = true,
  }) {
    _liveList
      ..clear()
      ..addAll(categories);
    _loadedCacheFiles.clear();
    _loadedYouTubeCategoryIds.clear();
    _mergedYouTubeFiles.clear();
    _mergedYouTubeFilesLoaded = false;
    _catalogFilesByCategory.clear();
    _catalogMetaByCategory.clear();
    _loadedRemoteCategories.clear();
    _inFlightCategoryLoads.clear();
    _catalogFetched = false;
    _backgroundSyncPaused = false;
    _initialized = initialized;
    _initializing = false;
    _initCompleter = null;
    _lastRemoteSync = null;
    _lastYouTubeSync = null;
    if (!_streamController.isClosed) {
      _streamController.add(List.unmodifiable(_liveList));
    }
  }

  @visibleForTesting
  static void emitForTesting(List<RecitationCategory> categories) {
    _liveList
      ..clear()
      ..addAll(categories);
    if (!_streamController.isClosed) {
      _streamController.add(List.unmodifiable(_liveList));
    }
  }

  // ══════════════════════════════════════════════════════
  // البناء الأولي (فوري - من الكاش)
  // ══════════════════════════════════════════════════════
  static List<RecitationCategory> build() {
    if (_liveList.isEmpty) {
      return [_buildRecitersCategory()];
    }
    return List.unmodifiable(_liveList);
  }

  // ══════════════════════════════════════════════════════
  // التهيئة التدريجية
  // ══════════════════════════════════════════════════════
  static Future<void> initialize({bool refreshRemote = false}) async {
    if (_initialized && !refreshRemote) return;
    if (_initializing) {
      await _initCompleter?.future;
      return;
    }
    _initializing = true;
    _initCompleter = Completer<void>();

    _addCategory(_buildRecitersCategory());

    try {
      await _migrateCacheSchemaIfNeeded();
      await _loadCachedCategoriesStreaming();
      await _loadCachedYouTubeCategories();

      _initialized = true;
      _runBackgroundSync(refreshRemote);
    } finally {
      _initializing = false;
      if (!_initCompleter!.isCompleted) _initCompleter!.complete();
    }
    debugPrint('Total (Local): ${_liveList.length} categories');
  }

  /// تنظيف كاش يوتيوب القديم مرة واحدة عند ترقية التطبيق لضمان جلب التواريخ وترتيب الأحدث أولاً
  static Future<bool> _migrateCacheSchemaIfNeeded({
    Directory? cacheDirOverride,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedVersion = prefs.getInt(_cacheSchemaPrefsKey) ?? 0;
      if (savedVersion >= _cacheSchemaVersion) return false;

      final dir = cacheDirOverride ?? await _getCacheDir();
      if (await dir.exists()) {
        final entities = await dir.list().toList();
        for (final file in entities.whereType<File>()) {
          final name = file.path.split(Platform.pathSeparator).last;
          if (name == _etagsFileName ||
              name == _hfYouTubeMergedFilesCacheName ||
              name.startsWith('youtube_') ||
              name.startsWith('hf_yt_')) {
            try {
              await file.delete();
            } catch (_) {}
          }
        }
      }

      _mergedYouTubeFiles.clear();
      _mergedYouTubeFilesLoaded = false;
      _loadedYouTubeCategoryIds.clear();

      await prefs.setInt(_cacheSchemaPrefsKey, _cacheSchemaVersion);
      debugPrint(
        '🧹 Recitations cache migrated from v$savedVersion to v$_cacheSchemaVersion',
      );
      return true;
    } catch (e) {
      debugPrint('⚠️ Cache schema migration skipped: $e');
      return false;
    }
  }

  @visibleForTesting
  static Future<bool> migrateCacheSchemaForTest({
    required Directory cacheDir,
  }) => _migrateCacheSchemaIfNeeded(cacheDirOverride: cacheDir);

  // ══════════════════════════════════════════════════════
  // المزامنة الكسولة (Lazy Catalog Sync):
  // طلب واحد صغير فقط لجلب manifest.json (أو fallback لـ index.json)
  // وعرض أسماء القنوات فوراً بدون تنزيل الـ 109 ملف في الخلفية.
  // يتم تنزيل ملفات القارئ/القناة فقط عند الضغط عليها عبر ensureCategoryLoaded().
  // ══════════════════════════════════════════════════════
  static Future<void> _runBackgroundSync(bool refreshRemote) async {
    try {
      if (_backgroundSyncPaused && !refreshRemote) {
        debugPrint('⏸️ [hf] Catalog sync deferred while media is active');
        return;
      }
      final now = DateTime.now();
      final shouldSyncCatalog =
          refreshRemote ||
          !_catalogFetched ||
          _lastRemoteSync == null ||
          now.difference(_lastRemoteSync!) > _remoteCooldown;
      if (shouldSyncCatalog) {
        _lastRemoteSync = now;
        await _syncCatalogManifestOnly(forceRefresh: refreshRemote);
      }
    } catch (e) {
      debugPrint('Catalog sync error: $e');
    }
  }

  /// Extracts canonical categoryId from a relative HuggingFace JSON path.
  @visibleForTesting
  static String categoryIdFromCatalogPath(String filePath) {
    final normalized = filePath.trim().replaceAll('\\', '/');
    if (normalized.isEmpty) return '';
    if (_isYouTubeJsonFile(normalized)) {
      return _categoryIdFromYouTubeFile(normalized);
    }
    if (normalized.contains('/')) {
      final folder = normalized.split('/').first.trim();
      if (folder.isNotEmpty) return canonicalCategoryId(folder);
    }
    final base = normalized.split('/').last.replaceAll('.json', '');
    return canonicalCategoryId(base);
  }

  /// Parses manifest.json (object map or list) or index.json (list of strings).
  @visibleForTesting
  static List<({String path, String? title, String? emoji, String? categoryId})>
  parseCatalogEntries(dynamic decoded) {
    final entries =
        <({String path, String? title, String? emoji, String? categoryId})>[];
    if (decoded is Map) {
      final files = decoded['files'];
      if (files is Map) {
        files.forEach((k, v) {
          final path = k.toString().trim();
          if (path.isEmpty) return;
          if (v is Map) {
            entries.add((
              path: path,
              title: v['title']?.toString().trim(),
              emoji: v['emoji']?.toString().trim(),
              categoryId: v['categoryId']?.toString().trim(),
            ));
          } else {
            entries.add((path: path, title: null, emoji: null, categoryId: null));
          }
        });
        return entries;
      }
      if (files is List) {
        return parseCatalogEntries(files);
      }
    }
    if (decoded is List) {
      for (final raw in decoded) {
        if (raw is String) {
          final path = raw.trim();
          if (path.isNotEmpty) {
            entries.add((path: path, title: null, emoji: null, categoryId: null));
          }
        } else if (raw is Map) {
          final path = (raw['path'] ?? raw['file'] ?? '').toString().trim();
          if (path.isNotEmpty) {
            entries.add((
              path: path,
              title: raw['title']?.toString().trim(),
              emoji: raw['emoji']?.toString().trim(),
              categoryId: raw['categoryId']?.toString().trim(),
            ));
          }
        }
      }
    }
    return entries;
  }

  static String _prettyTitleFromCategoryId(String id) {
    final cleaned = id.replaceAll('_', ' ').replaceAll('-', ' ').trim();
    if (cleaned.isEmpty) return id;
    return cleaned
        .split(RegExp(r'\s+'))
        .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  static Future<dynamic> _fetchManifestOrIndexDecoded(
    http.Client client,
    Map<String, String> etags, {
    required bool Function(bool) onEtagUpdated,
  }) async {
    // 1) Try lightweight manifest.json first.
    try {
      final manifestRes = await _fetchWithEtag(
        client: client,
        url: _hfManifestUrl,
        cacheFileName: _hfManifestCacheFileName,
        etags: etags,
        timeout: const Duration(seconds: 15),
      );
      if (manifestRes.etagUpdated) onEtagUpdated(true);
      if (manifestRes.statusCode == 200 && manifestRes.decoded != null) {
        debugPrint('📋 [hf] Loaded catalog from manifest.json (1 request)');
        return manifestRes.decoded;
      }
      if (manifestRes.statusCode == 304) {
        final cached = await _readCacheFileRaw(_hfManifestCacheFileName);
        if (cached != null && cached.trim().isNotEmpty) {
          debugPrint('📋 [hf] Catalog manifest.json unchanged (304)');
          return await compute(jsonDecode, cached);
        }
      }
    } catch (e) {
      debugPrint('ℹ️ [hf] manifest.json unavailable, falling back to index.json: $e');
    }

    // 2) Graceful fallback to existing index.json.
    final indexRes = await _fetchWithEtag(
      client: client,
      url: _hfIndexUrl,
      cacheFileName: _hfIndexCacheFileName,
      etags: etags,
      timeout: const Duration(seconds: 15),
    );
    if (indexRes.etagUpdated) onEtagUpdated(true);
    if (indexRes.statusCode == 200 && indexRes.decoded != null) {
      debugPrint('📋 [hf] Loaded catalog from index.json fallback (1 request)');
      return indexRes.decoded;
    }
    final indexRaw = await _readCacheFileRaw(_hfIndexCacheFileName);
    if (indexRaw != null && indexRaw.trim().isNotEmpty) {
      return await compute(jsonDecode, indexRaw);
    }
    final manifestRaw = await _readCacheFileRaw(_hfManifestCacheFileName);
    if (manifestRaw != null && manifestRaw.trim().isNotEmpty) {
      return await compute(jsonDecode, manifestRaw);
    }
    return null;
  }

  static Future<void> _syncCatalogManifestOnly({
    bool forceRefresh = false,
  }) async {
    final client = http.Client();
    final etags = await _loadEtags();
    var etagsModified = false;

    try {
      final decoded = await _fetchManifestOrIndexDecoded(
        client,
        etags,
        onEtagUpdated: (v) => etagsModified = etagsModified || v,
      );
      if (decoded == null) {
        debugPrint('⚠️ [hf] Neither manifest.json nor index.json available');
        return;
      }

      final entries = parseCatalogEntries(decoded);
      if (entries.isEmpty) return;

      _catalogFilesByCategory.clear();
      _catalogMetaByCategory.clear();
      if (forceRefresh) {
        _loadedRemoteCategories.clear();
      }

      for (final entry in entries) {
        final rawCatId =
            (entry.categoryId != null && entry.categoryId!.isNotEmpty)
                ? entry.categoryId!
                : categoryIdFromCatalogPath(entry.path);
        final catId = canonicalCategoryId(rawCatId);
        if (catId.isEmpty) continue;

        final list = _catalogFilesByCategory.putIfAbsent(catId, () => <String>[]);
        if (!list.contains(entry.path)) list.add(entry.path);

        final prevMeta = _catalogMetaByCategory[catId];
        final isYt = _isYouTubeJsonFile(entry.path);
        _catalogMetaByCategory[catId] = _CatalogMeta(
          title:
              (entry.title != null && entry.title!.isNotEmpty)
                  ? entry.title!
                  : (prevMeta?.title ?? _prettyTitleFromCategoryId(catId)),
          emoji:
              (entry.emoji != null && entry.emoji!.isNotEmpty)
                  ? entry.emoji!
                  : (prevMeta?.emoji ?? (isYt ? '🎥' : '🎙️')),
          isYouTubeOnly: (prevMeta?.isYouTubeOnly ?? true) && isYt,
        );
      }

      final placeholders = <RecitationCategory>[];
      _catalogFilesByCategory.forEach((catId, files) {
        final alreadyLoaded = _liveList.any((c) => c.id == catId);
        if (alreadyLoaded) return;
        final meta = _catalogMetaByCategory[catId]!;
        placeholders.add(
          RecitationCategory(
            id: catId,
            title: meta.title,
            emoji: meta.emoji,
            description:
                meta.isYouTubeOnly ? 'فيديوهات يوتيوب' : 'اضغط للتحميل',
            gradientColors:
                meta.isYouTubeOnly
                    ? const [Color(0xFF4A151B), Color(0xFF9E2A2B)]
                    : const [Color(0xFF134E4A), Color(0xFF0F766E)],
            items: const <RecitationItem>[],
          ),
        );
      });

      if (placeholders.isNotEmpty) {
        _addCategories(placeholders);
      }
      _catalogFetched = true;
      debugPrint(
        '📋 [hf] Lazy catalog ready: ${_catalogFilesByCategory.length} categories '
        '(+${placeholders.length} placeholders, 0 bulk downloads)',
      );
    } catch (e) {
      debugPrint('❌ [hf] Catalog manifest sync error: $e');
    } finally {
      if (etagsModified) {
        await _saveEtags(etags);
      }
      client.close();
    }
  }

  /// True when the category still has remote JSON files not fetched in this session
  /// (used by UI cards and detail screens for on-demand lazy loading).
  static bool hasPendingRemoteFiles(String categoryId) {
    final id = canonicalCategoryId(categoryId);
    final files = _catalogFilesByCategory[id];
    if (files == null || files.isEmpty) return false;
    return !_loadedRemoteCategories.contains(id);
  }

  /// True when a lazy on-demand download for [categoryId] is currently running.
  static bool isCategoryLoading(String categoryId) =>
      _inFlightCategoryLoads.containsKey(canonicalCategoryId(categoryId));

  /// Downloads ONLY the JSON file(s) belonging to [categoryId] on demand,
  /// caches them with ETag/304, updates [_liveList] + [stream], and returns true
  /// if the category now has loaded content.
  static Future<bool> ensureCategoryLoaded(
    String categoryId, {
    bool forceRefresh = false,
  }) {
    final id = canonicalCategoryId(categoryId);
    if (id.isEmpty) return Future<bool>.value(false);

    if (!forceRefresh && _loadedRemoteCategories.contains(id)) {
      final idx = _liveList.indexWhere((c) => c.id == id);
      return Future<bool>.value(idx >= 0 && _liveList[idx].items.isNotEmpty);
    }

    final existing = _inFlightCategoryLoads[id];
    if (existing != null) return existing;

    final future = _loadCategoryOnDemand(id, forceRefresh: forceRefresh);
    _inFlightCategoryLoads[id] = future;
    future.whenComplete(() => _inFlightCategoryLoads.remove(id));
    return future;
  }

  static Future<bool> _loadCategoryOnDemand(
    String categoryId, {
    bool forceRefresh = false,
  }) async {
    final client = http.Client();
    final etags = await _loadEtags();
    var etagsModified = false;

    try {
      if (!_catalogFetched || !_catalogFilesByCategory.containsKey(categoryId)) {
        await _syncCatalogManifestOnly(forceRefresh: forceRefresh);
      }
      final files = _catalogFilesByCategory[categoryId] ?? const <String>[];
      if (files.isEmpty) {
        final idx = _liveList.indexWhere((c) => c.id == categoryId);
        return idx >= 0 && _liveList[idx].items.isNotEmpty;
      }

      final contentFiles = files.where((f) => !_isYouTubeJsonFile(f)).toList();
      final youtubeFiles = files.where(_isYouTubeJsonFile).toList();
      var loadedAny = false;

      // 1) Load content JSON files for this category only.
      for (final fileName in contentFiles) {
        final safeName = 'hf_${fileName.replaceAll('/', '_')}';
        try {
          final res = await _fetchWithEtag(
            client: client,
            url: '$_hfBaseUrl$fileName',
            cacheFileName: safeName,
            etags: etags,
            timeout: const Duration(seconds: 25),
          );
          if (res.etagUpdated) etagsModified = true;

          if (res.statusCode == 200 && res.decoded != null) {
            final cats = _parseJson(res.decoded);
            if (cats.isNotEmpty) {
              _addCategories(cats);
              _loadedCacheFiles.add(safeName);
              loadedAny = true;
              debugPrint('✅ [hf-lazy] $safeName (+${cats.length})');
            }
          } else {
            final cached = await _loadSingleCacheFile(safeName);
            if (cached != null && cached.isNotEmpty) {
              _addCategories(cached);
              _loadedCacheFiles.add(safeName);
              loadedAny = true;
            }
          }
        } catch (e) {
          debugPrint('❌ [hf-lazy] $safeName: $e');
          final cached = await _loadSingleCacheFile(safeName);
          if (cached != null && cached.isNotEmpty) {
            _addCategories(cached);
            _loadedCacheFiles.add(safeName);
            loadedAny = true;
          }
        }
      }

      // 2) Load YouTube JSON files for this category only (batches of 2).
      for (var i = 0; i < youtubeFiles.length; i += _maxConcurrentRequests) {
        final end =
            (i + _maxConcurrentRequests < youtubeFiles.length)
                ? i + _maxConcurrentRequests
                : youtubeFiles.length;
        final batch = youtubeFiles.sublist(i, end);

        final results = await Future.wait(
          batch.map((fileName) async {
            final safeName = 'hf_yt_${fileName.replaceAll('/', '_')}';
            try {
              final res = await _fetchWithEtag(
                client: client,
                url: '$_hfBaseUrl$fileName',
                cacheFileName: safeName,
                etags: etags,
                timeout: const Duration(seconds: 25),
              );
              if (res.etagUpdated) etagsModified = true;

              if (res.statusCode == 200 && res.decoded != null) {
                final cats = _parseJson(res.decoded);
                if (cats.isNotEmpty) {
                  return (safeName: safeName, cat: cats.first);
                }
              }
              final cached = await _loadSingleCacheFile(safeName);
              if (cached != null && cached.isNotEmpty) {
                return (safeName: safeName, cat: cached.first);
              }
            } catch (e) {
              debugPrint('❌ [hf-lazy] $safeName: $e');
              final cached = await _loadSingleCacheFile(safeName);
              if (cached != null && cached.isNotEmpty) {
                return (safeName: safeName, cat: cached.first);
              }
            }
            return null;
          }),
        );

        for (final r in results) {
          if (r == null) continue;
          await _mergeYouTubeCategory(r.cat, sourceCacheFileName: r.safeName);
          _loadedCacheFiles.add(r.safeName);
          loadedAny = true;
          debugPrint('🎥 [hf-lazy] ${r.cat.id} ← ${r.safeName}');
        }
      }

      if (loadedAny) {
        _loadedRemoteCategories.add(categoryId);
      }
      final idx = _liveList.indexWhere((c) => c.id == categoryId);
      return idx >= 0 && _liveList[idx].items.isNotEmpty;
    } finally {
      if (etagsModified) {
        await _saveEtags(etags);
      }
      client.close();
    }
  }

  @visibleForTesting
  static void registerCatalogForTest(Map<String, List<String>> filesByCategory) {
    _catalogFilesByCategory.clear();
    filesByCategory.forEach((k, v) {
      _catalogFilesByCategory[canonicalCategoryId(k)] = List<String>.from(v);
    });
    _catalogFetched = true;
  }

  // ══ إضافة كاتيغوري وإشعار المستمعين فوراً ══
  static void _trimIfNeeded() {
    while (_liveList.length > _maxCategories) {
      _liveList.removeAt(0);
    }
  }

  static RecitationCategory _mergePreservingYouTube(
    RecitationCategory existing,
    RecitationCategory incoming,
  ) {
    if (!incoming.items.any(_isYouTubeGroupItem)) {
      final existingYtGroups =
          existing.items.where(_isYouTubeGroupItem).toList();
      if (existingYtGroups.isNotEmpty) {
        return RecitationCategory(
          id: incoming.id,
          title: incoming.title,
          emoji: incoming.emoji,
          description: incoming.description,
          gradientColors: incoming.gradientColors,
          imageUrl: incoming.imageUrl,
          items: <RecitationItem>[...existingYtGroups, ...incoming.items],
        );
      }
    }
    return incoming;
  }

  static void _addCategory(RecitationCategory cat) {
    final idx = _liveList.indexWhere((c) => c.id == cat.id);
    if (idx >= 0) {
      // ✅ استبدل البيانات القديمة بالأحدث مع الحفاظ على مجموعات يوتيوب إن لم يحتوِها الجديد
      _liveList[idx] = _mergePreservingYouTube(_liveList[idx], cat);
    } else {
      _liveList.add(cat);
    }
    _trimIfNeeded();
    if (!_streamController.isClosed) {
      _streamController.add(List.unmodifiable(_liveList));
    }
  }

  static void _addCategories(List<RecitationCategory> cats) {
    bool changed = false;
    for (final cat in cats) {
      final idx = _liveList.indexWhere((c) => c.id == cat.id);
      if (idx >= 0) {
        _liveList[idx] = _mergePreservingYouTube(_liveList[idx], cat);
        changed = true;
      } else {
        _liveList.add(cat);
        changed = true;
      }
    }
    _trimIfNeeded();
    if (changed && !_streamController.isClosed) {
      _streamController.add(List.unmodifiable(_liveList));
    }
  }

  // ══════════════════════════════════════════════════════
  // ✅ تحميل الكاش على isolate خلفي دفعة واحدة (بدون تجميد واجهة التلاوات)
  // ══════════════════════════════════════════════════════
  static Future<bool> _loadCachedCategoriesStreaming() async {
    try {
      final dir = await _getCacheDir();
      if (!await dir.exists()) return false;

      final entities = await dir.list().toList();
      final paths =
          entities
              .whereType<File>()
              .map((f) => f.path)
              .where((p) {
                if (!p.endsWith('.json')) return false;
                final name = p.split(Platform.pathSeparator).last;
                return !_metaCacheFiles.contains(name) &&
                    !name.startsWith('youtube_') &&
                    !name.startsWith('hf_yt_');
              })
              .toList()
            ..sort();

      if (paths.isEmpty) return false;

      final decodedEntries = await compute(
        _decodeCachedCategoryFilesWorker,
        paths,
      );

      final allCats = <RecitationCategory>[];
      final resaves = <_DecodedCacheFileEntry>[];
      for (final entry in decodedEntries) {
        allCats.addAll(entry.categories);
        _loadedCacheFiles.add(entry.fileName);
        if (entry.needsResave) {
          resaves.add(entry);
        }
      }

      if (allCats.isNotEmpty) {
        _addCategories(allCats);
      }

      // Persist ID-canonicalization migrations asynchronously without blocking startup.
      if (resaves.isNotEmpty) {
        unawaited(() async {
          for (final entry in resaves) {
            final payload =
                !entry.isListPayload && entry.categories.length == 1
                    ? entry.categories.first.toJson()
                    : entry.categories.map((e) => e.toJson()).toList();
            await _cacheFile(entry.fileName, jsonEncode(payload));
          }
        }());
      }

      debugPrint('📦 From cache: ${_liveList.length}');
      return _liveList.length > 1;
    } catch (e) {
      debugPrint('⚠️ Cache load error: $e');
      return false;
    }
  }

  // ══════════════════════════════════════════════════════
  // ✅ تحميل كاش يوتيوب على isolate خلفي دفعة واحدة
  // ══════════════════════════════════════════════════════
  static Future<void> _loadCachedYouTubeCategories() async {
    _loadedYouTubeCategoryIds.clear();
    try {
      final dir = await _getCacheDir();
      if (!await dir.exists()) return;
      final entities = await dir.list().toList();
      final paths =
          entities
              .whereType<File>()
              .map((f) => f.path)
              .where((p) {
                final name = p.split(Platform.pathSeparator).last;
                return name.startsWith('youtube_') && name.endsWith('.json');
              })
              .toList()
            ..sort();

      if (paths.isEmpty) return;

      final decodedEntries = await compute(
        _decodeCachedCategoryFilesWorker,
        paths,
      );

      final newCats = <RecitationCategory>[];
      for (final entry in decodedEntries) {
        for (final norm in entry.categories) {
          if (_liveList.any((c) => c.id == norm.id)) {
            await _mergeYouTubeCategory(norm);
          } else {
            newCats.add(norm);
          }
          if (norm.id.isNotEmpty) {
            _loadedYouTubeCategoryIds.add(norm.id);
          }
          final expectedFileName = 'youtube_${norm.id}.json';
          if (entry.needsResave || entry.fileName != expectedFileName) {
            await _cacheYouTubeCategory(norm.id);
            if (entry.fileName != expectedFileName) {
              try {
                final oldFile = File(entry.filePath);
                if (await oldFile.exists()) await oldFile.delete();
              } catch (_) {}
            }
          }
        }
      }

      if (newCats.isNotEmpty) {
        _addCategories(newCats);
      }
    } catch (e) {
      debugPrint('⚠️ YouTube cache load error: $e');
    }
  }

  // ══════════════════════════════════════════════════════
  // ✅ المزامنة مع Hugging Face باستخدام ETag (304 Not Modified)
  // ══════════════════════════════════════════════════════
  static String _categoryIdFromYouTubeFile(String fileName) {
    final baseName = fileName.split('/').last;
    for (final suffix in const [
      '.youtube.json',
      '.live.json',
      '.videos.json',
      '.shorts.json',
    ]) {
      if (baseName.endsWith(suffix)) {
        return canonicalCategoryId(
          baseName.substring(0, baseName.length - suffix.length),
        );
      }
    }
    return canonicalCategoryId(baseName.replaceAll('.json', ''));
  }

  static const Map<String, String> _categoryIdAliases = {
    'haythem_talaat': 'haytham_talaat',
    'iyad_alqunebi': 'iyad_alqunibi',
    'zein_khaira_allah': 'zein_khair_allah',
  };

  @visibleForTesting
  static String canonicalCategoryId(String rawId) {
    final trimmed = rawId.trim();
    return _categoryIdAliases[trimmed] ?? trimmed;
  }

  static RecitationCategory _withCanonicalId(RecitationCategory cat) {
    final canonical = canonicalCategoryId(cat.id);
    if (canonical == cat.id) return cat;
    return RecitationCategory(
      id: canonical,
      title: cat.title,
      emoji: cat.emoji,
      description: cat.description,
      gradientColors: cat.gradientColors,
      imageUrl: cat.imageUrl,
      items: cat.items,
    );
  }

  /// توحيد إيموجي مجلد يوتيوب اعتماداً على الإيموجي والعنوان (لمنع طغيان مجلد على آخر)
  static String _canonicalGroupEmoji(RecitationItem group) {
    final e = group.emoji.trim();
    final lowerTitle = group.title.toLowerCase();
    if (e == '📱' ||
        lowerTitle.contains('شورتس') ||
        lowerTitle.contains('short')) {
      return '📱';
    }
    if (e == '🔴' ||
        lowerTitle.contains('بث') ||
        lowerTitle.contains('مباشر') ||
        lowerTitle.contains('live')) {
      return '🔴';
    }
    return '🎙️';
  }

  /// تنظيف وطيّ وترتيب كاتيجوري محمّلة من كاش قديم (توحيد المعرّف + طيّ المسطّح + توحيد الإيموجي + ترتيب الأحدث أولاً)
  static RecitationCategory _normalizeLoadedCategory(RecitationCategory cat) {
    final canonical = _withCanonicalId(cat);
    if (!canonical.items.any(_isYouTubeGroupItem)) return canonical;

    final nonYouTubeItems =
        canonical.items.where((i) => !_isYouTubeGroupItem(i)).toList();
    final youTubeRaw = canonical.items.where(_isYouTubeGroupItem).toList();
    final folded = _foldFlatYouTubeItemsIntoGroups(
      youTubeRaw,
      channelTitle: canonical.title,
    );
    final orderedGroups = _orderAndDedupeYouTubeGroups(folded);
    return RecitationCategory(
      id: canonical.id,
      title: canonical.title,
      emoji: canonical.emoji,
      description: canonical.description,
      gradientColors: canonical.gradientColors,
      imageUrl: canonical.imageUrl,
      items: <RecitationItem>[...orderedGroups, ...nonYouTubeItems],
    );
  }

  @visibleForTesting
  static RecitationCategory normalizeLoadedCategoryForTest(
    RecitationCategory cat,
  ) => _normalizeLoadedCategory(cat);

  static bool _isYouTubeJsonFile(String fileName) {
    return fileName.endsWith('.youtube.json') ||
        fileName.endsWith('.live.json') ||
        fileName.endsWith('.videos.json') ||
        fileName.endsWith('.shorts.json');
  }

  static List<String> _extractIndexFileNames(dynamic decoded) {
    List<dynamic> raw;
    if (decoded is Map<String, dynamic>) {
      raw = decoded['files'] as List? ?? const [];
    } else if (decoded is List) {
      raw = decoded;
    } else {
      return const [];
    }
    return raw.map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
  }

  static Future<void> _syncWithRemoteStreaming() async {
    final client = http.Client();
    final etags = await _loadEtags();
    var etagsModified = false;
    final currentFiles = <String>[];

    try {
      final indexRes = await _fetchWithEtag(
        client: client,
        url: _hfIndexUrl,
        cacheFileName: _hfIndexCacheFileName,
        etags: etags,
        timeout: const Duration(seconds: 20),
      );
      if (indexRes.etagUpdated) etagsModified = true;

      dynamic decoded;
      if (indexRes.statusCode == 200 && indexRes.decoded != null) {
        decoded = indexRes.decoded;
      } else {
        final indexRaw = await _readCacheFileRaw(_hfIndexCacheFileName);
        if (indexRaw == null || indexRaw.trim().isEmpty) {
          debugPrint(
            '⚠️ [hf] Index unavailable (status=${indexRes.statusCode})',
          );
          return;
        }
        decoded = await compute(jsonDecode, indexRaw);
      }

      final fileNames = _extractIndexFileNames(decoded);
      final contentFiles =
          fileNames.where((f) => !_isYouTubeJsonFile(f)).toList();

      debugPrint(
        '📋 [hf] ${contentFiles.length} content file(s) (index status=${indexRes.statusCode})',
      );

      for (var i = 0; i < contentFiles.length; i += _maxConcurrentRequests) {
        if (_backgroundSyncPaused) {
          _lastRemoteSync = null;
          debugPrint('⏸️ [hf] Content sync paused for active media playback');
          return;
        }
        final end =
            (i + _maxConcurrentRequests < contentFiles.length)
                ? i + _maxConcurrentRequests
                : contentFiles.length;
        final batch = contentFiles.sublist(i, end);

        await Future.wait(
          batch.map((fileName) async {
            final safeName = 'hf_${fileName.replaceAll('/', '_')}';
            currentFiles.add(safeName);
            final url = '$_hfBaseUrl$fileName';

            try {
              final res = await _fetchWithEtag(
                client: client,
                url: url,
                cacheFileName: safeName,
                etags: etags,
                timeout: const Duration(seconds: 20),
              );
              if (res.etagUpdated) etagsModified = true;

              if (res.statusCode == 304) {
                if (!_loadedCacheFiles.contains(safeName)) {
                  final cached = await _loadSingleCacheFile(safeName);
                  if (cached != null && cached.isNotEmpty) {
                    _addCategories(cached);
                    _loadedCacheFiles.add(safeName);
                  }
                }
                return;
              }

              if (res.statusCode == 200 && res.decoded != null) {
                try {
                  final cats = _parseJson(res.decoded);
                  _addCategories(cats);
                  _loadedCacheFiles.add(safeName);
                  debugPrint('✅ [hf] $safeName (+${cats.length})');
                } catch (e) {
                  debugPrint('⚠️ [hf] parse error $safeName: $e');
                  if (!_loadedCacheFiles.contains(safeName)) {
                    final cached = await _loadSingleCacheFile(safeName);
                    if (cached != null && cached.isNotEmpty) {
                      _addCategories(cached);
                      _loadedCacheFiles.add(safeName);
                    }
                  }
                }
              } else if (!_loadedCacheFiles.contains(safeName)) {
                final cached = await _loadSingleCacheFile(safeName);
                if (cached != null && cached.isNotEmpty) {
                  _addCategories(cached);
                  _loadedCacheFiles.add(safeName);
                }
              }
            } catch (e) {
              debugPrint('❌ [hf] $safeName: $e');
              if (!_loadedCacheFiles.contains(safeName)) {
                final cached = await _loadSingleCacheFile(safeName);
                if (cached != null && cached.isNotEmpty) {
                  _addCategories(cached);
                  _loadedCacheFiles.add(safeName);
                }
              }
            }
          }),
        );

        await Future.delayed(const Duration(milliseconds: 8));
      }

      if (currentFiles.isNotEmpty) {
        final cleanedEtags = await _cleanupRemovedFiles(currentFiles, etags);
        if (cleanedEtags) etagsModified = true;
      }
    } catch (e) {
      debugPrint('❌ [hf] Sync error: $e');
    } finally {
      if (etagsModified) {
        await _saveEtags(etags);
      }
      client.close();
    }
  }

  // ══════════════════════════════════════════════════════
  // Parse مشترك
  // ══════════════════════════════════════════════════════
  static List<RecitationCategory> _parseJson(dynamic decoded) {
    final cats = <RecitationCategory>[];
    try {
      if (decoded is Map<String, dynamic>) {
        cats.add(_withCanonicalId(RecitationCategory.fromJson(decoded)));
      } else if (decoded is List) {
        for (final item in decoded) {
          if (item is Map) {
            cats.add(
              _withCanonicalId(
                RecitationCategory.fromJson(Map<String, dynamic>.from(item)),
              ),
            );
          }
        }
      }
    } catch (e) {
      debugPrint('⚠️ _parseJson error: $e');
    }
    return cats;
  }

  // ══════════════════════════════════════════════════════
  // reload و forceRefresh
  // ══════════════════════════════════════════════════════
  static Future<void> reload() async {
    _initialized = false;
    _liveList.clear();
    _loadedCacheFiles.clear();
    _loadedYouTubeCategoryIds.clear();
    _mergedYouTubeFiles.clear();
    _mergedYouTubeFilesLoaded = false;
    _catalogFilesByCategory.clear();
    _catalogMetaByCategory.clear();
    _loadedRemoteCategories.clear();
    _inFlightCategoryLoads.clear();
    _catalogFetched = false;
    await initialize(refreshRemote: true);
  }

  static Future<void> forceRefresh() async {
    try {
      final dir = await _getCacheDir();
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
    _initialized = false;
    _liveList.clear();
    _loadedCacheFiles.clear();
    _loadedYouTubeCategoryIds.clear();
    _mergedYouTubeFiles.clear();
    _mergedYouTubeFilesLoaded = false;
    _catalogFilesByCategory.clear();
    _catalogMetaByCategory.clear();
    _loadedRemoteCategories.clear();
    _inFlightCategoryLoads.clear();
    _catalogFetched = false;
    await initialize(refreshRemote: true);
  }

  // ══════════════════════════════════════════════════════
  // Cache + ETag helpers
  // ══════════════════════════════════════════════════════
  static Future<Directory> _getCacheDir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/$_cacheDir');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static Future<bool> _cacheFileExists(String name) async {
    try {
      final dir = await _getCacheDir();
      final file = File('${dir.path}/$name');
      return await file.exists() && await file.length() > 0;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> _readCacheFileRaw(String name) async {
    try {
      final dir = await _getCacheDir();
      final file = File('${dir.path}/$name');
      if (!await file.exists()) return null;
      return await file.readAsString();
    } catch (_) {
      return null;
    }
  }

  static Future<void> _cacheFile(String name, String content) async {
    try {
      final dir = await _getCacheDir();
      await File('${dir.path}/$name').writeAsString(content);
    } catch (_) {}
  }

  static Future<Map<String, String>> _loadEtags() async {
    try {
      final raw = await _readCacheFileRaw(_etagsFileName);
      if (raw == null || raw.trim().isEmpty) return <String, String>{};
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map(
          (k, v) => MapEntry(k.toString(), v?.toString() ?? ''),
        )..removeWhere((_, v) => v.isEmpty);
      }
    } catch (e) {
      debugPrint('⚠️ Failed loading $_etagsFileName: $e');
    }
    return <String, String>{};
  }

  static Future<void> _saveEtags(Map<String, String> etags) async {
    try {
      await _cacheFile(_etagsFileName, jsonEncode(etags));
    } catch (e) {
      debugPrint('⚠️ Failed saving $_etagsFileName: $e');
    }
  }

  static Future<({int statusCode, String? body, dynamic decoded, bool etagUpdated})>
  _fetchWithEtag({
    required http.Client client,
    required String url,
    required String cacheFileName,
    required Map<String, String> etags,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final headers = <String, String>{'Accept': 'application/json'};
    final savedEtag = etags[cacheFileName];
    if (savedEtag != null &&
        savedEtag.isNotEmpty &&
        await _cacheFileExists(cacheFileName)) {
      headers['If-None-Match'] = savedEtag;
    }

    final response = await client
        .get(Uri.parse(url), headers: headers)
        .timeout(timeout);

    if (response.statusCode == 304) {
      return (statusCode: 304, body: null, decoded: null, etagUpdated: false);
    }

    if (response.statusCode == 200) {
      final trimmed = response.body.trimLeft();
      if (!trimmed.startsWith('{') && !trimmed.startsWith('[')) {
        debugPrint(
          '⚠️ [hf] Rejected non-JSON 200 response for $cacheFileName (possible captive portal)',
        );
        return (statusCode: -1, body: null, decoded: null, etagUpdated: false);
      }

      dynamic decoded;
      try {
        decoded = await compute(jsonDecode, response.body);
      } catch (e) {
        debugPrint(
          '⚠️ [hf] Rejected invalid JSON 200 response for $cacheFileName: $e',
        );
        return (statusCode: -1, body: null, decoded: null, etagUpdated: false);
      }

      await _cacheFile(cacheFileName, response.body);
      final newEtag = response.headers['etag']?.trim();
      var etagUpdated = false;
      if (newEtag != null && newEtag.isNotEmpty && newEtag != savedEtag) {
        etags[cacheFileName] = newEtag;
        etagUpdated = true;
      }
      return (
        statusCode: 200,
        body: response.body,
        decoded: decoded,
        etagUpdated: etagUpdated,
      );
    }

    return (
      statusCode: response.statusCode,
      body: null,
      decoded: null,
      etagUpdated: false,
    );
  }

  static Future<List<RecitationCategory>?> _loadSingleCacheFile(
    String name,
  ) async {
    try {
      final raw = await _readCacheFileRaw(name);
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = await compute(jsonDecode, raw);
      return _parseJson(decoded);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _cacheYouTubeCategory(String categoryId) async {
    try {
      final idx = _liveList.indexWhere((c) => c.id == categoryId);
      if (idx < 0) return;
      final json = jsonEncode(_liveList[idx].toJson());
      await _cacheFile('youtube_$categoryId.json', json);
      _loadedYouTubeCategoryIds.add(categoryId);
    } catch (_) {}
  }

  static Future<Set<String>> _loadMergedYouTubeFiles() async {
    if (_mergedYouTubeFilesLoaded) return _mergedYouTubeFiles;
    try {
      final raw = await _readCacheFileRaw(_hfYouTubeMergedFilesCacheName);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _mergedYouTubeFiles
            ..clear()
            ..addAll(decoded.map((e) => e.toString()).where((s) => s.isNotEmpty));
        }
      }
    } catch (_) {}
    _mergedYouTubeFilesLoaded = true;
    return _mergedYouTubeFiles;
  }

  static Future<void> _saveMergedYouTubeFiles() async {
    try {
      final sorted = _mergedYouTubeFiles.toList()..sort();
      await _cacheFile(_hfYouTubeMergedFilesCacheName, jsonEncode(sorted));
    } catch (_) {}
  }

  static Future<bool> _cleanupRemovedFiles(
    List<dynamic> currentFiles,
    Map<String, String> etags,
  ) async {
    var etagsChanged = false;
    try {
      final dir = await _getCacheDir();
      if (!await dir.exists()) return false;
      final current = currentFiles.map((f) => f.toString()).toSet();
      final entities = await dir.list().toList();
      for (final file in entities.whereType<File>()) {
        final name = file.path.split(Platform.pathSeparator).last;
        if (_metaCacheFiles.contains(name) ||
            name.startsWith('youtube_') ||
            name.startsWith('hf_yt_') ||
            name.startsWith('local_')) {
          continue;
        }
        if (!current.contains(name)) {
          await file.delete();
          if (etags.remove(name) != null) etagsChanged = true;
          debugPrint('🗑️ $name');
        }
      }
    } catch (_) {}
    return etagsChanged;
  }

  // ══════════════════════════════════════════════════════
  // القراء
  // ══════════════════════════════════════════════════════
  static RecitationCategory _buildRecitersCategory() {
    final reciters =
        RadioStationsData.all.where((s) => s.supportsDownload).toList();
    return RecitationCategory(
      id: 'reciters',
      title: 'القراء',
      emoji: '📖',
      description: 'استمع وحمّل تلاوات كبار القراء',
      gradientColors: const [Color(0xFF2D1B69), Color(0xFF7C3AED)],
      items:
          reciters
              .map(
                (s) => RecitationItem(
                  title: s.name,
                  subtitle: s.description,
                  emoji: s.iconEmoji,
                  imageUrl: s.imageUrl,
                  imageAsset: s.imageAsset,
                  station: s,
                ),
              )
              .toList(),
    );
  }

  // ✅ أضف هذه الدالة في RecitationCategoriesData
  // للتحديث بدون إعادة بناء كل شيء

  static Future<void> addOrUpdateCategory(RecitationCategory newCat) async {
    final idx = _liveList.indexWhere((c) => c.id == newCat.id);
    if (idx >= 0) {
      // ✅ تحديث الموجود
      _liveList[idx] = newCat;
    } else {
      // ✅ إضافة جديد
      _liveList.add(newCat);
    }

    // ✅ أبلغ المستمعين
    if (!_streamController.isClosed) {
      _streamController.add(List.unmodifiable(_liveList));
    }

    // ✅ احفظ في الكاش
    try {
      final content = jsonEncode(newCat.toJson());
      await _cacheFile('local_${newCat.id}.json', content);
    } catch (_) {}
  }

  // ══════════════════════════════════════════════════════
  // YouTube live refresh — يجلب RSS مباشرة لكل قناة في الـ manifest
  // (لا يعتمد على ملفات .youtube.json الثابتة)
  // ══════════════════════════════════════════════════════

  /// يحوّل نص XML لـ RSS feed لقائمة عناصر (RecitationItem واحد أو أكثر)
  /// العناصر تُصنَّف إلى 3 مجموعات: بثوث مباشرة / فيديوهات / شورتس
  /// [xmlBody] نص الـ XML من YouTube
  /// [channelName] اسم القناة (يظهر في subtitle)
  /// [limit] أقصى عدد فيديوهات لكل نوع
  @visibleForTesting
  static List<RecitationItem> parseYouTubeRss({
    required String xmlBody,
    required String channelName,
    required int limit,
  }) {
    if (xmlBody.trim().isEmpty) return [];
    final videoRegex = RegExp(
      r'<entry>(.*?)</entry>',
      multiLine: true,
      dotAll: true,
    );
    final idRegex = RegExp(r'<id>\s*yt:video:([A-Za-z0-9_-]+)\s*</id>');
    final titleRegex = RegExp(r'<title>(.*?)</title>', dotAll: true);
    final publishedRegex = RegExp(r'<published>(.*?)</published>', dotAll: true);

    final liveItems = <RecitationSubItem>[];
    final videoItems = <RecitationSubItem>[];
    final shortsItems = <RecitationSubItem>[];

    for (final entryMatch in videoRegex.allMatches(xmlBody)) {
      final entry = entryMatch.group(1) ?? '';
      final idMatch = idRegex.firstMatch(entry);
      final titleMatch = titleRegex.firstMatch(entry);
      if (idMatch == null || titleMatch == null) continue;
      final videoId = idMatch.group(1) ?? '';
      final title = _stripXmlEntities(titleMatch.group(1) ?? '').trim();
      final publishedMatch = publishedRegex.firstMatch(entry);
      final publishedAtRaw =
          publishedMatch != null
              ? _stripXmlEntities(publishedMatch.group(1) ?? '').trim()
              : null;
      if (videoId.isEmpty || title.isEmpty) continue;

      final youtubeUrl = 'https://www.youtube.com/watch?v=$videoId';
      final subItem = RecitationSubItem(
        title: title,
        subtitle: channelName,
        emoji: '',
        audioUrl: '',
        imageUrl: youtubeHdThumbnail(videoId),
        videoUrl: youtubeUrl,
        videoSource: VideoSource.youtube,
        mediaType: MediaType.video,
        publishedAt:
            (publishedAtRaw != null && publishedAtRaw.isNotEmpty)
                ? publishedAtRaw
                : null,
      );

      // تصنيف: shorts أولاً (أدق)، ثم live (مع النفي)، ثم videos
      if (_isShorts(title)) {
        if (shortsItems.length < limit) shortsItems.add(subItem);
      } else if (_isLive(title)) {
        if (liveItems.length < limit) liveItems.add(subItem);
      } else {
        if (videoItems.length < limit) videoItems.add(subItem);
      }
    }

    final groups = <RecitationItem>[];
    if (liveItems.isNotEmpty) {
      groups.add(
        RecitationItem(
          title: 'بثوث مباشرة — $channelName',
          subtitle: 'يوتيوب',
          emoji: '🔴',
          imageUrl: '',
          audioUrl: '',
          subItems: liveItems,
        ),
      );
    }
    if (videoItems.isNotEmpty) {
      groups.add(
        RecitationItem(
          title: 'فيديوهات $channelName',
          subtitle: 'يوتيوب',
          emoji: '🎙️',
          imageUrl: '',
          audioUrl: '',
          subItems: videoItems,
        ),
      );
    }
    if (shortsItems.isNotEmpty) {
      groups.add(
        RecitationItem(
          title: 'شورتس — $channelName',
          subtitle: 'يوتيوب',
          emoji: '📱',
          imageUrl: '',
          audioUrl: '',
          subItems: shortsItems,
        ),
      );
    }
    return groups;
  }

  /// يصنّف فيديو إلى bucket بناءً على metadata حقيقية (YouTube Data API / yt-dlp)
  /// + fallback للـ title heuristic لو الـ metadata مش متوفر.
  /// [title] عنوان الفيديو
  /// [isLive] true لو الفيديو بث مباشر (حالي) — من youtube_explode_dart أو yt-dlp
  /// [liveStatus] 'is_live' / 'was_live' / 'not_live' / 'is_upcoming' (من yt-dlp)
  /// [duration] مدة الفيديو (Duration object)
  /// [isShort] true لو الفيديو شورت رسمياً
  /// Returns: 'live' / 'videos' / 'shorts'
  ///
  /// الأولوية:
  /// 1. isLive=true أو liveStatus ∈ {is_live, was_live} → 'live'
  /// 2. isShort=true أو shorts في العنوان → 'shorts'
  /// 3. liveStatus='not_live' + مدة > ساعة → 'live' (بثوث مسجلة)
  /// 4. liveStatus='not_live' + مدة ≤ ساعة → 'videos'
  /// 5. لا metadata: ارجع للـ title heuristic (بث keyword → 'live')
  /// 6. افتراضي → 'videos'
  @visibleForTesting
  static String classifyBucketByMetadata({
    required String title,
    bool? isLive,
    String? liveStatus,
    Duration? duration,
    bool isShort = false,
  }) {
    // 1. Shorts wins everything (even over isLive metadata)
    if (isShort || _isShorts(title)) return 'shorts';
    // 2. Real metadata: live
    if (isLive == true ||
        (liveStatus != null &&
            (liveStatus == 'is_live' || liveStatus == 'was_live'))) {
      return 'live';
    }
    // 3. Long video + not_live = recorded broadcast
    if (liveStatus == 'not_live' &&
        duration != null &&
        duration.inSeconds > 3600) {
      return 'live';
    }
    // 4. Title-based live (fallback)
    if (_isLive(title)) return 'live';
    // 5. Default
    return 'videos';
  }

  /// يصنّف subItem باستخدام metadata المخزّنة فيه (isLive, durationSeconds)
  /// ثم fallback للعنوان. يُستخدم عند قراءة ملفات JSON من GitHub.
  /// isLive=true في JSON يعني: بث مباشر أو بث مسجل (was_live).
  /// isLive=false أو غائب: يستخدم العنوان كـ fallback.
  @visibleForTesting
  static String classifySubItem(RecitationSubItem item) {
    // isLive=true من CI = live مؤكد (live أو was_live)
    if (item.isLive) return 'live';
    // isLive=false أو غائب: fallback للعنوان
    return classifyBucketByMetadata(
      title: item.title,
      isLive: null,
      liveStatus: null,
      duration:
          item.durationSeconds != null
              ? Duration(seconds: item.durationSeconds!)
              : null,
    );
  }

  /// يحدد إذا كان العنوان يشير لـ Shorts
  static bool _isShorts(String title) {
    final lower = title.toLowerCase();
    return RegExp(r'(?:^|#|-\s*)shorts?\b|#short|شورتس|شورت').hasMatch(lower);
  }

  /// يحدد إذا كان العنوان يشير لـ Live (مع احترام النفي مثل "not live")
  /// بث ككلمة مستقلة: يطابق "بث طاريء" / "بث عاجل" / "بث مباشر" / "البث" / "بث حي"
  /// مطابق لـ Python `_is_live` في sync_youtube.py
  static bool _isLive(String title) {
    final lower = title.toLowerCase();
    // نفي: "not live" / "ليس بث" / "لا بث" / "غير مباشر"
    if (RegExp(r'not\s+live|ليس\s+بث|لا\s+بث|غير\s*مباشر').hasMatch(lower)) {
      return false;
    }
    return RegExp(
      r'\b(live|streaming|live\s*now|live\s*stream|on\s*air|stream)\b'
      r'|(?<!\p{L})بث(?!\p{L})'
      r'|ال\s*بث'
      r'|لايف'
      r'|مباشر'
      r'|على\s*الهواء',
      unicode: true,
    ).hasMatch(lower);
  }

  static String _stripXmlEntities(String s) {
    return s
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'");
  }

  /// يستخرج videoId من رابط YouTube بجميع صيغه الشائعة
  static String _videoIdFromUrl(String url) {
    final m = RegExp(
      r'(?:[?&]v=|youtu\.be/|youtube\.com/(?:shorts|live|embed)/)([A-Za-z0-9_-]+)',
    ).firstMatch(url);
    return m?.group(1) ?? '';
  }

  static String _subItemDedupeKey(RecitationSubItem item) {
    final id = _videoIdFromUrl(item.bestPlayUrl);
    if (id.isNotEmpty) return 'id:$id';
    final url = item.bestPlayUrl.trim();
    if (url.isNotEmpty) return 'url:$url';
    return 'title:${item.title.trim()}';
  }

  /// ترتيب مستقر لقائمة مقاطع يوتيوب: الأحدث نشراً أولاً، والعناصر المؤرّخة قبل غير المؤرّخة
  static List<RecitationSubItem> _sortSubItemsNewestFirst(
    List<RecitationSubItem> items,
  ) {
    if (items.length <= 1) return List<RecitationSubItem>.from(items);
    final indexed = items.asMap().entries.toList();
    indexed.sort((a, b) {
      final da = a.value.publishedDate;
      final db = b.value.publishedDate;
      if (da != null && db != null) {
        final cmp = db.compareTo(da);
        if (cmp != 0) return cmp;
        return a.key.compareTo(b.key);
      }
      if (da != null) return -1;
      if (db != null) return 1;
      return a.key.compareTo(b.key);
    });
    return [for (final e in indexed) e.value];
  }

  /// يدمج subItems من group قديم مع group جديد مع الاحتفاظ بأحدث publishedAt والترتيب التنازلي
  static List<RecitationSubItem> _mergeGroupSubItems({
    required List<RecitationSubItem> oldSubItems,
    required List<RecitationSubItem> newSubItems,
  }) {
    final keyToIndex = <String, int>{};
    final result = <RecitationSubItem>[];
    for (final s in [...newSubItems, ...oldSubItems]) {
      final key = _subItemDedupeKey(s);
      final existingIdx = keyToIndex[key];
      if (existingIdx == null) {
        keyToIndex[key] = result.length;
        result.add(s);
      } else if (result[existingIdx].publishedDate == null &&
          s.publishedDate != null) {
        result[existingIdx] = s;
      }
    }
    return _sortSubItemsNewestFirst(result);
  }

  @visibleForTesting
  static List<RecitationSubItem> mergeGroupSubItemsForTest({
    required List<RecitationSubItem> oldSubItems,
    required List<RecitationSubItem> newSubItems,
  }) => _mergeGroupSubItems(oldSubItems: oldSubItems, newSubItems: newSubItems);

  /// يدمج IDs فيديوهات جديدة (من RSS) مع القديمة (من الكاش):
  /// - الـ IDs الجديدة أولاً (بالترتيب اللي جاءت به من RSS = الأحدث أولاً)
  /// - ثم الـ IDs القديمة غير الموجودة في الجديدة (للحفاظ على تراكم)
  /// - بدون تكرار
  @visibleForTesting
  static List<String> mergeYouTubeItems({
    required List<String> oldVideoIds,
    required List<String> newVideoIds,
  }) {
    final newSet = newVideoIds.toSet();
    final result = <String>[...newVideoIds];
    for (final old in oldVideoIds) {
      if (!newSet.contains(old)) result.add(old);
    }
    return result;
  }

  static String _bucketForYouTubeFlatItem(
    RecitationItem item, {
    String? sourceCacheFileName,
  }) {
    final src = (sourceCacheFileName ?? '').toLowerCase();
    if (src.endsWith('.live.json')) return 'live';
    if (src.endsWith('.shorts.json')) return 'shorts';
    if (src.endsWith('.videos.json')) return 'videos';
    final urlLower = (item.videoUrl ?? '').toLowerCase();
    if (urlLower.contains('/shorts/')) return 'shorts';
    if (urlLower.contains('/live/')) return 'live';
    return classifyBucketByMetadata(title: item.title);
  }

  static List<RecitationItem> _foldFlatYouTubeItemsIntoGroups(
    List<RecitationItem> items, {
    required String channelTitle,
    String? sourceCacheFileName,
  }) {
    final groups = <RecitationItem>[];
    final liveSubs = <RecitationSubItem>[];
    final videoSubs = <RecitationSubItem>[];
    final shortsSubs = <RecitationSubItem>[];

    void addOrMergeGroup(RecitationItem rawGroup) {
      final emoji = _canonicalGroupEmoji(rawGroup);
      final normalizedSubs = _mergeGroupSubItems(
        oldSubItems: const [],
        newSubItems: rawGroup.subItems ?? const [],
      );
      final existingIdx = groups.indexWhere((g) => g.emoji == emoji);
      if (existingIdx >= 0) {
        final oldG = groups[existingIdx];
        groups[existingIdx] = RecitationItem(
          title: oldG.title.isNotEmpty ? oldG.title : rawGroup.title,
          subtitle: oldG.subtitle.isNotEmpty ? oldG.subtitle : rawGroup.subtitle,
          emoji: emoji,
          imageUrl: rawGroup.imageUrl ?? oldG.imageUrl,
          imageAsset: rawGroup.imageAsset ?? oldG.imageAsset,
          station: rawGroup.station ?? oldG.station,
          audioUrl: null,
          playlistUrl: rawGroup.playlistUrl ?? oldG.playlistUrl,
          videoUrl: rawGroup.videoUrl ?? oldG.videoUrl,
          videoSource: rawGroup.videoSource ?? oldG.videoSource,
          mediaType: MediaType.video,
          subItems: _mergeGroupSubItems(
            oldSubItems: oldG.subItems ?? const [],
            newSubItems: normalizedSubs,
          ),
          subSections: rawGroup.subSections ?? oldG.subSections,
          publishedAt: rawGroup.publishedAt ?? oldG.publishedAt,
        );
      } else {
        groups.add(
          RecitationItem(
            title: rawGroup.title,
            subtitle: rawGroup.subtitle,
            emoji: emoji,
            imageUrl: rawGroup.imageUrl,
            imageAsset: rawGroup.imageAsset,
            station: rawGroup.station,
            audioUrl: null,
            playlistUrl: rawGroup.playlistUrl,
            videoUrl: rawGroup.videoUrl,
            videoSource: rawGroup.videoSource,
            mediaType: MediaType.video,
            subItems: normalizedSubs,
            subSections: rawGroup.subSections,
            publishedAt: rawGroup.publishedAt,
          ),
        );
      }
    }

    for (final item in items) {
      if (item.hasSubItems) {
        addOrMergeGroup(item);
        continue;
      }
      if (!_isYouTubeGroupItem(item)) continue;

      final bucket = _bucketForYouTubeFlatItem(
        item,
        sourceCacheFileName: sourceCacheFileName,
      );
      final emoji = switch (bucket) {
        'live' => '🔴',
        'shorts' => '📱',
        _ => '🎙️',
      };
      final rawUrl = item.videoUrl ?? item.audioUrl ?? '';
      final sub = RecitationSubItem(
        title: item.title,
        subtitle: item.subtitle.isNotEmpty ? item.subtitle : 'يوتيوب',
        emoji: emoji,
        audioUrl: '',
        imageUrl: item.imageUrl,
        isLive: bucket == 'live',
        videoUrl: rawUrl,
        videoSource: VideoSource.youtube,
        mediaType: MediaType.video,
        publishedAt: item.publishedAt,
      );
      switch (bucket) {
        case 'live':
          liveSubs.add(sub);
          break;
        case 'shorts':
          shortsSubs.add(sub);
          break;
        default:
          videoSubs.add(sub);
          break;
      }
    }

    void mergeOrAddBucket(String emoji, String title, List<RecitationSubItem> subs) {
      if (subs.isEmpty) return;
      final existingIdx = groups.indexWhere((g) => g.emoji == emoji);
      if (existingIdx >= 0) {
        final existingGroup = groups[existingIdx];
        groups[existingIdx] = RecitationItem(
          title: existingGroup.title,
          subtitle: existingGroup.subtitle,
          emoji: existingGroup.emoji,
          imageUrl: existingGroup.imageUrl,
          imageAsset: existingGroup.imageAsset,
          station: existingGroup.station,
          audioUrl: '',
          playlistUrl: existingGroup.playlistUrl,
          videoUrl: existingGroup.videoUrl,
          videoSource: existingGroup.videoSource,
          mediaType: MediaType.video,
          subItems: _mergeGroupSubItems(
            oldSubItems: existingGroup.subItems ?? const [],
            newSubItems: subs,
          ),
          subSections: existingGroup.subSections,
        );
      } else {
        groups.add(
          RecitationItem(
            title: title,
            subtitle: 'يوتيوب',
            emoji: emoji,
            imageUrl: '',
            audioUrl: '',
            mediaType: MediaType.video,
            subItems: _mergeGroupSubItems(
              oldSubItems: const [],
              newSubItems: subs,
            ),
          ),
        );
      }
    }

    mergeOrAddBucket('🎙️', 'فيديوهات $channelTitle', videoSubs);
    mergeOrAddBucket('📱', 'شورتس — $channelTitle', shortsSubs);
    mergeOrAddBucket('🔴', 'بثوث مباشرة — $channelTitle', liveSubs);
    return groups;
  }

  // ══════════════════════════════════════════════════════
  // YouTube sync — يقرأ ملفات YouTube من Hugging Face مع دعم ETag 304
  // ويدمجها مع الكاتيغوري الموجودة (نفس الـ id) بدلاً من استبدالها
  // ══════════════════════════════════════════════════════
  static Future<void> _mergeYouTubeCategory(
    RecitationCategory youTubeCat, {
    String? sourceCacheFileName,
  }) async {
    final normalizedCat = _withCanonicalId(youTubeCat);
    final incomingGroups = _foldFlatYouTubeItemsIntoGroups(
      normalizedCat.items,
      channelTitle: normalizedCat.title,
      sourceCacheFileName: sourceCacheFileName,
    );

    final idx = _liveList.indexWhere((c) => c.id == normalizedCat.id);
    if (idx < 0) {
      final preparedCat = RecitationCategory(
        id: normalizedCat.id,
        title: normalizedCat.title,
        emoji: normalizedCat.emoji,
        description: normalizedCat.description,
        gradientColors: normalizedCat.gradientColors,
        imageUrl: normalizedCat.imageUrl,
        items: _orderAndDedupeYouTubeGroups(incomingGroups),
      );
      _liveList.add(preparedCat);
      _trimIfNeeded();
      await _cacheYouTubeCategory(preparedCat.id);
    } else {
      final existing = _liveList[idx];
      final nonYouTubeItems =
          existing.items.where((i) => !_isYouTubeGroupItem(i)).toList();
      final existingYouTubeRaw =
          existing.items.where((i) => _isYouTubeGroupItem(i)).toList();
      final existingGroups = _foldFlatYouTubeItemsIntoGroups(
        existingYouTubeRaw,
        channelTitle: existing.title,
      );

      final mergedByEmoji = <String, RecitationItem>{};
      for (final oldGroup in existingGroups) {
        final keyEmoji = _canonicalGroupEmoji(oldGroup);
        mergedByEmoji[keyEmoji] = oldGroup;
      }

      for (final newGroup in incomingGroups) {
        final keyEmoji = _canonicalGroupEmoji(newGroup);
        final oldGroup = mergedByEmoji[keyEmoji];
        final mergedSubs = _mergeGroupSubItems(
          oldSubItems: oldGroup?.subItems ?? const [],
          newSubItems: newGroup.subItems ?? const [],
        );
        mergedByEmoji[keyEmoji] = RecitationItem(
          title: newGroup.title,
          subtitle: newGroup.subtitle,
          emoji: keyEmoji,
          imageUrl: newGroup.imageUrl ?? oldGroup?.imageUrl,
          imageAsset: newGroup.imageAsset ?? oldGroup?.imageAsset,
          station: newGroup.station ?? oldGroup?.station,
          audioUrl: null,
          playlistUrl: newGroup.playlistUrl ?? oldGroup?.playlistUrl,
          videoUrl: newGroup.videoUrl ?? oldGroup?.videoUrl,
          videoSource: newGroup.videoSource ?? oldGroup?.videoSource,
          mediaType: newGroup.mediaType,
          subItems: mergedSubs,
          subSections: newGroup.subSections ?? oldGroup?.subSections,
          publishedAt: newGroup.publishedAt ?? oldGroup?.publishedAt,
        );
      }

      final orderedGroups = _orderAndDedupeYouTubeGroups(mergedByEmoji.values);

      final combined = <RecitationItem>[
        ...orderedGroups,
        ...nonYouTubeItems,
      ];
      _liveList[idx] = RecitationCategory(
        id: existing.id,
        title: existing.title,
        emoji: existing.emoji,
        description: existing.description,
        gradientColors: existing.gradientColors,
        imageUrl: existing.imageUrl ?? normalizedCat.imageUrl,
        items: combined,
      );
      await _cacheYouTubeCategory(existing.id);
    }

    if (sourceCacheFileName != null && sourceCacheFileName.isNotEmpty) {
      await _loadMergedYouTubeFiles();
      if (_mergedYouTubeFiles.add(sourceCacheFileName)) {
        await _saveMergedYouTubeFiles();
      }
    }

    if (!_streamController.isClosed) {
      _streamController.add(List.unmodifiable(_liveList));
    }
  }

  /// إزالة التكرار عبر المجلدات القياسية (مع أولوية البث المباشر والشورتس) والاحتفاظ بـ publishedAt ثم ترتيب الأحدث أولاً
  static List<RecitationItem> _orderAndDedupeYouTubeGroups(
    Iterable<RecitationItem> groups,
  ) {
    final byEmoji = <String, RecitationItem>{};
    final bestDatedSubByKey = <String, RecitationSubItem>{};

    for (final g in groups) {
      final emoji = _canonicalGroupEmoji(g);
      for (final s in g.subItems ?? const <RecitationSubItem>[]) {
        if (s.publishedDate != null) {
          final k = _subItemDedupeKey(s);
          final prev = bestDatedSubByKey[k];
          if (prev == null ||
              (prev.publishedDate != null &&
                  s.publishedDate!.isAfter(prev.publishedDate!))) {
            bestDatedSubByKey[k] = s;
          }
        }
      }
      final prevGroup = byEmoji[emoji];
      if (prevGroup == null) {
        byEmoji[emoji] = RecitationItem(
          title: g.title,
          subtitle: g.subtitle,
          emoji: emoji,
          imageUrl: g.imageUrl,
          imageAsset: g.imageAsset,
          station: g.station,
          audioUrl: g.audioUrl,
          playlistUrl: g.playlistUrl,
          videoUrl: g.videoUrl,
          videoSource: g.videoSource,
          mediaType: g.mediaType,
          subItems: g.subItems,
          subSections: g.subSections,
          publishedAt: g.publishedAt,
        );
      } else {
        byEmoji[emoji] = RecitationItem(
          title: g.title.isNotEmpty ? g.title : prevGroup.title,
          subtitle: g.subtitle.isNotEmpty ? g.subtitle : prevGroup.subtitle,
          emoji: emoji,
          imageUrl: g.imageUrl ?? prevGroup.imageUrl,
          imageAsset: g.imageAsset ?? prevGroup.imageAsset,
          station: g.station ?? prevGroup.station,
          audioUrl: null,
          playlistUrl: g.playlistUrl ?? prevGroup.playlistUrl,
          videoUrl: g.videoUrl ?? prevGroup.videoUrl,
          videoSource: g.videoSource ?? prevGroup.videoSource,
          mediaType: MediaType.video,
          subItems: _mergeGroupSubItems(
            oldSubItems: prevGroup.subItems ?? const [],
            newSubItems: g.subItems ?? const [],
          ),
          subSections: g.subSections ?? prevGroup.subSections,
          publishedAt: g.publishedAt ?? prevGroup.publishedAt,
        );
      }
    }

    const dedupePriority = ['🔴', '📱', '🎙️'];
    final seenAcrossChannel = <String>{};
    final dedupedByEmoji = <String, RecitationItem>{};

    void processGroup(RecitationItem group) {
      final subs = group.subItems;
      if (subs == null) {
        dedupedByEmoji[group.emoji] = group;
        return;
      }
      final filteredSubs = <RecitationSubItem>[];
      for (final s in subs) {
        final key = _subItemDedupeKey(s);
        if (seenAcrossChannel.add(key)) {
          final resolved =
              (s.publishedDate == null && bestDatedSubByKey.containsKey(key))
                  ? RecitationSubItem(
                    title: s.title,
                    subtitle: s.subtitle,
                    emoji: s.emoji,
                    audioUrl: s.audioUrl,
                    imageUrl: s.imageUrl,
                    durationSeconds: s.durationSeconds,
                    isLive: s.isLive,
                    videoUrl: s.videoUrl,
                    videoSource: s.videoSource,
                    mediaType: s.mediaType,
                    publishedAt: bestDatedSubByKey[key]!.publishedAt,
                  )
                  : s;
          filteredSubs.add(resolved);
        }
      }
      if (filteredSubs.isEmpty && subs.isNotEmpty) return;
      final sortedSubs = _sortSubItemsNewestFirst(filteredSubs);
      dedupedByEmoji[group.emoji] = RecitationItem(
        title: group.title,
        subtitle: group.subtitle,
        emoji: group.emoji,
        imageUrl: group.imageUrl,
        imageAsset: group.imageAsset,
        station: group.station,
        audioUrl: group.audioUrl,
        playlistUrl: group.playlistUrl,
        videoUrl: group.videoUrl,
        videoSource: group.videoSource,
        mediaType: group.mediaType,
        subItems: sortedSubs,
        subSections: group.subSections,
        publishedAt: group.publishedAt,
      );
    }

    for (final emoji in dedupePriority) {
      final g = byEmoji.remove(emoji);
      if (g != null) processGroup(g);
    }
    for (final g in byEmoji.values) {
      processGroup(g);
    }

    const canonicalOrder = ['🎙️', '📱', '🔴'];
    final ordered = <RecitationItem>[];
    for (final emoji in canonicalOrder) {
      final g = dedupedByEmoji.remove(emoji);
      if (g != null) ordered.add(g);
    }
    ordered.addAll(dedupedByEmoji.values);
    return ordered;
  }

  @visibleForTesting
  static Future<void> mergeYouTubeCategoryForTest(
    RecitationCategory youTubeCat, {
    String? sourceCacheFileName,
  }) => _mergeYouTubeCategory(
    youTubeCat,
    sourceCacheFileName: sourceCacheFileName,
  );

  static Future<bool> _fetchYouTubeChannels() async {
    var totalAdded = 0;
    final client = http.Client();
    final etags = await _loadEtags();
    final mergedFiles = await _loadMergedYouTubeFiles();
    var etagsModified = false;

    try {
      // 1) اقرأ index.json من Hugging Face مع دعم ETag 304
      final indexRes = await _fetchWithEtag(
        client: client,
        url: _hfIndexUrl,
        cacheFileName: _hfIndexCacheFileName,
        etags: etags,
        timeout: const Duration(seconds: 20),
      );
      if (indexRes.etagUpdated) etagsModified = true;

      dynamic indexDecoded;
      if (indexRes.statusCode == 200 && indexRes.decoded != null) {
        indexDecoded = indexRes.decoded;
      } else {
        final indexRaw = await _readCacheFileRaw(_hfIndexCacheFileName);
        if (indexRaw == null || indexRaw.trim().isEmpty) return false;
        indexDecoded = await compute(jsonDecode, indexRaw);
      }

      final youtubeFiles =
          _extractIndexFileNames(indexDecoded).where(_isYouTubeJsonFile).toList();
      if (youtubeFiles.isEmpty) return false;

      debugPrint(
        '🎥 [hf] ${youtubeFiles.length} YouTube file(s) in index',
      );

      // 2) حمّل ملفات YouTube على دفعات متوازية (بحد أقصى 2) مع ETag 304
      for (var i = 0; i < youtubeFiles.length; i += _maxConcurrentRequests) {
        if (_backgroundSyncPaused) {
          _lastYouTubeSync = null;
          debugPrint('⏸️ [hf] YouTube sync paused for active media playback');
          return totalAdded > 0;
        }
        final end =
            (i + _maxConcurrentRequests < youtubeFiles.length)
                ? i + _maxConcurrentRequests
                : youtubeFiles.length;
        final batch = youtubeFiles.sublist(i, end);

        final batchPayloads = await Future.wait(
          batch.map((file) async {
            final safeName = 'hf_yt_${file.replaceAll('/', '_')}';
            final url = '$_hfBaseUrl$file';
            try {
              final res = await _fetchWithEtag(
                client: client,
                url: url,
                cacheFileName: safeName,
                etags: etags,
                timeout: const Duration(seconds: 20),
              );
              if (res.etagUpdated) etagsModified = true;

              if (res.statusCode == 304) {
                if (_loadedCacheFiles.contains(safeName)) {
                  return null; // ✅ هذا الملف بالذات محمّل ومدمج بالفعل
                }
                final expectedCatId = _categoryIdFromYouTubeFile(file);
                final isMergedInLive =
                    mergedFiles.contains(safeName) &&
                    _loadedYouTubeCategoryIds.contains(expectedCatId) &&
                    _liveList.any((c) => c.id == expectedCatId);
                if (isMergedInLive) {
                  _loadedCacheFiles.add(safeName);
                  return null;
                }
                final cached = await _loadSingleCacheFile(safeName);
                if (cached == null || cached.isEmpty) return null;
                return (file: file, safeName: safeName, cat: cached.first);
              }

              if (res.statusCode == 200 && res.decoded != null) {
                final cats = _parseJson(res.decoded);
                if (cats.isEmpty) return null;
                return (file: file, safeName: safeName, cat: cats.first);
              }
            } catch (e) {
              debugPrint('❌ [hf] YouTube fetch fail $safeName: $e');
            }
            return null;
          }),
        );

        for (final item in batchPayloads) {
          if (item == null) continue;
          await _mergeYouTubeCategory(
            item.cat,
            sourceCacheFileName: item.safeName,
          );
          _loadedCacheFiles.add(item.safeName);
          totalAdded += item.cat.items.length;
          debugPrint(
            '🎥 [hf] ${item.cat.id} (+${item.cat.items.length} group) ← ${item.file}',
          );
        }

        await Future.delayed(const Duration(milliseconds: 8));
      }
    } catch (e) {
      debugPrint('❌ [hf] _fetchYouTubeChannels error: $e');
    } finally {
      if (etagsModified) {
        await _saveEtags(etags);
      }
      client.close();
    }

    return totalAdded > 0;
  }

  // هل الـ item هو مجموعة YouTube (تحتوي subItems مع videoSource=youtube)؟
  static bool _isYouTubeGroupItem(RecitationItem item) {
    if (item.videoSource == VideoSource.youtube) return true;
    return item.subItems?.any((s) => s.videoSource == VideoSource.youtube) ??
        false;
  }

  // ══════════════════════════════════════════════════════
  // Force refresh — يجلب YouTube الآن (يتجاوز الـ cooldown)
  // يرجع true لو تم جلب عنصر واحد على الأقل، false في حالة الفشل الكامل
  // ══════════════════════════════════════════════════════

  // ✅ LIVE refresh — يجلب RSS لكل قناة في الـ manifest مباشرة
  // يُحدّث الكاتيغوريز في الذاكرة فوراً (لا يعتمد على CI)
  static Future<bool> _refreshLiveYouTube({int limit = 15}) async {
    var totalAdded = 0;
    final client = http.Client();
    final etags = await _loadEtags();
    var etagsModified = false;

    try {
      // 1) اقرأ manifest (قائمة القنوات) من Hugging Face مع دعم ETag
      final manifestRes = await _fetchWithEtag(
        client: client,
        url: _hfYouTubeManifestUrl,
        cacheFileName: _hfYouTubeManifestCacheFileName,
        etags: etags,
        timeout: const Duration(seconds: 20),
      );
      if (manifestRes.etagUpdated) etagsModified = true;

      dynamic manifest;
      if (manifestRes.statusCode == 200 && manifestRes.decoded != null) {
        manifest = manifestRes.decoded;
      } else {
        final manifestRaw = await _readCacheFileRaw(
          _hfYouTubeManifestCacheFileName,
        );
        if (manifestRaw == null || manifestRaw.trim().isEmpty) {
          debugPrint('❌ YouTube live: manifest not found');
          return false;
        }
        manifest = jsonDecode(manifestRaw);
      }

      if (manifest is! Map<String, dynamic>) {
        debugPrint('❌ YouTube live: invalid manifest format');
        return false;
      }

      final channels = (manifest['channels'] as List?) ?? [];
      if (channels.isEmpty) {
        debugPrint('ℹ️  YouTube live: no channels in manifest');
        return false;
      }
      debugPrint('🎥 YouTube live: ${channels.length} channel(s) in manifest');

      // 2) لكل قناة: اجلب RSS مباشرة، حلّل، ادمج
      for (final raw in channels) {
        if (raw is! Map) continue;
        final ch = Map<String, dynamic>.from(raw);
        final categoryId = canonicalCategoryId(
          ch['categoryId']?.toString() ?? '',
        );
        final channelId = ch['channelId']?.toString() ?? '';
        final channelName = ch['channelName']?.toString() ?? categoryId;

        if (categoryId.isEmpty ||
            channelId.isEmpty ||
            channelId.contains('xxxxx')) {
          debugPrint('⏭️  $categoryId: incomplete config, skipping');
          continue;
        }

        try {
          final rssUrl =
              'https://www.youtube.com/feeds/videos.xml?channel_id=$channelId';
          final cb = DateTime.now().millisecondsSinceEpoch;
          final response = await client
              .get(
                Uri.parse('$rssUrl&t=$cb'),
                headers: const {
                  'Accept': 'application/atom+xml, application/xml, text/xml',
                  'Cache-Control': 'no-cache, no-store, must-revalidate',
                  'Pragma': 'no-cache',
                },
              )
              .timeout(const Duration(seconds: 15));
          if (response.statusCode != 200) {
            debugPrint(
              '❌ $categoryId: RSS fetch failed (${response.statusCode})',
            );
            continue;
          }

          final items = parseYouTubeRss(
            xmlBody: response.body,
            channelName: channelName,
            limit: limit,
          );
          if (items.isEmpty) {
            debugPrint('⚠️  $categoryId: RSS returned 0 videos');
            continue;
          }

          // ادمج في الكاتيغوري عبر المسار الموحد (مع ترتيب الأحدث أولاً وتوحيد المجلدات)
          await _mergeYouTubeCategory(
            RecitationCategory(
              id: categoryId,
              title: channelName,
              emoji: '🎥',
              description: 'فيديوهات يوتيوب',
              gradientColors: const [Color(0xFF8B0000), Color(0xFFFF6347)],
              items: items,
            ),
          );
          final newSubCount = items.fold<int>(
            0,
            (acc, g) => acc + (g.subItems?.length ?? 0),
          );
          final updatedIdx = _liveList.indexWhere((c) => c.id == categoryId);
          final totalSubCount =
              updatedIdx >= 0
                  ? _liveList[updatedIdx].items.fold<int>(
                    0,
                    (acc, g) => acc + (g.subItems?.length ?? 0),
                  )
                  : newSubCount;
          totalAdded += newSubCount;
          debugPrint(
            '🎥 $categoryId: +$newSubCount new, total now $totalSubCount across ${items.length} group(s)',
          );
        } catch (e) {
          debugPrint('❌ $categoryId: live fetch exception: $e');
        }
      }
    } catch (e) {
      debugPrint('❌ YouTube live error: $e');
    } finally {
      if (etagsModified) {
        await _saveEtags(etags);
      }
      client.close();
    }

    if (totalAdded > 0) {
      debugPrint(
        '✅ YouTube live: $totalAdded videos added across manifest channels',
      );
    }
    return totalAdded > 0;
  }

  static Future<bool> forceRefreshYouTube() async {
    debugPrint('🔄 YouTube force refresh requested (live mode)');
    _lastYouTubeSync = null;
    final ok = await _refreshLiveYouTube();
    debugPrint(
      ok
          ? '✅ YouTube force refresh done'
          : '❌ YouTube force refresh failed (no items)',
    );
    return ok;
  }
}

class _CatalogMeta {
  final String title;
  final String emoji;
  final bool isYouTubeOnly;

  const _CatalogMeta({
    required this.title,
    required this.emoji,
    required this.isYouTubeOnly,
  });
}

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:islamic_app/screens/radio/data/recitation_categories_data.dart';
import 'package:islamic_app/screens/radio/models/download_progress_info.dart';
import 'package:islamic_app/screens/radio/video/services/video_download_service.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/models/downloadable_item.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/services/item_download_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  HttpOverrides? previousHttpOverrides;

  setUpAll(() {
    // Allow real loopback 127.0.0.1 HttpServer connections in unit tests.
    previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
  });

  tearDownAll(() {
    HttpOverrides.global = previousHttpOverrides;
  });

  group('DownloadProgressInfo formatting & helpers', () {
    test('formats bytes, speed, ETA, and unknown total cleanly', () {
      expect(DownloadProgressInfo.formatBytes(0), '0 KB');
      expect(DownloadProgressInfo.formatBytes(5120), '5.0 KB');
      expect(DownloadProgressInfo.formatBytes(250 * 1024), '250 KB');
      expect(DownloadProgressInfo.formatBytes(12 * 1024 * 1024 + 400 * 1024), '12.4 MB');
      expect(DownloadProgressInfo.formatBytes(2 * 1024 * 1024 * 1024), '2.00 GB');

      expect(DownloadProgressInfo.formatSpeed(0), '');
      expect(DownloadProgressInfo.formatSpeed(512 * 1024), '512 KB/s');
      expect(DownloadProgressInfo.formatSpeed(1.8 * 1024 * 1024), '1.8 MB/s');

      expect(DownloadProgressInfo.formatEta(null), '');
      expect(DownloadProgressInfo.formatEta(0), '');
      expect(DownloadProgressInfo.formatEta(18), '~18 ث');
      expect(DownloadProgressInfo.formatEta(135), '~2 د 15 ث');
      expect(DownloadProgressInfo.formatEta(120), '~2 د');
      expect(DownloadProgressInfo.formatEta(3660), '~1 س 1 د');

      final known = DownloadProgressInfo(
        id: 'a',
        title: 'سورة الفاتحة',
        kind: DownloadMediaKind.surah,
        url: 'https://example.com/001.mp3',
        status: UnifiedDownloadStatus.downloading,
        receivedBytes: 25 * 1024 * 1024,
        totalBytes: 100 * 1024 * 1024,
        bytesPerSecond: 5 * 1024 * 1024,
      );
      expect(known.hasKnownTotal, isTrue);
      expect(known.progress, closeTo(0.25, 0.001));
      expect(known.percent, 25);
      expect(known.remainingBytes, 75 * 1024 * 1024);
      expect(known.estimatedRemainingSeconds, 15);

      final unknown = DownloadProgressInfo(
        id: 'b',
        title: 'تلاوة',
        kind: DownloadMediaKind.recitation,
        url: 'https://example.com/b.mp3',
        status: UnifiedDownloadStatus.downloading,
        receivedBytes: 5 * 1024 * 1024,
        totalBytes: 0,
        bytesPerSecond: 1024 * 1024,
      );
      expect(unknown.hasKnownTotal, isFalse);
      expect(unknown.progress, 0.0);
      expect(unknown.remainingBytes, 0);
      expect(unknown.estimatedRemainingSeconds, isNull);
    });

    test('parses Content-Range totals accurately', () {
      expect(
        DownloadProgressInfo.parseTotalBytesFromContentRange('bytes 100-999/1000'),
        1000,
      );
      expect(
        DownloadProgressInfo.parseTotalBytesFromContentRange('bytes */54321'),
        54321,
      );
      expect(
        DownloadProgressInfo.parseTotalBytesFromContentRange('bytes 0-99/*'),
        0,
      );
      expect(DownloadProgressInfo.parseTotalBytesFromContentRange(null), 0);
    });

    test('detects shared MP4 URLs and excludes YouTube', () {
      expect(
        DownloadProgressInfo.isSharedMp4Media(
          audioUrl: 'https://cdn.example.com/lecture.mp4',
          videoUrl: 'https://cdn.example.com/lecture.mp4',
          videoSource: VideoSource.direct,
        ),
        isTrue,
      );
      expect(
        DownloadProgressInfo.isSharedMp4Media(
          audioUrl: 'https://cdn.example.com/lecture.mp4?download=1',
          videoUrl: null,
          videoSource: null,
        ),
        isTrue,
      );
      expect(
        DownloadProgressInfo.isSharedMp4Media(
          audioUrl: 'https://cdn.example.com/audio.mp3',
          videoUrl: 'https://cdn.example.com/video.mp4',
          videoSource: VideoSource.direct,
        ),
        isFalse,
      );
      expect(
        DownloadProgressInfo.isSharedMp4Media(
          audioUrl: 'https://www.youtube.com/watch?v=abc123',
          videoUrl: 'https://www.youtube.com/watch?v=abc123',
          videoSource: VideoSource.youtube,
        ),
        isFalse,
      );
    });

    test('maps errors to user-friendly Arabic messages', () {
      expect(
        DownloadProgressInfo.friendlyErrorMessage(const SocketException('offline')),
        contains('انقطع الاتصال'),
      );
      expect(
        DownloadProgressInfo.friendlyErrorMessage(TimeoutException('timeout')),
        contains('انتهت مهلة'),
      );
      expect(
        DownloadProgressInfo.friendlyErrorMessage(const HttpException('HTTP 404')),
        contains('404'),
      );
    });
  });

  group('ItemDownloadService Pause/Resume, Range, and Queue', () {
    late Directory tempDir;
    late HttpServer server;
    late ItemDownloadService service;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tempDir = await Directory.systemTemp.createTemp('item_dl_test_');
      service = ItemDownloadService();
      await service.resetForTesting(baseDirOverride: tempDir);
    });

    tearDown(() async {
      await service.resetForTesting();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('supports HTTP 206 Range resume from persisted .part file', () async {
      final payload = List<int>.generate(16 * 1024, (i) => i % 256);
      final receivedRangeHeaders = <String?>[];
      final releaseSecondHalf = Completer<void>();

      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        final range = req.headers.value(HttpHeaders.rangeHeader);
        receivedRangeHeaders.add(range);

        if (range != null && range.startsWith('bytes=')) {
          final start = int.parse(range.substring(6).split('-').first);
          final slice = payload.sublist(start);
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-${payload.length - 1}/${payload.length}',
          );
          req.response.contentLength = slice.length;
          req.response.add(slice);
          await req.response.close();
          return;
        }

        // First request: send first 6 KB, flush, and wait so test can pause.
        req.response.bufferOutput = false;
        req.response.statusCode = HttpStatus.ok;
        req.response.contentLength = payload.length;
        req.response.add(payload.sublist(0, 6 * 1024));
        await req.response.flush();
        try {
          await releaseSecondHalf.future.timeout(const Duration(seconds: 5));
          req.response.add(payload.sublist(6 * 1024));
          await req.response.close();
        } catch (_) {
          // Client paused and closed connection.
        }
      });

      final url = 'http://127.0.0.1:${server.port}/audio_resume.mp3';
      final item = RecitationItem(
        title: 'تلاوة للاستئناف',
        subtitle: 'اختبار',
        emoji: '🎙️',
        audioUrl: url,
      );
      final itemId = ItemDownloadService.itemIdFromRecitationItem(item);

      await service.downloadItem(item);
      // Wait until service has received the first 6 KB chunk.
      for (var i = 0; i < 60; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final info = service.getProgressInfo(itemId);
        if (info != null && info.receivedBytes >= 6 * 1024) {
          break;
        }
      }

      service.pauseDownload(itemId);
      if (!releaseSecondHalf.isCompleted) releaseSecondHalf.complete();
      await service.waitForIdle();

      final pausedInfo = service.getProgressInfo(itemId);
      expect(pausedInfo, isNotNull);
      expect(pausedInfo!.status, UnifiedDownloadStatus.paused);
      expect(pausedInfo.partPath, isNotNull);
      expect(File(pausedInfo.partPath!).existsSync(), isTrue);
      final pausedBytes = File(pausedInfo.partPath!).lengthSync();
      expect(pausedBytes, greaterThan(0));
      expect(pausedBytes, lessThan(payload.length));

      // Resume: should send Range: bytes=<pausedBytes>- and append cleanly.
      await service.resumeDownload(itemId);
      await service.waitForIdle();

      expect(receivedRangeHeaders.length, greaterThanOrEqualTo(2));
      expect(receivedRangeHeaders.last, 'bytes=$pausedBytes-');
      expect(service.isDownloaded(itemId), isTrue);

      final finalPath = service.getLocalPath(itemId)!;
      expect(await File(finalPath).readAsBytes(), payload);
    });

    test('falls back cleanly to byte 0 when server responds 200 OK instead of 206', () async {
      final payload = List<int>.generate(10 * 1024, (i) => (i * 7) % 256);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final sawRangeHeader = <bool>[];
      server.listen((req) async {
        sawRangeHeader.add(req.headers.value(HttpHeaders.rangeHeader) != null);
        // Always ignore Range and return 200 OK with full payload.
        req.response.statusCode = HttpStatus.ok;
        req.response.contentLength = payload.length;
        req.response.add(payload);
        await req.response.close();
      });

      final url = 'http://127.0.0.1:${server.port}/audio_no_range.mp3';
      final item = RecitationItem(
        title: 'ملف بدون دعم النطاق',
        subtitle: 'اختبار',
        emoji: '🎙️',
        audioUrl: url,
      );
      final itemId = ItemDownloadService.itemIdFromRecitationItem(item);

      // Seed a stale .part file + pending metadata.
      final dir = Directory('${tempDir.path}/items_offline');
      await dir.create(recursive: true);
      final safeName = item.title
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '')
          .replaceAll(RegExp(r'\s+'), '_')
          .trim();
      final finalFile = File('${dir.path}/${safeName}_$itemId.mp3');
      final partFile = File('${finalFile.path}.part');
      await partFile.writeAsBytes(List<int>.filled(2048, 0xAA));

      await service.downloadItem(item);
      await service.waitForIdle();

      expect(sawRangeHeader, contains(true));
      expect(service.isDownloaded(itemId), isTrue);
      final savedBytes = await File(service.getLocalPath(itemId)!).readAsBytes();
      expect(savedBytes, payload);
    });

    test('enforces max 1 active audio download with remaining marked queued', () async {
      final gate = Completer<void>();
      final payload = List<int>.filled(2048, 42);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      var reqCount = 0;
      server.listen((req) async {
        reqCount++;
        if (reqCount == 1) {
          await gate.future;
        }
        req.response.statusCode = HttpStatus.ok;
        req.response.contentLength = payload.length;
        req.response.add(payload);
        await req.response.close();
      });

      final item1 = RecitationItem(
        title: 'ملف 1',
        subtitle: 'س',
        emoji: '🎙️',
        audioUrl: 'http://127.0.0.1:${server.port}/1.mp3',
      );
      final item2 = RecitationItem(
        title: 'ملف 2',
        subtitle: 'س',
        emoji: '🎙️',
        audioUrl: 'http://127.0.0.1:${server.port}/2.mp3',
      );
      final id1 = ItemDownloadService.itemIdFromRecitationItem(item1);
      final id2 = ItemDownloadService.itemIdFromRecitationItem(item2);

      await service.downloadItem(item1);
      await service.downloadItem(item2);

      expect(service.getStatus(id1), ItemDownloadStatus.downloading);
      expect(service.getStatus(id2), ItemDownloadStatus.queued);

      gate.complete();
      await service.waitForIdle();

      expect(service.isDownloaded(id1), isTrue);
      expect(service.isDownloaded(id2), isTrue);
    });
  });

  group('VideoDownloadService Pause/Resume, Range, and Queue', () {
    late Directory tempDir;
    late HttpServer server;
    late VideoDownloadService videoService;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tempDir = await Directory.systemTemp.createTemp('video_dl_test_');
      videoService = VideoDownloadService();
      await videoService.resetForTesting(baseDirOverride: tempDir);
    });

    tearDown(() async {
      await videoService.resetForTesting();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('enforces sequential video queue (1 active, rest queued)', () async {
      final gate = Completer<void>();
      final payload = List<int>.filled(2048, 77);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      var reqCount = 0;
      server.listen((req) async {
        reqCount++;
        if (reqCount == 1) {
          await gate.future;
        }
        req.response.statusCode = HttpStatus.ok;
        req.response.contentLength = payload.length;
        req.response.add(payload);
        await req.response.close();
      });

      final url1 = 'http://127.0.0.1:${server.port}/v1.mp4';
      final url2 = 'http://127.0.0.1:${server.port}/v2.mp4';
      final id1 = VideoDownloadService.videoIdFromUrl(url1);
      final id2 = VideoDownloadService.videoIdFromUrl(url2);

      await videoService.downloadVideo(videoUrl: url1, title: 'فيديو 1');
      await videoService.downloadVideo(videoUrl: url2, title: 'فيديو 2');

      expect(videoService.getStatus(id1), VideoDownloadStatus.downloading);
      expect(videoService.getStatus(id2), VideoDownloadStatus.queued);

      gate.complete();
      await videoService.waitForIdle();

      expect(videoService.isDownloaded(id1), isTrue);
      expect(videoService.isDownloaded(id2), isTrue);
    });

    test('cleans legacy .tmp files on init while preserving .part files for resume', () async {
      final payload = List<int>.generate(8 * 1024, (i) => i % 256);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final rangeHeaders = <String?>[];
      server.listen((req) async {
        final range = req.headers.value(HttpHeaders.rangeHeader);
        rangeHeaders.add(range);
        if (range != null && range.startsWith('bytes=')) {
          final start = int.parse(range.substring(6).split('-').first);
          final slice = payload.sublist(start);
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-${payload.length - 1}/${payload.length}',
          );
          req.response.contentLength = slice.length;
          req.response.add(slice);
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.ok;
        req.response.contentLength = payload.length;
        req.response.add(payload);
        await req.response.close();
      });

      final url = 'http://127.0.0.1:${server.port}/restored.mp4';
      final videoId = VideoDownloadService.videoIdFromUrl(url);
      final dir = Directory('${tempDir.path}/videos_offline');
      await dir.create(recursive: true);

      final legacyTmp = File('${dir.path}/old_file.mp4.tmp');
      await legacyTmp.writeAsBytes([1, 2, 3]);

      final finalFile = File('${dir.path}/فيديو_مستعاد_$videoId.mp4');
      final partFile = File('${finalFile.path}.part');
      await partFile.writeAsBytes(payload.sublist(0, 3 * 1024));

      SharedPreferences.setMockInitialValues({
        'video_pending_keys': [videoId],
        'video_pending_$videoId':
            '{"id":"$videoId","url":"$url","title":"فيديو مستعاد","subtitle":"","partPath":"${partFile.path.replaceAll('\\', '\\\\')}","finalPath":"${finalFile.path.replaceAll('\\', '\\\\')}","receivedBytes":3072,"totalBytes":${payload.length},"status":"paused"}',
      });

      await videoService.init();

      expect(await legacyTmp.exists(), isFalse);
      expect(await partFile.exists(), isTrue);
      expect(videoService.getStatus(videoId), VideoDownloadStatus.paused);
      expect(videoService.activeTasks.map((t) => t.id), contains(videoId));

      await videoService.resumeDownload(videoId);
      await videoService.waitForIdle();

      expect(rangeHeaders, contains('bytes=3072-'));
      expect(videoService.isDownloaded(videoId), isTrue);
      expect(await File(videoService.getLocalPath(videoId)!).readAsBytes(), payload);
    });
  });
}

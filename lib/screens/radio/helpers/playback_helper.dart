// lib/screens/radio/helpers/playback_helper.dart

import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:provider/provider.dart';
import '../data/recitation_categories_data.dart';
import '../models/radio_station.dart';
import '../services/audio_coordinator.dart';
import '../widgets_recitations_screen/rec_item_player_screen.dart';
import '../widgets_recitations_screen/services/item_download_service.dart';
import '../widgets_recitations_screen/services/playlist_service.dart';
import '../video/helpers/video_launcher.dart';

class PlaybackHelper {
  PlaybackHelper._();

  // ══════════════════════════════════════════════════════
  // تشغيل ملف محلي
  // ══════════════════════════════════════════════════════

  static Future<void> playLocalFile({
    required BuildContext context,
    required RecitationItem item,
    required String localPath,
    required Color primary,
  }) async {
    // ✅ التحقق من وجود الملف
    final file = File(localPath);
    final exists = await file.exists();

    if (!exists) {
      if (!context.mounted) return;

      // ✅ حذف المسار الفاسد
      final itemId = ItemDownloadService.itemIdFromRecitationItem(item);
      context.read<ItemDownloadService>().deleteDownload(itemId);

      _showErrorSnack(context, context.tr.radioFileMissingRedownload);
      return;
    }

    PlaylistService().clear();

    final coordinator = context.read<AudioCoordinator>();
    final station = _buildTempStation(
      item: item,
      url: localPath,
      isLocal: true,
    );

    await coordinator.playLocalItem(station: station);

    if (!context.mounted) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RecItemPlayerScreen(
          item: item,
          primary: primary,
          station: station,
          isLocal: true,
          videoUrl: item.videoUrl,
          videoSource: item.videoSource,
          fromPlaylist: false,
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════
  // تشغيل أونلاين
  // ══════════════════════════════════════════════════════

  static void playOnline({
    required BuildContext context,
    required RecitationItem item,
    required Color primary,
  }) {
    if ((item.isYouTube || item.isVideoOnly) && item.hasVideo) {
      VideoLauncher.openSingle(
        context: context,
        item: RecitationSubItem(
          title: item.title,
          subtitle: item.subtitle,
          emoji: item.emoji,
          audioUrl: '',
          imageUrl: item.imageUrl,
          videoUrl: item.videoUrl,
          videoSource: item.videoSource ?? VideoSource.youtube,
          mediaType: MediaType.video,
        ),
        primary: primary,
      );
      return;
    }

    if (!item.hasPlayableAudio) {
      _showErrorSnack(context, context.tr.radioLinkUnavailable);
      return;
    }

    PlaylistService().clear();

    final coordinator = context.read<AudioCoordinator>();
    final station = _buildTempStation(
      item: item,
      url: item.audioUrl!,
      isLocal: false,
    );

    final useSharedEngine = RecItemPlayerScreen.usesSharedVideoAudioEngine(
      audioUrl: item.audioUrl,
      videoUrl: item.videoUrl,
      videoSource: item.videoSource,
      isLocal: false,
    );
    if (useSharedEngine) {
      unawaited(coordinator.stopAll());
    } else {
      coordinator.playOnlineRadio(station);
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RecItemPlayerScreen(
          item: item,
          primary: primary,
          station: station,
          isLocal: false,
          videoUrl: item.videoUrl,
          videoSource: item.videoSource,
          fromPlaylist: false,
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════
  // تشغيل تلقائي (يحدد المصدر المناسب)
  // ══════════════════════════════════════════════════════

  static Future<void> playAuto({
    required BuildContext context,
    required RecitationItem item,
    required Color primary,
    required ItemDownloadService downloadService,
  }) async {
    if ((item.isYouTube || item.isVideoOnly) && item.hasVideo) {
      VideoLauncher.openSingle(
        context: context,
        item: RecitationSubItem(
          title: item.title,
          subtitle: item.subtitle,
          emoji: item.emoji,
          audioUrl: '',
          imageUrl: item.imageUrl,
          videoUrl: item.videoUrl,
          videoSource: item.videoSource ?? VideoSource.youtube,
          mediaType: MediaType.video,
        ),
        primary: primary,
      );
      return;
    }

    // ✅ تحقق من التحميل أولاً
    final itemId = ItemDownloadService.itemIdFromRecitationItem(item);
    final localPath = downloadService.getLocalPath(itemId);

    if (localPath != null) {
      await playLocalFile(
        context: context,
        item: item,
        localPath: localPath,
        primary: primary,
      );
      return;
    }

    // ✅ تشغيل أونلاين
    if (item.hasPlayableAudio) {
      playOnline(
        context: context,
        item: item,
        primary: primary,
      );
      return;
    }

    if (context.mounted) {
      _showErrorSnack(context, context.tr.radioLinkUnavailable);
    }
  }

  // ══════════════════════════════════════════════════════
  // مساعدات داخلية
  // ══════════════════════════════════════════════════════

  static IslamicRadioStation _buildTempStation({
    required RecitationItem item,
    required String url,
    required bool isLocal,
  }) {
    return IslamicRadioStation(
      id: url.hashCode.abs(),
      name: item.title,
      nameEn: item.title,
      url: url,
      category: 'تلاوات',
      categoryEn: 'Recitations',
      description: isLocal ? '${item.subtitle} • أوفلاين' : item.subtitle,
      descriptionEn: isLocal ? '${item.subtitle} • Offline' : item.subtitle,
      iconEmoji: item.emoji,
      imageUrl: item.imageUrl,
    );
  }

  static void _showErrorSnack(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: GoogleFonts.cairo(),
        ),
        backgroundColor: Colors.red,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  // ══ مساعد لبناء station من SubItem ══
  static IslamicRadioStation stationFromSubItem({
    required RecitationSubItem subItem,
    required RecitationItem parentItem,
    String? localPath,
  }) {
    final url = localPath ?? subItem.audioUrl;
    return IslamicRadioStation(
      id: url.hashCode.abs(),
      name: subItem.title,
      nameEn: subItem.title,
      url: url,
      category: parentItem.title,
      categoryEn: 'Recitations',
      description:
          localPath != null ? '${subItem.subtitle} • أوفلاين' : subItem.subtitle,
      descriptionEn:
          localPath != null ? '${subItem.subtitle} • Offline' : subItem.subtitle,
      iconEmoji: subItem.emoji,
      imageUrl: subItem.imageUrl ?? parentItem.imageUrl,
    );
  }

  // ══ مساعد لبناء RecitationItem من SubItem ══
  static RecitationItem itemFromSubItem({
    required RecitationSubItem subItem,
    required RecitationItem parentItem,
    String? localPath,
  }) {
    return RecitationItem(
      title: subItem.title,
      subtitle: subItem.subtitle,
      emoji: subItem.emoji,
      imageUrl: subItem.imageUrl ?? parentItem.imageUrl,
      audioUrl: localPath ?? subItem.audioUrl,
      videoUrl: subItem.videoUrl,
      videoSource: subItem.videoSource,
      mediaType: subItem.mediaType,
    );
  }
}
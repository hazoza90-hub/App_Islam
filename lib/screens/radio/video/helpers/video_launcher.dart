// lib/screens/radio/video/video_launcher.dart

import 'package:flutter/material.dart';
import '../../data/recitation_categories_data.dart';
import '../youtube_video_screen.dart';
import '../video_feed_screen.dart';
import '../video_player_screen.dart';

class VideoLauncher {
  VideoLauncher._();

  /// فتح فيديو واحد (مع قائمة اختيارية لبقية فيديوهات نفس المجموعة)
  static void openSingle({
    required BuildContext context,
    required RecitationSubItem item,
    required Color primary,
    List<RecitationSubItem>? playlist,
    int initialIndex = 0,
  }) {
    if (item.isYouTube) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder:
              (_) => YoutubeVideoScreen(
                url: item.videoUrl!,
                title: item.title,
                subtitle: item.subtitle,
                primary: primary,
                publishedAt: item.publishedAt,
                playlist: playlist,
                initialIndex: initialIndex,
              ),
        ),
      );
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VideoPlayerScreen(item: item, primary: primary),
      ),
    );
  }

  /// فتح Feed مثل TikTok
  static void openFeed({
    required BuildContext context,
    required List<RecitationSubItem> videos,
    required Color primary,
    required String categoryTitle,
    int initialIndex = 0,
  }) {
    // ✅ فلتر صارم للعناصر المرئية المباشرة فقط (لا يمر أي رابط يوتيوب إلى VideoFeedScreen)
    final directVideos =
        videos
            .where((v) => v.hasVideo && v.isDirectVideo && !v.isYouTube)
            .toList();

    if (directVideos.isEmpty) {
      final ytFallback = videos.where((v) => v.hasVideo && v.isYouTube).toList();
      if (ytFallback.isNotEmpty) {
        openSingle(
          context: context,
          item: ytFallback.first,
          primary: primary,
          playlist: ytFallback,
          initialIndex: 0,
        );
      }
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder:
            (_) => VideoFeedScreen(
              videos: directVideos,
              initialIndex: initialIndex.clamp(0, directVideos.length - 1),
              primary: primary,
              categoryTitle: categoryTitle,
            ),
      ),
    );
  }
}

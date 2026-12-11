import 'dart:async';
import 'package:flutter/material.dart';

import '../models/recitation_models.dart';
import 'services/youtube_player_session.dart';

/// واجهة توافقية تفوّض تشغيل اليوتيوب مباشرة إلى [YouTubePlayerSession] الموحد
/// حتى لا يتكسر أي استدعاء قديم، وتُبقي استخراج معرّف الفيديو متاحاً للاختبارات.
class YoutubeVideoScreen extends StatefulWidget {
  final String url;
  final String title;
  final String subtitle;
  final Color primary;
  final String? publishedAt;
  final List<RecitationSubItem>? playlist;
  final int initialIndex;

  const YoutubeVideoScreen({
    super.key,
    required this.url,
    required this.title,
    required this.subtitle,
    required this.primary,
    this.publishedAt,
    this.playlist,
    this.initialIndex = 0,
  });

  /// استخراج معرّف الفيديو من جميع صيغ روابط يوتيوب الشائعة.
  @visibleForTesting
  static String? extractYouTubeVideoId(String url) =>
      YouTubePlayerSession.extractYouTubeVideoId(url);

  @override
  State<YoutubeVideoScreen> createState() => _YoutubeVideoScreenState();
}

class _YoutubeVideoScreenState extends State<YoutubeVideoScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        YouTubePlayerSession().open(
          url: widget.url,
          title: widget.title,
          subtitle: widget.subtitle,
          primary: widget.primary,
          publishedAt: widget.publishedAt,
          playlist: widget.playlist,
          initialIndex: widget.initialIndex,
        ),
      );
      if (mounted && Navigator.canPop(context)) {
        Navigator.pop(context);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return const SizedBox.shrink();
  }
}

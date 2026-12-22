import 'dart:async';

import 'package:flutter/material.dart';
import 'package:islamic_app/screens/radio/video/services/youtube_player_session.dart';

/// Unified Channels video route that delegates playback directly to the single
/// app-wide [YouTubePlayerSession] + [GlobalYouTubePlayerOverlay].
///
/// Rich video details (description, favorite, watch later, channel info,
/// comments, and suggested videos) render inside the overlay's expanded body
/// while keeping one shared WebView and enabling floating PiP and fullscreen
/// with zero reload.
class VideoPlayerScreen extends StatefulWidget {
  final String videoId;
  final String title;
  final String channelTitle;
  final String channelId;
  final String viewCount;
  final String publishedAt;

  const VideoPlayerScreen({
    super.key,
    required this.videoId,
    required this.title,
    required this.channelTitle,
    this.channelId = '',
    this.viewCount = '',
    this.publishedAt = '',
  });

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final primary =
          mounted ? Theme.of(context).colorScheme.primary : const Color(0xFF123C33);
      unawaited(
        YouTubePlayerSession().open(
          url: 'https://www.youtube.com/watch?v=${widget.videoId}',
          title: widget.title,
          subtitle: widget.channelTitle,
          primary: primary,
          publishedAt: widget.publishedAt.isNotEmpty ? widget.publishedAt : null,
          isChannelVideo: true,
          channelId: widget.channelId,
          viewCount: widget.viewCount,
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

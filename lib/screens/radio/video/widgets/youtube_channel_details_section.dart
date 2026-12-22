// lib/screens/radio/video/widgets/youtube_channel_details_section.dart

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/screens/channels/features/favorites_manager.dart';
import 'package:islamic_app/screens/channels/services/channel_usage_service.dart';
import 'package:islamic_app/screens/channels/services/video_history_service.dart';
import 'package:islamic_app/screens/channels/services/video_suggestions_service.dart';
import 'package:islamic_app/screens/channels/services/youtube_service.dart';

import '../../widgets/cached_image_widget.dart';
import '../services/youtube_player_session.dart';

/// Displays rich Channels-section metadata (description, favorite, watch later,
/// channel card, comments, and suggested videos) right below the unified
/// [YouTubePlayerSession] viewport when opened from the Channels tab.
class YouTubeChannelDetailsSection extends StatefulWidget {
  final YouTubePlayerSession session;
  final String videoId;
  final String channelId;
  final String channelTitle;
  final String viewCount;
  final Color cardBg;
  final Color textColor;
  final Color subColor;
  final Color borderColor;
  final double bottomPadding;

  const YouTubeChannelDetailsSection({
    super.key,
    required this.session,
    required this.videoId,
    required this.channelId,
    required this.channelTitle,
    required this.viewCount,
    required this.cardBg,
    required this.textColor,
    required this.subColor,
    required this.borderColor,
    required this.bottomPadding,
  });

  @override
  State<YouTubeChannelDetailsSection> createState() =>
      _YouTubeChannelDetailsSectionState();
}

class _YouTubeChannelDetailsSectionState
    extends State<YouTubeChannelDetailsSection> {
  VideoDetails? _details;
  ChannelInfo? _channelInfo;
  List<YoutubeComment> _comments = const [];
  List<YoutubeVideo> _suggestions = const [];
  FavoritesManager? _favorites;

  bool _loadingDetails = true;
  bool _loadingComments = true;
  bool _loadingSuggestions = true;
  bool _descriptionExpanded = false;
  bool _isFavorite = false;
  bool _isWatchLater = false;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAll());
  }

  @override
  void didUpdateWidget(covariant YouTubeChannelDetailsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoId != widget.videoId) {
      unawaited(_loadAll());
    }
  }

  Future<void> _loadAll() async {
    final token = ++_loadToken;
    final vid = widget.videoId;
    if (vid.isEmpty) return;

    setState(() {
      _details = null;
      _channelInfo = null;
      _comments = const [];
      _suggestions = const [];
      _loadingDetails = true;
      _loadingComments = true;
      _loadingSuggestions = true;
      _descriptionExpanded = false;
    });

    final channelKey =
        widget.channelId.isNotEmpty ? widget.channelId : widget.channelTitle;
    unawaited(
      ChannelUsageService.markVideoStarted(
        channelId: channelKey,
        videoId: vid,
      ),
    );
    unawaited(VideoHistoryService.markAsShown(vid));

    try {
      final fav = await FavoritesManager.getInstance();
      if (mounted && token == _loadToken) {
        setState(() {
          _favorites = fav;
          _isFavorite = fav.isVideoFavorite(vid);
          _isWatchLater = fav.isInWatchLater(vid);
        });
      }
    } catch (_) {}

    unawaited(_loadDetailsAndComments(vid, token));
    unawaited(_loadSuggestions(vid, token));
  }

  Future<void> _loadDetailsAndComments(String vid, int token) async {
    try {
      final details = await YoutubeService.getVideoFullDetails(vid);
      if (!mounted || token != _loadToken) return;
      setState(() {
        _details = details;
        _loadingDetails = false;
      });

      final chId =
          widget.channelId.isNotEmpty
              ? widget.channelId
              : (details?.channelId ?? '');
      if (chId.isNotEmpty) {
        final info = await YoutubeService.getChannelInfo(chId);
        if (mounted && token == _loadToken) {
          setState(() => _channelInfo = info);
        }
      }
    } catch (_) {
      if (mounted && token == _loadToken) {
        setState(() => _loadingDetails = false);
      }
    }

    try {
      final comments = await YoutubeService.getVideoComments(vid);
      if (mounted && token == _loadToken) {
        setState(() {
          _comments = comments;
          _loadingComments = false;
        });
      }
    } catch (_) {
      if (mounted && token == _loadToken) {
        setState(() => _loadingComments = false);
      }
    }
  }

  Future<void> _loadSuggestions(String vid, int token) async {
    try {
      final suggestions = await VideoSuggestionsService.getSuggestions(
        currentVideoId: vid,
        channelId: widget.channelId,
        channelTitle: widget.channelTitle,
        maxResults: 12,
      );
      if (mounted && token == _loadToken) {
        setState(() {
          _suggestions = suggestions;
          _loadingSuggestions = false;
        });
      }
    } catch (_) {
      if (mounted && token == _loadToken) {
        setState(() => _loadingSuggestions = false);
      }
    }
  }

  YoutubeVideo _asYoutubeVideo() {
    return YoutubeVideo(
      id: widget.videoId,
      title: _details?.title ?? widget.session.title,
      description: _details?.description ?? '',
      thumbnail: 'https://i.ytimg.com/vi/${widget.videoId}/hqdefault.jpg',
      channelTitle: _details?.channelTitle ?? widget.channelTitle,
      channelId:
          widget.channelId.isNotEmpty
              ? widget.channelId
              : (_details?.channelId ?? ''),
      publishedAt: _details?.publishedAt ?? DateTime.now(),
      viewCount: _details?.viewCount ?? widget.viewCount,
      likeCount: _details?.likeCount ?? '0',
      commentCount: _details?.commentCount ?? '0',
      duration: _details?.duration ?? '',
      url: 'https://www.youtube.com/watch?v=${widget.videoId}',
    );
  }

  Future<void> _toggleFavorite() async {
    final fav = _favorites ?? await FavoritesManager.getInstance();
    _favorites = fav;
    final video = _asYoutubeVideo();
    if (_isFavorite) {
      await fav.removeVideoFromFavorites(widget.videoId);
    } else {
      await fav.addVideoToFavorites(video);
    }
    if (!mounted) return;
    setState(() => _isFavorite = !_isFavorite);
  }

  Future<void> _toggleWatchLater() async {
    final fav = _favorites ?? await FavoritesManager.getInstance();
    _favorites = fav;
    await fav.toggleWatchLater(_asYoutubeVideo());
    if (!mounted) return;
    setState(() => _isWatchLater = fav.isInWatchLater(widget.videoId));
  }

  @override
  Widget build(BuildContext context) {
    final primary = widget.session.primaryColor;
    final description = _details?.description.trim() ?? '';
    final views =
        (_details?.viewCount.isNotEmpty ?? false)
            ? _details!.viewCount
            : widget.viewCount;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 4, 16, widget.bottomPadding + 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Favorite / Watch Later / Views row
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _ActionChip(
                icon:
                    _isFavorite
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                label: _isFavorite ? 'مفضلة' : 'أضف للمفضلة',
                active: _isFavorite,
                activeColor: Colors.redAccent,
                cardBg: widget.cardBg,
                textColor: widget.textColor,
                borderColor: widget.borderColor,
                onTap: () => unawaited(_toggleFavorite()),
              ),
              _ActionChip(
                icon:
                    _isWatchLater
                        ? Icons.bookmark_rounded
                        : Icons.bookmark_border_rounded,
                label: _isWatchLater ? 'محفوظ للمشاهدة' : 'المشاهدة لاحقاً',
                active: _isWatchLater,
                activeColor: primary,
                cardBg: widget.cardBg,
                textColor: widget.textColor,
                borderColor: widget.borderColor,
                onTap: () => unawaited(_toggleWatchLater()),
              ),
              if (views.isNotEmpty && views != '0')
                Text(
                  '$views مشاهدة',
                  style: GoogleFonts.cairo(
                    fontSize: 12,
                    color: widget.subColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),

          // Channel info card
          if (_channelInfo != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: widget.cardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: widget.borderColor),
              ),
              child: Row(
                children: [
                  ClipOval(
                    child: SizedBox(
                      width: 38,
                      height: 38,
                      child:
                          CachedImageWidget.isValidImageUrl(
                                _channelInfo!.thumbnail,
                              )
                              ? CachedImageWidget(
                                imageUrl: _channelInfo!.thumbnail,
                                width: 38,
                                height: 38,
                                fit: BoxFit.cover,
                              )
                              : Container(
                                color: primary.withValues(alpha: 0.14),
                                child: Icon(
                                  Icons.person_rounded,
                                  color: primary,
                                  size: 20,
                                ),
                              ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _channelInfo!.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.cairo(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: widget.textColor,
                          ),
                        ),
                        if (_channelInfo!.subscriberCount.isNotEmpty)
                          Text(
                            '${_channelInfo!.subscriberCount} مشترك',
                            style: GoogleFonts.cairo(
                              fontSize: 11.5,
                              color: widget.subColor,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],

          // Description
          if (_loadingDetails) ...[
            const SizedBox(height: 14),
            Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: primary,
                ),
              ),
            ),
          ] else if (description.isNotEmpty) ...[
            const SizedBox(height: 12),
            GestureDetector(
              onTap:
                  () => setState(
                    () => _descriptionExpanded = !_descriptionExpanded,
                  ),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: widget.cardBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: widget.borderColor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      description,
                      maxLines: _descriptionExpanded ? null : 3,
                      overflow:
                          _descriptionExpanded
                              ? TextOverflow.visible
                              : TextOverflow.ellipsis,
                      style: GoogleFonts.cairo(
                        fontSize: 12.5,
                        height: 1.55,
                        color: widget.textColor.withValues(alpha: 0.9),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _descriptionExpanded ? 'عرض أقل' : 'عرض المزيد',
                      style: GoogleFonts.cairo(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],

          // Comments preview
          const SizedBox(height: 16),
          Text(
            'التعليقات${_comments.isNotEmpty ? ' (${_comments.length})' : ''}',
            style: GoogleFonts.cairo(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: widget.textColor,
            ),
          ),
          const SizedBox(height: 8),
          if (_loadingComments)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: LinearProgressIndicator(
                minHeight: 2,
                color: primary,
                backgroundColor: widget.borderColor,
              ),
            )
          else if (_comments.isEmpty)
            Text(
              'لا توجد تعليقات متاحة حالياً',
              style: GoogleFonts.cairo(fontSize: 12, color: widget.subColor),
            )
          else
            Column(
              children: _comments
                  .take(8)
                  .map(
                    (c) => Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: widget.cardBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: widget.borderColor),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            c.authorName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.cairo(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: primary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            c.text,
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.cairo(
                              fontSize: 12,
                              height: 1.45,
                              color: widget.textColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                  .toList(growable: false),
            ),

          // Suggested videos
          const SizedBox(height: 16),
          Text(
            'فيديوهات مقترحة',
            style: GoogleFonts.cairo(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: widget.textColor,
            ),
          ),
          const SizedBox(height: 8),
          if (_loadingSuggestions)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: LinearProgressIndicator(
                minHeight: 2,
                color: primary,
                backgroundColor: widget.borderColor,
              ),
            )
          else if (_suggestions.isEmpty)
            Text(
              'لا توجد اقتراحات حالياً',
              style: GoogleFonts.cairo(fontSize: 12, color: widget.subColor),
            )
          else
            Column(
              children: _suggestions
                  .map(
                    (v) => GestureDetector(
                      onTap: () {
                        unawaited(
                          widget.session.open(
                            url:
                                v.url.isNotEmpty
                                    ? v.url
                                    : 'https://www.youtube.com/watch?v=${v.id}',
                            title: v.title,
                            subtitle: v.channelTitle,
                            primary: primary,
                            publishedAt: v.publishedAt.toIso8601String(),
                            isChannelVideo: true,
                            channelId: v.channelId,
                            viewCount: v.viewCount,
                          ),
                        );
                      },
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: widget.cardBg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: widget.borderColor),
                        ),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: SizedBox(
                                width: 108,
                                height: 62,
                                child: CachedImageWidget(
                                  imageUrl:
                                      v.thumbnail.isNotEmpty
                                          ? v.thumbnail
                                          : 'https://i.ytimg.com/vi/${v.id}/mqdefault.jpg',
                                  width: 108,
                                  height: 62,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    v.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.cairo(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: widget.textColor,
                                      height: 1.35,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    v.channelTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.cairo(
                                      fontSize: 11,
                                      color: widget.subColor,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                  .toList(growable: false),
            ),
        ],
      ),
    );
  }
}

class _ActionChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final Color activeColor;
  final Color cardBg;
  final Color textColor;
  final Color borderColor;
  final VoidCallback onTap;

  const _ActionChip({
    required this.icon,
    required this.label,
    required this.active,
    required this.activeColor,
    required this.cardBg,
    required this.textColor,
    required this.borderColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: active ? activeColor.withValues(alpha: 0.14) : cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: active ? activeColor.withValues(alpha: 0.45) : borderColor,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: active ? activeColor : textColor),
            const SizedBox(width: 5),
            Text(
              label,
              style: GoogleFonts.cairo(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: active ? activeColor : textColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

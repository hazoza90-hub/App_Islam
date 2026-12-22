// lib/screens/radio/video/widgets/youtube_channel_details_section.dart

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/screens/channels/features/favorites_manager.dart';
import 'package:islamic_app/screens/channels/scholar_profile_youtube_screen.dart';
import 'package:islamic_app/screens/channels/services/channel_metadata_registry.dart';
import 'package:islamic_app/screens/channels/services/channel_usage_service.dart';
import 'package:islamic_app/screens/channels/services/user_interest_service.dart';
import 'package:islamic_app/screens/channels/services/video_history_service.dart';
import 'package:islamic_app/screens/channels/services/video_suggestions_service.dart';
import 'package:islamic_app/screens/channels/services/youtube_service.dart';

import '../../widgets/cached_image_widget.dart';
import '../services/youtube_player_session.dart';

/// Displays rich Channels-section metadata (channel card rendered in 0ms from
/// [ChannelMetadataRegistry], favorite, watch later, autoplay toggle, next
/// suggested button, description, comments, and suggested videos) right below
/// the unified [YouTubePlayerSession] viewport.
class YouTubeChannelDetailsSection extends StatefulWidget {
  final YouTubePlayerSession session;
  final String videoId;
  final String channelId;
  final String channelTitle;
  final String viewCount;
  final String channelAvatarUrl;
  final String channelSubscribers;
  final GlobalKey<NavigatorState>? navigatorKey;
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
    this.channelAvatarUrl = '',
    this.channelSubscribers = '',
    this.navigatorKey,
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
  static const Duration _deferredFetchDelay = Duration(milliseconds: 650);

  VideoDetails? _details;
  ChannelInfo? _channelInfo;
  ChannelMetadata? _registryMeta;
  List<YoutubeComment> _comments = const [];
  List<YoutubeVideo> _suggestions = const [];
  FavoritesManager? _favorites;

  Timer? _deferredFetchTimer;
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

  @override
  void dispose() {
    _deferredFetchTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadAll() async {
    final token = ++_loadToken;
    _deferredFetchTimer?.cancel();
    final vid = widget.videoId;
    if (vid.isEmpty) return;

    // Instant 0ms lookup from channels.json registry (no network wait!)
    final instantMeta = ChannelMetadataRegistry.lookup(
      channelId: widget.channelId,
      channelTitle: widget.channelTitle,
    );

    setState(() {
      _details = null;
      _channelInfo = null;
      _registryMeta = instantMeta;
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

    // Defer heavy secondary fetches so they never compete with the WebView's
    // initial video frame load.
    _deferredFetchTimer = Timer(_deferredFetchDelay, () {
      if (!mounted || token != _loadToken) return;
      unawaited(_loadDetailsAndComments(vid, token));
      unawaited(_loadSuggestions(vid, token));
    });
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
      // Only fetch channel info from network if we don't already have avatar & subs
      final hasInstantAvatar =
          widget.channelAvatarUrl.isNotEmpty ||
          (_registryMeta?.avatarUrl.isNotEmpty ?? false);
      final hasInstantSubs =
          widget.channelSubscribers.isNotEmpty ||
          (_registryMeta?.subscribersFormatted.isNotEmpty ?? false);
      if (chId.isNotEmpty && (!hasInstantAvatar || !hasInstantSubs)) {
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
      if (mounted && token != _loadToken) return;
      final nextBest =
          VideoSuggestionsService.pickAutoplayNext(suggestions: suggestions) ??
          (suggestions.isNotEmpty ? suggestions.first : null);
      widget.session.setSuggestedNextVideo(nextBest);
      setState(() {
        _suggestions = suggestions;
        _loadingSuggestions = false;
      });
    } catch (_) {
      if (mounted && token == _loadToken) {
        setState(() => _loadingSuggestions = false);
      }
    }
  }

  void _openScholarProfile() {
    final resolvedChannelId =
        widget.channelId.isNotEmpty
            ? widget.channelId
            : (_details?.channelId ?? _registryMeta?.channelId ?? '');
    final resolvedTitle =
        widget.channelTitle.isNotEmpty
            ? widget.channelTitle
            : (_channelInfo?.title ?? _registryMeta?.name ?? '');
    final avatarUrl = _effectiveChannelAvatar;
    final subs = _effectiveChannelSubscribers;

    final scholarMap =
        _registryMeta?.scholar ??
        ChannelMetadataRegistry.lookup(
          channelId: resolvedChannelId,
          channelTitle: resolvedTitle,
        )?.scholar ??
        ChannelMetadataRegistry.buildFallbackScholar(
          channelId: resolvedChannelId,
          channelTitle: resolvedTitle,
          avatarUrl: avatarUrl,
          subscribers: subs,
        );

    widget.session.minimize();
    final nav = widget.navigatorKey?.currentState ?? Navigator.maybeOf(context);
    if (nav == null) return;
    nav.push(
      MaterialPageRoute(
        builder: (_) => ScholarProfileYoutubeScreen(scholar: scholarMap),
      ),
    );
  }

  String get _effectiveChannelName {
    if (_channelInfo?.title.isNotEmpty == true) return _channelInfo!.title;
    if (_registryMeta?.name.isNotEmpty == true) return _registryMeta!.name;
    return widget.channelTitle;
  }

  String get _effectiveChannelAvatar {
    if (widget.channelAvatarUrl.isNotEmpty) return widget.channelAvatarUrl;
    if (_registryMeta?.avatarUrl.isNotEmpty == true) {
      return _registryMeta!.avatarUrl;
    }
    return _channelInfo?.thumbnail ?? '';
  }

  String get _effectiveChannelSubscribers {
    if (widget.channelSubscribers.isNotEmpty) return widget.channelSubscribers;
    if (_registryMeta?.subscribersFormatted.isNotEmpty == true) {
      return _registryMeta!.subscribersFormatted;
    }
    final raw = _channelInfo?.subscriberCount ?? '';
    return raw.isNotEmpty ? ChannelMetadataRegistry.formatSubscribers(raw) : '';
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

  void _openSuggestedVideo(YoutubeVideo v) {
    final meta = ChannelMetadataRegistry.lookup(
      channelId: v.channelId,
      channelTitle: v.channelTitle,
    );
    // Fire-and-forget click tracking (NEVER await before opening!)
    unawaited(
      UserInterestService.trackVideoClick(
        videoId: v.id,
        channelId: v.channelId,
        channelTitle: v.channelTitle,
        videoTitle: v.title,
        description: v.description,
      ),
    );
    unawaited(
      widget.session.open(
        url:
            v.url.isNotEmpty
                ? v.url
                : 'https://www.youtube.com/watch?v=${v.id}',
        title: v.title,
        subtitle: v.channelTitle,
        primary: widget.session.primaryColor,
        publishedAt: v.publishedAt.toIso8601String(),
        isChannelVideo: true,
        channelId: v.channelId,
        viewCount: v.viewCount,
        channelAvatarUrl: meta?.avatarUrl ?? '',
        channelSubscribers: meta?.subscribersFormatted ?? '',
        description: v.description,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final primary = widget.session.primaryColor;
    final description = _details?.description.trim() ?? '';
    final views =
        (_details?.viewCount.isNotEmpty ?? false)
            ? _details!.viewCount
            : widget.viewCount;
    final channelName = _effectiveChannelName;
    final channelAvatar = _effectiveChannelAvatar;
    final channelSubs = _effectiveChannelSubscribers;
    final nextSuggested = widget.session.suggestedNextVideo;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 4, 16, widget.bottomPadding + 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Action chips: Favorite, Watch Later, Autoplay Next, Views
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
              _ActionChip(
                icon:
                    widget.session.autoplayNext
                        ? Icons.playlist_play_rounded
                        : Icons.pause_circle_outline_rounded,
                label:
                    widget.session.autoplayNext
                        ? 'تشغيل تلقائي: مفعّل'
                        : 'تشغيل تلقائي: متوقف',
                active: widget.session.autoplayNext,
                activeColor: primary,
                cardBg: widget.cardBg,
                textColor: widget.textColor,
                borderColor: widget.borderColor,
                onTap: () => unawaited(widget.session.toggleAutoplayNext()),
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

          // Next Suggested Video quick button
          if (nextSuggested != null) ...[
            const SizedBox(height: 10),
            InkWell(
              onTap: () => _openSuggestedVideo(nextSuggested),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: primary.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: primary.withValues(alpha: 0.28)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.skip_next_rounded, color: primary, size: 20),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'التالي المقترح: ${nextSuggested.title}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.cairo(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: widget.textColor,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'تشغيل',
                      style: GoogleFonts.cairo(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],

          // Tappable Channel Info Card (0ms from channels.json!)
          if (channelName.isNotEmpty) ...[
            const SizedBox(height: 12),
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: _openScholarProfile,
                borderRadius: BorderRadius.circular(14),
                child: Container(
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
                          width: 42,
                          height: 42,
                          child:
                              CachedImageWidget.isValidImageUrl(channelAvatar)
                                  ? CachedImageWidget(
                                    imageUrl: channelAvatar,
                                    width: 42,
                                    height: 42,
                                    fit: BoxFit.cover,
                                  )
                                  : Container(
                                    color: primary.withValues(alpha: 0.14),
                                    child: Icon(
                                      Icons.person_rounded,
                                      color: primary,
                                      size: 22,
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
                              channelName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.cairo(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                color: widget.textColor,
                              ),
                            ),
                            if (channelSubs.isNotEmpty)
                              Text(
                                channelSubs,
                                style: GoogleFonts.cairo(
                                  fontSize: 11.5,
                                  color: widget.subColor,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Text(
                          'عرض القناة',
                          style: GoogleFonts.cairo(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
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
                      onTap: () => _openSuggestedVideo(v),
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

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:islamic_app/languages/app_localizations.dart';
import 'package:islamic_app/screens/radio/data/radio_data.dart';
import 'package:islamic_app/screens/radio/recitation_surahs_screen.dart';
import 'package:islamic_app/screens/radio/services/Radio_Intillegence.dart';
import 'package:islamic_app/screens/radio/services/audio_coordinator.dart';
import 'package:islamic_app/screens/radio/models/player_snapshot.dart';
import 'package:islamic_app/screens/radio/widgets_recitations_screen/services/playlist_service.dart';
import 'package:islamic_app/screens/radio/widgets_radio_screen/player_image_widget.dart';
import 'package:islamic_app/screens/radio/widgets_radio_screen/theme/radio_colors.dart';
import 'package:islamic_app/screens/radio/widgets_radio_screen/theme/radio_shapes.dart';
import 'package:provider/provider.dart';

/// مشغل موحد: لا يقرأ حالة أي خدمة مباشرة، بل يعتمد فقط على المنسق.
class ModernBottomPlayer extends StatelessWidget {
  final Color primary;
  final bool isTablet;
  final EdgeInsets safePadding;
  final AnimationController equalizerController;

  const ModernBottomPlayer({
    super.key,
    required this.primary,
    required this.isTablet,
    required this.safePadding,
    required this.equalizerController,
  });

  @override
  Widget build(BuildContext context) {
    return Selector<AudioCoordinator, _PlayerViewState>(
      selector: (_, coordinator) => _PlayerViewState(
        snapshot: coordinator.snapshot,
        position: coordinator.position,
        duration: coordinator.duration,
        bufferedPosition: coordinator.bufferedPosition,
      ),
      builder: (_, state, __) {
        final snapshot = state.snapshot;
        if (!snapshot.hasActivePlayer) return const SizedBox.shrink();

        final coordinator = context.read<AudioCoordinator>();
        final imageSize = RadioSizes.playerImageSize(isTablet);
        final controlSize = RadioSizes.controlButtonSize(isTablet);
        final playSize = RadioSizes.mainPlayButtonSize(isTablet);

        return RepaintBoundary(
          child: Container(
            padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + safePadding.bottom),
            decoration: RadioShapes.bottomPlayerDecoration(context),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: imageSize,
                        height: imageSize,
                        child: PlayerImageWidget(
                          imageUrl: snapshot.imageUrl,
                          imageAsset: snapshot.imageAsset,
                          emoji: snapshot.emoji,
                          primary: primary,
                          isPlaying: snapshot.isPlaying,
                          equalizerController: equalizerController,
                          alignment: const Alignment(0, -0.55),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _LiveIndicator(
                            controller: equalizerController,
                            isOnline: snapshot.isOnline,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            snapshot.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.cairo(
                              fontSize: RadioSizes.playerNameSize(isTablet),
                              fontWeight: FontWeight.w700,
                              color: RadioColors.playerText(context),
                            ),
                          ),
                          Text(
                            snapshot.error ?? snapshot.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.cairo(
                              fontSize: 10,
                              color: snapshot.error == null
                                  ? RadioColors.playerSubText(context)
                                  : Colors.red.shade300,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (snapshot.canGoPrevious)
                      _ControlButton(
                        icon: Icons.skip_previous_rounded,
                        size: controlSize,
                        onTap: coordinator.playPrevious,
                      ),
                    _PlayButton(
                      isPlaying: snapshot.isPlaying,
                      isBuffering: snapshot.isBuffering,
                      primary: primary,
                      size: playSize,
                      onTap: snapshot.isBuffering
                          ? null
                          : (snapshot.error == null
                              ? coordinator.togglePlayPause
                              : coordinator.retryCurrent),
                    ),
                    if (snapshot.canGoNext)
                      _ControlButton(
                        icon: Icons.skip_next_rounded,
                        size: controlSize,
                        onTap: coordinator.playNext,
                      ),
                    IconButton(
                      tooltip: context.tr.radioPlayingNow,
                      onPressed: () => _showNowPlaying(context),
                      icon: const Icon(Icons.open_in_full_rounded),
                    ),
                    IconButton(
                      tooltip: context.tr.radioPlayerTools,
                      onPressed: () => _showTools(context, coordinator),
                      icon: const Icon(Icons.more_vert_rounded),
                    ),
                  ],
                ),
                if (snapshot.isLiveStream) ...[
                  const SizedBox(height: 6),
                  _LiveStreamBar(
                    controller: equalizerController,
                    position: state.position,
                    isPlaying: snapshot.isPlaying,
                    primary: primary,
                  ),
                ] else if (state.duration.inMilliseconds > 0) ...[
                  const SizedBox(height: 8),
                  _SeekBar(
                    position: state.position,
                    duration: state.duration,
                    bufferedPosition: state.bufferedPosition,
                    primary: primary,
                    onSeek: coordinator.seek,
                  ),
                ],
                if (snapshot.error != null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      onPressed: coordinator.retryCurrent,
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: Text(context.tr.radioRetry),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showTools(BuildContext context, AudioCoordinator coordinator) {
    final playlist = context.read<PlaylistService>();
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: ListView(
            shrinkWrap: true,
            children: [
              Text(
                context.tr.radioPlayerTools,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (!coordinator.snapshot.isLiveStream) ...[
                const SizedBox(height: 12),
                Text(context.tr.radioPlaybackSpeed),
                Wrap(
                  spacing: 8,
                  children: [0.75, 1.0, 1.25, 1.5, 2.0]
                      .map((speed) => ChoiceChip(
                            label: Text('${speed}x'),
                            selected: speed == coordinator.playbackSpeed,
                            onSelected: (_) {
                              coordinator.setSpeed(speed);
                              Navigator.pop(sheetContext);
                            },
                          ))
                      .toList(),
                ),
              ],
              const SizedBox(height: 14),
              Text(context.tr.radioSleepTimer),
              Wrap(
                spacing: 8,
                children: [15, 30, 45, 60]
                    .map((minutes) => ActionChip(
                          label: Text(context.tr.radioMinutesCount(minutes)),
                          onPressed: () {
                            coordinator.setSleepTimer(Duration(minutes: minutes));
                            Navigator.pop(sheetContext);
                          },
                        ))
                    .toList()
                  ..add(ActionChip(
                    label: Text(context.tr.radioCancelTimer),
                    onPressed: () {
                      coordinator.setSleepTimer(null);
                      Navigator.pop(sheetContext);
                    },
                  )),
              ),
              if (playlist.hasPlaylist) ...[
                const SizedBox(height: 14),
                Text(context.tr.radioPlaylistLabel(playlist.playlistName)),
                ...playlist.playlist.asMap().entries.map(
                  (entry) => ListTile(
                    dense: true,
                    selected: entry.key == playlist.currentIndex,
                    leading: Text('${entry.key + 1}'),
                    title: Text(entry.value.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(entry.value.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () async {
                      final item = playlist.playAt(entry.key);
                      if (item != null) await coordinator.playPlaylistItem(item);
                      if (sheetContext.mounted) Navigator.pop(sheetContext);
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _showNowPlaying(BuildContext context) {
    final parentNavigator = Navigator.of(context);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => FractionallySizedBox(
        heightFactor: .90,
        child: Container(
          decoration: BoxDecoration(
            color: RadioColors.background(context),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: SafeArea(
            top: false,
            child: Consumer<AudioCoordinator>(
              builder: (context, coordinator, __) {
                final snapshot = coordinator.snapshot;
                final activeStation = coordinator.activeStation;
                final isKnownRadio =
                    activeStation != null &&
                    RadioStationsData.byId(activeStation.id) != null;
                final displayName =
                    activeStation?.localizedName(context) ?? snapshot.name;
                final displaySubtitle =
                    snapshot.error ??
                    (isKnownRadio
                        ? activeStation.localizedDescription(context)
                        : snapshot.subtitle);
                final sleepEndsAt = coordinator.sleepEndsAt;
                final remainingMinutes =
                    sleepEndsAt == null
                        ? null
                        : sleepEndsAt.difference(DateTime.now()).inMinutes.clamp(1, 999);

                return Column(
                  children: [
                    const SizedBox(height: 10),
                    Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: RadioColors.playerSubText(context)
                            .withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        physics: const BouncingScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(24, 18, 24, 20),
                        child: Column(
                          children: [
                            // إطار صورة أنيق ومتناسق مع محاذاة الوجه
                            Container(
                              width: 236,
                              height: 236,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(28),
                                boxShadow: [
                                  BoxShadow(
                                    color: primary.withValues(alpha: 0.28),
                                    blurRadius: 26,
                                    offset: const Offset(0, 12),
                                  ),
                                ],
                                border: Border.all(
                                  color: primary.withValues(alpha: 0.25),
                                  width: 1.5,
                                ),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(26),
                                child: PlayerImageWidget(
                                  imageUrl: snapshot.imageUrl,
                                  imageAsset: snapshot.imageAsset,
                                  emoji: snapshot.emoji,
                                  primary: primary,
                                  isPlaying: snapshot.isPlaying,
                                  equalizerController: equalizerController,
                                  alignment: const Alignment(0, -0.5),
                                ),
                              ),
                            ),
                            const SizedBox(height: 18),
                            // شارة الحالة
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: (snapshot.isLiveStream
                                        ? Colors.redAccent
                                        : (snapshot.isOnline
                                            ? RadioColors.gold
                                            : Colors.green))
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: _LiveIndicator(
                                controller: equalizerController,
                                isOnline: snapshot.isOnline,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              displayName,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.cairo(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                color: RadioColors.playerText(context),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              displaySubtitle,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.cairo(
                                fontSize: 13,
                                color:
                                    snapshot.error == null
                                        ? RadioColors.playerSubText(context)
                                        : Colors.red.shade300,
                              ),
                            ),
                            const SizedBox(height: 20),
                            // شريط التقدم أو مؤشر البث المباشر بدون مدة وهمية
                            if (snapshot.isLiveStream)
                              _NowPlayingLivePanel(
                                controller: equalizerController,
                                position: coordinator.position,
                                isPlaying: snapshot.isPlaying,
                                primary: primary,
                              )
                            else if (coordinator.duration.inMilliseconds > 0)
                              _SeekBar(
                                position: coordinator.position,
                                duration: coordinator.duration,
                                bufferedPosition: coordinator.bufferedPosition,
                                primary: primary,
                                onSeek: coordinator.seek,
                              ),
                            const SizedBox(height: 22),
                            // أزرار التحكم الرئيسية
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (snapshot.canGoPrevious)
                                  _ControlButton(
                                    icon: Icons.skip_previous_rounded,
                                    size: 46,
                                    onTap: coordinator.playPrevious,
                                  ),
                                const SizedBox(width: 14),
                                _PlayButton(
                                  isPlaying: snapshot.isPlaying,
                                  isBuffering: snapshot.isBuffering,
                                  primary: primary,
                                  size: 68,
                                  onTap:
                                      snapshot.isBuffering
                                          ? null
                                          : (snapshot.error == null
                                              ? coordinator.togglePlayPause
                                              : coordinator.retryCurrent),
                                ),
                                const SizedBox(width: 14),
                                if (snapshot.canGoNext)
                                  _ControlButton(
                                    icon: Icons.skip_next_rounded,
                                    size: 46,
                                    onTap: coordinator.playNext,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 24),
                            // شريط الأدوات السفلي
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                if (isKnownRadio)
                                  Consumer<RadioIntillegence>(
                                    builder: (_, radio, __) {
                                      final isFav = radio.isFavorite(
                                        activeStation.id,
                                      );
                                      return _SheetToolButton(
                                        icon:
                                            isFav
                                                ? Icons.favorite_rounded
                                                : Icons.favorite_border_rounded,
                                        label: context.tr.radioFavorite,
                                        color: isFav ? Colors.redAccent : primary,
                                        isActive: isFav,
                                        onTap:
                                            () => radio.toggleFavorite(
                                              activeStation.id,
                                            ),
                                      );
                                    },
                                  ),
                                _SheetToolButton(
                                  icon: Icons.timer_rounded,
                                  label:
                                      remainingMinutes != null
                                          ? context.tr.radioMinutesShort(
                                            remainingMinutes,
                                          )
                                          : context.tr.radioTimerShort,
                                  color: primary,
                                  isActive: remainingMinutes != null,
                                  onTap:
                                      () => _openSleepTimerPicker(
                                        sheetCtx,
                                        coordinator,
                                      ),
                                ),
                                if (activeStation != null &&
                                    activeStation.supportsDownload)
                                  _SheetToolButton(
                                    icon: Icons.menu_book_rounded,
                                    label: context.tr.radioSurahsAndDownloads,
                                    color: primary,
                                    isActive: false,
                                    onTap: () {
                                      Navigator.pop(sheetCtx);
                                      parentNavigator.push(
                                        MaterialPageRoute(
                                          builder:
                                              (_) => RecitationSurahsScreen(
                                                station: activeStation,
                                                primary: primary,
                                              ),
                                        ),
                                      );
                                    },
                                  ),
                                if (!snapshot.isLiveStream)
                                  _SheetToolButton(
                                    icon: Icons.speed_rounded,
                                    label:
                                        coordinator.playbackSpeed == 1.0
                                            ? context.tr.radioSpeedLabel
                                            : '${coordinator.playbackSpeed}x',
                                    color: primary,
                                    isActive: coordinator.playbackSpeed != 1.0,
                                    onTap:
                                        () => _openSpeedPicker(
                                          sheetCtx,
                                          coordinator,
                                        ),
                                  ),
                                _SheetToolButton(
                                  icon: Icons.stop_circle_outlined,
                                  label: context.tr.radioStopAll,
                                  color: Colors.redAccent,
                                  isActive: false,
                                  onTap: () async {
                                    await coordinator.stopAll();
                                    if (sheetCtx.mounted) {
                                      Navigator.pop(sheetCtx);
                                    }
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  void _openSleepTimerPicker(
    BuildContext context,
    AudioCoordinator coordinator,
  ) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.tr.radioSleepTimer,
                style: GoogleFonts.cairo(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ...[15, 30, 45, 60].map(
                    (minutes) => ActionChip(
                      label: Text(context.tr.radioMinutesCount(minutes)),
                      onPressed: () {
                        coordinator.setSleepTimer(Duration(minutes: minutes));
                        Navigator.pop(ctx);
                      },
                    ),
                  ),
                  ActionChip(
                    label: Text(context.tr.radioCancelTimer),
                    onPressed: () {
                      coordinator.setSleepTimer(null);
                      Navigator.pop(ctx);
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openSpeedPicker(BuildContext context, AudioCoordinator coordinator) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.tr.radioPlaybackSpeed,
                style: GoogleFonts.cairo(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [0.75, 1.0, 1.25, 1.5, 2.0]
                    .map(
                      (speed) => ChoiceChip(
                        label: Text('${speed}x'),
                        selected: speed == coordinator.playbackSpeed,
                        onSelected: (_) {
                          coordinator.setSpeed(speed);
                          Navigator.pop(ctx);
                        },
                      ),
                    )
                    .toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlayerViewState {
  final PlayerSnapshot snapshot;
  final Duration position;
  final Duration duration;
  final Duration bufferedPosition;

  const _PlayerViewState({
    required this.snapshot,
    required this.position,
    required this.duration,
    required this.bufferedPosition,
  });

  @override
  bool operator ==(Object other) =>
      other is _PlayerViewState &&
      other.snapshot == snapshot &&
      other.position == position &&
      other.duration == duration &&
      other.bufferedPosition == bufferedPosition;

  @override
  int get hashCode =>
      Object.hash(snapshot, position, duration, bufferedPosition);
}

class _ControlButton extends StatelessWidget {
  final IconData icon;
  final double size;
  final VoidCallback onTap;

  const _ControlButton({
    required this.icon,
    required this.size,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => IconButton(
        onPressed: onTap,
        icon: Icon(icon),
        iconSize: size * .8,
        color: RadioColors.playerText(context),
        splashRadius: size * .6,
      );
}

class _PlayButton extends StatelessWidget {
  final bool isPlaying;
  final bool isBuffering;
  final Color primary;
  final double size;
  final VoidCallback? onTap;

  const _PlayButton({
    required this.isPlaying,
    required this.isBuffering,
    required this.primary,
    required this.size,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => IconButton(
        onPressed: onTap,
        icon: isBuffering
            ? SizedBox(
                width: size * .45,
                height: size * .45,
                child: const CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
        color: Colors.white,
        iconSize: size * .6,
        splashRadius: size * .6,
        style: IconButton.styleFrom(
          backgroundColor: primary,
          minimumSize: Size.square(size),
        ),
      );
}

class _SeekBar extends StatefulWidget {
  final Duration position;
  final Duration duration;
  final Duration bufferedPosition;
  final Color primary;
  final ValueChanged<Duration> onSeek;

  const _SeekBar({
    required this.position,
    required this.duration,
    required this.bufferedPosition,
    required this.primary,
    required this.onSeek,
  });

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  bool _isDragging = false;
  double _dragValueMs = 0.0;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final durMs = widget.duration.inMilliseconds;
    final max = durMs > 0 ? durMs.toDouble() : 1.0;
    final value =
        _isDragging
            ? _dragValueMs.clamp(0.0, max)
            : widget.position.inMilliseconds.toDouble().clamp(0.0, max);
    final buffered = widget.bufferedPosition.inMilliseconds.toDouble().clamp(
      0.0,
      max,
    );

    return Row(
      children: [
        Text(
          _format(Duration(milliseconds: value.round())),
          style: const TextStyle(fontSize: 9),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3.2,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 11),
              activeTrackColor: widget.primary,
              secondaryActiveTrackColor:
                  isDark
                      ? Colors.white54
                      : widget.primary.withValues(alpha: 0.42),
              inactiveTrackColor:
                  isDark
                      ? Colors.white12
                      : widget.primary.withValues(alpha: 0.14),
              thumbColor: widget.primary,
            ),
            child: Slider(
              value: value,
              secondaryTrackValue: buffered,
              min: 0.0,
              max: max,
              onChangeStart: (v) {
                setState(() {
                  _isDragging = true;
                  _dragValueMs = v.clamp(0.0, max);
                });
              },
              onChanged: (v) {
                setState(() => _dragValueMs = v.clamp(0.0, max));
              },
              onChangeEnd: (v) {
                final clamped = v.clamp(0.0, max);
                setState(() => _isDragging = false);
                if (durMs > 0) {
                  widget.onSeek(Duration(milliseconds: clamped.round()));
                }
              },
            ),
          ),
        ),
        Text(_format(widget.duration), style: const TextStyle(fontSize: 9)),
      ],
    );
  }

  String _format(Duration value) {
    final m = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (value.inHours > 0) {
      return '${value.inHours}:$m:$s';
    }
    return '$m:$s';
  }
}

class _LiveStreamBar extends StatelessWidget {
  final AnimationController controller;
  final Duration position;
  final bool isPlaying;
  final Color primary;

  const _LiveStreamBar({
    required this.controller,
    required this.position,
    required this.isPlaying,
    required this.primary,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          AnimatedBuilder(
            animation: controller,
            builder: (_, __) {
              final opacity =
                  isPlaying ? 0.45 + 0.55 * sin(controller.value * 2 * pi) : 0.7;
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withValues(alpha: opacity),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    context.tr.radioLiveBroadcastLabel,
                    style: GoogleFonts.cairo(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: RadioColors.playerText(context),
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _LiveWave(
              controller: controller,
              isPlaying: isPlaying,
              color: primary,
            ),
          ),
          const SizedBox(width: 10),
          Text(
            _formatElapsed(position),
            style: GoogleFonts.poppins(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: RadioColors.playerSubText(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _NowPlayingLivePanel extends StatelessWidget {
  final AnimationController controller;
  final Duration position;
  final bool isPlaying;
  final Color primary;

  const _NowPlayingLivePanel({
    required this.controller,
    required this.position,
    required this.isPlaying,
    required this.primary,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: primary.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: primary.withValues(alpha: 0.2)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.redAccent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.fiber_manual_record,
                  color: Colors.redAccent,
                  size: 10,
                ),
                const SizedBox(width: 5),
                Text(
                  context.tr.radioLiveBroadcastLabel,
                  style: GoogleFonts.cairo(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.redAccent,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _LiveWave(
              controller: controller,
              isPlaying: isPlaying,
              color: primary,
              barCount: 14,
              maxHeight: 18,
            ),
          ),
          const SizedBox(width: 12),
          Text(
            _formatElapsed(position),
            style: GoogleFonts.poppins(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: RadioColors.playerText(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveWave extends StatelessWidget {
  final AnimationController controller;
  final bool isPlaying;
  final Color color;
  final int barCount;
  final double maxHeight;

  const _LiveWave({
    required this.controller,
    required this.isPlaying,
    required this.color,
    this.barCount = 10,
    this.maxHeight = 12,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (_, __) {
        return SizedBox(
          height: maxHeight,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: List.generate(barCount, (i) {
              final factor =
                  isPlaying
                      ? (0.25 +
                          0.75 *
                              ((sin(controller.value * 2 * pi + i * 0.7) + 1) /
                                  2))
                      : 0.25;
              return Container(
                width: 2.5,
                height: (maxHeight * factor).clamp(3.0, maxHeight),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: isPlaying ? 0.75 : 0.35),
                  borderRadius: BorderRadius.circular(2),
                ),
              );
            }),
          ),
        );
      },
    );
  }
}

class _SheetToolButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final bool isActive;
  final VoidCallback onTap;

  const _SheetToolButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: color.withValues(alpha: isActive ? 0.18 : 0.10),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: color.withValues(alpha: isActive ? 0.45 : 0.2),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: color),
            const SizedBox(width: 6),
            Text(
              label,
              style: GoogleFonts.cairo(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatElapsed(Duration value) {
  final m = value.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = value.inSeconds.remainder(60).toString().padLeft(2, '0');
  if (value.inHours > 0) {
    return '${value.inHours}:$m:$s';
  }
  return '$m:$s';
}

class _LiveIndicator extends StatelessWidget {
  final AnimationController controller;
  final bool isOnline;

  const _LiveIndicator({required this.controller, required this.isOnline});

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: controller,
        builder: (_, __) {
          final opacity = isOnline ? .5 + .5 * sin(controller.value * 2 * pi) : 1.0;
          return Text(
            isOnline
                ? context.tr.radioLiveBadge
                : context.tr.radioOfflineBadge,
            style: GoogleFonts.poppins(
              fontSize: 9,
              fontWeight: FontWeight.w800,
              color: (isOnline ? RadioColors.gold : Colors.green).withValues(alpha: opacity),
            ),
          );
        },
      );
}

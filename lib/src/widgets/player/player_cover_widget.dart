import 'dart:io';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';

import '../../models/audio_track.dart';
import '../../utils/kiko_next_palette.dart';
import '../../utils/local_file_url.dart';
import '../privacy_blur_cover.dart';

/// Flat KikoNext 播放器封面组件（支持 -10s / +10s 叠层快捷跳转）
class PlayerCoverWidget extends StatelessWidget {
  final AudioTrack track;
  final String? workCoverUrl;
  final bool isLandscape;
  final VoidCallback? onTap;
  final VoidCallback? onSeekBackward;
  final VoidCallback? onSeekForward;

  const PlayerCoverWidget({
    super.key,
    required this.track,
    this.workCoverUrl,
    this.isLandscape = false,
    this.onTap,
    this.onSeekBackward,
    this.onSeekForward,
  });

  bool _isLocalFile(String? url) => LocalFileUrl.isLocalFileUrl(url);

  String _getLocalPath(String fileUrl) =>
      LocalFileUrl.pathFromUrl(fileUrl) ?? fileUrl;

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final coverSource = workCoverUrl ?? track.artworkUrl;
    final maxWidth = isLandscape
        ? MediaQuery.of(context).size.width * 0.34
        : MediaQuery.of(context).size.width - 64;
    final maxHeight = isLandscape
        ? MediaQuery.of(context).size.height * 0.56
        : MediaQuery.of(context).size.height * 0.36;

    return GestureDetector(
      onTap: onTap,
      child: Center(
        child: Hero(
          tag: 'audio_player_artwork_${track.id}',
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: maxWidth,
              maxHeight: maxHeight,
            ),
            child: AspectRatio(
              aspectRatio: 1,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  color: p.surface,
                  border: Border.all(color: p.border, width: 1),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (coverSource != null)
                      PrivacyBlurCover(
                        borderRadius: BorderRadius.circular(18),
                        child: _isLocalFile(coverSource)
                            ? Image.file(
                                File(_getLocalPath(coverSource)),
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) =>
                                    _fallbackIcon(p),
                              )
                            : CachedNetworkImage(
                                imageUrl: coverSource,
                                cacheKey: track.workId != null
                                    ? 'work_cover_${track.workId}'
                                    : null,
                                fit: BoxFit.cover,
                                errorWidget: (_, __, ___) =>
                                    _fallbackIcon(p),
                                placeholder: (_, __) => _fallbackIcon(p),
                              ),
                      )
                    else
                      _fallbackIcon(p),
                    if (onSeekBackward != null)
                      Positioned(
                        left: 12,
                        top: 0,
                        bottom: 0,
                        child: Center(
                          child: _SeekOverlayButton(
                            icon: Icons.replay_10,
                            onTap: onSeekBackward!,
                          ),
                        ),
                      ),
                    if (onSeekForward != null)
                      Positioned(
                        right: 12,
                        top: 0,
                        bottom: 0,
                        child: Center(
                          child: _SeekOverlayButton(
                            icon: Icons.forward_10,
                            onTap: onSeekForward!,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fallbackIcon(KikoNextPalette p) {
    return Container(
      color: p.surface2,
      child: Center(
        child: Icon(
          Icons.album,
          size: isLandscape ? 72 : 96,
          color: p.dim,
        ),
      ),
    );
  }
}

class _SeekOverlayButton extends StatelessWidget {
  const _SeekOverlayButton({
    required this.icon,
    required this.onTap,
  });

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0x880B0E15),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Icon(icon, color: Colors.white, size: 22),
        ),
      ),
    );
  }
}

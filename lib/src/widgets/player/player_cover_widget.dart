import 'dart:io';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';

import '../../models/audio_track.dart';
import '../../utils/kiko_next_palette.dart';
import '../../utils/local_file_url.dart';
import '../privacy_blur_cover.dart';

/// KikoNext Studio clean flat artwork frame (no cover-overlay transport buttons).
class PlayerCoverWidget extends StatelessWidget {
  final AudioTrack track;
  final String? workCoverUrl;
  final bool isLandscape;
  final VoidCallback? onTap;

  const PlayerCoverWidget({
    super.key,
    required this.track,
    this.workCoverUrl,
    this.isLandscape = false,
    this.onTap,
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
        : MediaQuery.of(context).size.width - 56;
    final maxHeight = isLandscape
        ? MediaQuery.of(context).size.height * 0.56
        : MediaQuery.of(context).size.height * 0.34;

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
                  borderRadius: BorderRadius.circular(14),
                  color: p.surface,
                  border: Border.all(color: p.border, width: 1),
                ),
                clipBehavior: Clip.antiAlias,
                child: coverSource != null
                    ? PrivacyBlurCover(
                        key: ValueKey(coverSource),
                        allowTapReveal: true,
                        borderRadius: BorderRadius.circular(14),
                        child: _isLocalFile(coverSource)
                            ? Image.file(
                                File(_getLocalPath(coverSource)),
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => _fallbackIcon(p),
                              )
                            : CachedNetworkImage(
                                imageUrl: coverSource,
                                cacheKey: track.workId != null
                                    ? 'work_cover_${track.workId}'
                                    : null,
                                fit: BoxFit.cover,
                                errorWidget: (_, __, ___) => _fallbackIcon(p),
                                placeholder: (_, __) => _fallbackIcon(p),
                              ),
                      )
                    : _fallbackIcon(p),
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
        child: Icon(Icons.graphic_eq_rounded, size: 56, color: p.dim),
      ),
    );
  }
}

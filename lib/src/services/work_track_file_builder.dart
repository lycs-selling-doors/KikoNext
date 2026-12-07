import '../models/work.dart';
import '../utils/server_utils.dart';

class WorkTrackFileBuilder {
  const WorkTrackFileBuilder({
    required this.host,
    required this.token,
  });

  final String host;
  final String token;

  Work withTracks({
    required Work work,
    required List<dynamic> files,
  }) {
    return work.copyWith(children: toAudioFiles(files));
  }

  List<AudioFile> toAudioFiles(List<dynamic> files) {
    return _toAudioFiles(files, ServerUtils.normalizeServerBaseUrl(host));
  }

  List<AudioFile> _toAudioFiles(List<dynamic> files, String normalizedHost) {
    return files.map((file) {
      final fileMap = Map<String, dynamic>.from(file as Map);
      final type = fileMap['type'] as String?;
      final title =
          fileMap['title'] as String? ?? fileMap['name'] as String? ?? '';
      final hash = fileMap['hash'] as String?;
      final size = fileMap['size'] as int?;

      List<AudioFile>? children;
      final rawChildren = fileMap['children'];
      if (rawChildren is List) {
        children = _toAudioFiles(rawChildren, normalizedHost);
      }

      return AudioFile(
        title: title,
        hash: hash,
        type: type == 'folder' ? 'folder' : 'file',
        children: children,
        size: size,
        mediaDownloadUrl: _downloadUrlFor(fileMap, normalizedHost, hash, type),
      );
    }).toList();
  }

  String? _downloadUrlFor(
    Map<String, dynamic> file,
    String normalizedHost,
    String? hash,
    String? type,
  ) {
    if (type == 'folder') return null;

    for (final key in ['mediaDownloadUrl', 'mediaStreamUrl']) {
      final path = file[key]?.toString().trim();
      if (path != null && path.isNotEmpty) {
        return ServerUtils.resolveServerAssetUrl(
          normalizedHost,
          path,
          token: token,
        );
      }
    }

    if (normalizedHost.isEmpty || hash == null) return null;

    return ServerUtils.resolveServerAssetUrl(
      normalizedHost,
      '/api/media/download/$hash',
      token: token,
    );
  }
}

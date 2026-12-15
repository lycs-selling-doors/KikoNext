import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

import '../providers/auth_provider.dart';
import '../providers/local_asr_provider.dart' show asrHeaders;
import '../utils/file_icon_utils.dart';
import '../utils/file_tree_utils.dart';
import 'download_service.dart';
import 'file_preview_resolver.dart';
import 'kikoeru_api_service.dart';
import 'local_asr_service.dart';
import 'script_attachment.dart';
import 'storage_service.dart';
import 'subtitle_library_service.dart';

class WorkScriptFile {
  const WorkScriptFile({
    required this.title,
    required this.relativePath,
    this.localPath,
    this.remoteUrl,
    this.hash,
    this.size,
  });

  final String title;
  final String relativePath;
  final String? localPath;
  final String? remoteUrl;
  final String? hash;
  final int? size;

  bool get isLocal => localPath != null;

  String get extensionLabel {
    final ext = p.extension(title).replaceFirst('.', '').trim().toUpperCase();
    return ext.isEmpty ? 'FILE' : ext;
  }
}

class WorkScriptCollector {
  WorkScriptCollector._();

  static const _ignoredNames = {
    '.ds_store',
    'thumbs.db',
    'desktop.ini',
    '.nomedia',
    'kikonext.json',
    'metadata.json',
    'work.json',
  };

  static const _ignoredExtensions = {
    '.zip',
    '.rar',
    '.7z',
    '.tar',
    '.gz',
    '.bz2',
    '.xz',
    '.db',
    '.sqlite',
    '.apk',
    '.exe',
    '.dll',
    '.so',
    '.bin',
  };

  static bool isCandidateFileName(String name) {
    final base = p.basename(name).toLowerCase();
    if (base.isEmpty ||
        base.startsWith('.') ||
        base.contains('.raw.') ||
        _ignoredNames.contains(base)) {
      return false;
    }
    final ext = p.extension(base);
    if (_ignoredExtensions.contains(ext)) return false;
    final inferred = FileIconUtils.inferFileType(base);
    if (inferred == 'audio' || inferred == 'video' || inferred == 'image') {
      return false;
    }
    return true;
  }

  static Future<List<WorkScriptFile>> collect({
    int? workId,
    String? localDirectory,
    List<dynamic>? fileTree,
    AuthState? auth,
    KikoeruApiService? api,
  }) async {
    final results = <WorkScriptFile>[];
    final seenLocalPaths = <String>{};
    final seenRelative = <String>{};

    Future<void> scanLocalDir(String dirPath, {String prefix = ''}) async {
      final dir = Directory(dirPath);
      if (!await dir.exists()) return;
      final entities = await dir
          .list(recursive: true, followLinks: false)
          .toList();
      for (final entity in entities) {
        if (entity is! File) continue;
        final normalized = p.normalize(entity.path);
        if (!isCandidateFileName(normalized)) continue;
        if (!seenLocalPaths.add(normalized.toLowerCase())) continue;
        final rel = p.relative(normalized, from: dirPath).replaceAll('\\', '/');
        final displayRel = prefix.isEmpty ? rel : '$prefix/$rel';
        seenRelative.add(displayRel.toLowerCase());
        int? fileSize;
        try {
          fileSize = await entity.length();
        } catch (_) {}
        results.add(
          WorkScriptFile(
            title: p.basename(normalized),
            relativePath: displayRel,
            localPath: normalized,
            size: fileSize,
          ),
        );
      }
    }

    if (localDirectory != null && localDirectory.trim().isNotEmpty) {
      await scanLocalDir(localDirectory.trim());
    }

    if (workId != null && workId > 0) {
      try {
        final workDir = await DownloadService.instance.getWorkDirectory(workId);
        if (localDirectory == null ||
            !p.equals(p.normalize(localDirectory), p.normalize(workDir.path))) {
          await scanLocalDir(workDir.path);
        }
      } catch (_) {}

      try {
        final library =
            await SubtitleLibraryService.getSubtitleLibraryDirectory();
        final parsedDir = Directory(
          p.join(
            library.path,
            SubtitleLibraryService.parsedFolderName,
            LocalAsrService.formatWorkFolderId(workId),
          ),
        );
        if (await parsedDir.exists()) {
          await scanLocalDir(parsedDir.path, prefix: '字幕库');
        }
      } catch (_) {}

      List<dynamic>? tree = fileTree;
      if (tree == null && api != null && (auth?.host?.isNotEmpty ?? false)) {
        try {
          tree = await api.getWorkTracks(workId);
        } catch (_) {}
      }

      if (tree != null) {
        final host = auth?.host ?? '';
        final token = auth?.token ?? '';
        Future<void> visit(List<dynamic> nodes, String folder) async {
          for (final node in nodes) {
            final children = FileTreeUtils.childrenOf(node);
            if (FileTreeUtils.isFolder(node) || children != null) {
              await visit(
                children ?? const [],
                FileTreeUtils.itemPath(folder, node),
              );
              continue;
            }
            final title = FileTreeUtils.titleOf(node);
            if (!isCandidateFileName(title)) continue;
            if (node is Map<String, dynamic> &&
                (FileIconUtils.isAudioFile(node) ||
                    FileIconUtils.isVideoFile(node) ||
                    FileIconUtils.isImageFile(node))) {
              continue;
            }

            final rel = FileTreeUtils.itemPath(folder, node);
            final hash = FileTreeUtils.property(node, 'hash')?.toString();
            final size =
                (FileTreeUtils.property(node, 'size') as num?)?.toInt();

            String? localPath;
            if (hash != null && hash.isNotEmpty) {
              try {
                final candidate = await DownloadService.instance
                    .getDownloadedFilePath(workId, hash);
                if (candidate != null && await File(candidate).exists()) {
                  localPath = p.normalize(candidate);
                }
              } catch (_) {}
            }

            if (localPath != null &&
                !seenLocalPaths.add(localPath.toLowerCase())) {
              continue;
            }
            if (localPath == null &&
                !seenRelative.add(rel.toLowerCase())) {
              continue;
            }

            final remoteUrl =
                localPath == null &&
                    hash != null &&
                    hash.isNotEmpty &&
                    host.isNotEmpty
                ? FilePreviewResolver.mediaStreamUrl(
                    host: host,
                    hash: hash,
                    token: token,
                  )
                : null;
            if (localPath == null && remoteUrl == null) continue;

            results.add(
              WorkScriptFile(
                title: title,
                relativePath: rel,
                localPath: localPath,
                remoteUrl: remoteUrl,
                hash: hash,
                size: size,
              ),
            );
          }
        }

        await visit(tree, '');
      }
    }

    results.sort((a, b) {
      final pa = _priority(a.title);
      final pb = _priority(b.title);
      if (pa != pb) return pa.compareTo(pb);
      return FileTreeUtils.compareTitles(a.relativePath, b.relativePath);
    });
    return results;
  }

  static int _priority(String title) {
    final ext = p.extension(title).toLowerCase();
    if (const {'.txt', '.pdf', '.doc', '.docx', '.md', '.rtf'}.contains(ext)) {
      return 0;
    }
    if (const {'.srt', '.vtt', '.lrc', '.ass', '.ssa'}.contains(ext)) {
      return 1;
    }
    return 2;
  }

  static Future<ScriptAttachment> loadAttachment(
    WorkScriptFile file, {
    AuthState? auth,
    Dio? dio,
  }) async {
    Uint8List bytes;
    if (file.localPath != null) {
      bytes = await File(file.localPath!).readAsBytes();
    } else if (file.remoteUrl != null) {
      final client = dio ?? Dio();
      final uri = Uri.tryParse(file.remoteUrl!);
      final headers = auth != null
          ? asrHeaders(uri, auth)
          : StorageService.serverCookieHeaders;
      final response = await client.get<List<int>>(
        file.remoteUrl!,
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 60),
          headers: headers,
        ),
      );
      final data = response.data;
      if (response.statusCode != 200 || data == null) {
        throw HttpException('无法下载作品文件 (${response.statusCode})');
      }
      bytes = Uint8List.fromList(data);
    } else {
      throw StateError('无法读取所选作品文件');
    }

    return ScriptAttachment.fromBytes(fileName: file.title, bytes: bytes);
  }
}

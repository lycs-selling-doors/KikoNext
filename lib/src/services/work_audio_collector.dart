import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/audio_track.dart';
import '../models/work.dart';
import '../providers/auth_provider.dart';
import '../utils/file_tree_utils.dart';
import '../utils/local_file_url.dart';
import 'audio_file_url_resolver.dart';
import 'local_asr_service.dart';
import 'offline_local_file_scanner.dart';
import 'subtitle_library_service.dart';

class WorkAudioItem {
  const WorkAudioItem({
    required this.track,
    required this.folderPath,
    required this.outputBaseName,
    required this.hasSubtitle,
    this.subtitleSourceLabel,
    required this.isLocal,
  });

  final AudioTrack track;
  final String folderPath;
  final String outputBaseName;
  final bool hasSubtitle;
  final String? subtitleSourceLabel;
  final bool isLocal;
}

class WorkAudioCollector {
  static const _audioExtensions = {
    '.mp3',
    '.wav',
    '.flac',
    '.m4a',
    '.aac',
    '.ogg',
    '.opus',
  };

  static AudioFileUrlResolver downloadResolver({
    required AudioDownloadedPathResolver resolveDownloadedPath,
    required AudioDownloadRootProvider downloadRootPath,
  }) => AudioFileUrlResolver(
    resolveDownloadedPath: resolveDownloadedPath,
    downloadRootPath: downloadRootPath,
    resolveCachedAudioPath: (_) async => null,
  );

  static Future<List<WorkAudioItem>> collectFromOnlineWork({
    required Work work,
    required List<dynamic> tree,
    required AuthState auth,
    required AudioFileUrlResolver urlResolver,
    required Map<String, bool> downloadedFiles,
    required Map<String, String> fileRelativePaths,
  }) => _collect(
    work,
    tree,
    (file, _) => urlResolver.resolveOnline(
      file: file,
      workId: work.id,
      host: auth.host ?? '',
      token: auth.token ?? '',
      downloadedFiles: downloadedFiles,
      fileRelativePaths: fileRelativePaths,
    ),
  );

  static Future<List<WorkAudioItem>> collectFromOfflineWork({
    required Work work,
    required List<dynamic> tree,
    required String workDir,
    required AudioFileUrlResolver urlResolver,
  }) async {
    final scanned = await OfflineLocalFileScanner(
      fileExists: urlResolver.fileExists,
    ).scan(fileTree: tree, workDirPath: workDir);
    return _collect(
      work,
      scanned.files,
      (file, folder) => urlResolver.resolveOffline(
        file: file,
        workDir: workDir,
        parentPath: folder,
      ),
      workDir: workDir,
    );
  }

  static bool isPolishableSubtitle(String name) {
    final lower = p.basename(name).toLowerCase();
    return !lower.contains('.raw.') &&
        (lower.endsWith('.lrc') || lower.endsWith('.vtt'));
  }

  static Future<List<String>> subtitleFilesIn(
    String directory, {
    bool recursive = true,
  }) async {
    final dir = Directory(directory);
    if (!await dir.exists()) return const [];
    final files = await dir
        .list(recursive: recursive, followLinks: false)
        .where((entry) => entry is File && isPolishableSubtitle(entry.path))
        .map((entry) => entry.path)
        .toList();
    return files..sort(FileTreeUtils.compareTitles);
  }

  static Future<List<String>> librarySubtitlesForWork(int workId) async {
    final library = await SubtitleLibraryService.getSubtitleLibraryDirectory();
    final parsed = Directory(
      p.join(library.path, SubtitleLibraryService.parsedFolderName),
    );
    if (!await parsed.exists()) return const [];
    final workFolder = RegExp(r'^(?:[RBV]J)?0*(\d+)$', caseSensitive: false);
    final results = <String>[];
    await for (final entity in parsed.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final match = workFolder.firstMatch(p.basename(entity.path));
      if (int.tryParse(match?.group(1) ?? '') == workId) {
        results.addAll(await subtitleFilesIn(entity.path));
      }
    }
    return results..sort(FileTreeUtils.compareTitles);
  }

  static Future<List<WorkAudioItem>> _collect(
    Work work,
    List<dynamic> tree,
    Future<String?> Function(dynamic file, String folder) resolveUrl, {
    String? workDir,
  }) async {
    final audio =
        <({dynamic file, String folder, String title, String stem})>[];
    final subtitlesByFolder = <String, List<String>>{};
    void visit(List<dynamic> nodes, String folder) {
      for (final node in nodes) {
        final title = FileTreeUtils.titleOf(node);
        final children = FileTreeUtils.childrenOf(node);
        if (FileTreeUtils.isFolder(node) || children != null) {
          visit(children ?? const [], FileTreeUtils.itemPath(folder, node));
        } else if (FileTreeUtils.typeOf(node) == 'audio' ||
            _audioExtensions.contains(p.extension(title).toLowerCase())) {
          audio.add((
            file: node,
            folder: folder,
            title: title,
            stem: LocalAsrService.sanitizeOutputBaseName(title),
          ));
        } else if (isPolishableSubtitle(title)) {
          (subtitlesByFolder[folder] ??= []).add(title);
        }
      }
    }

    visit(tree, '');
    if (audio.isEmpty) return const [];

    final counts = <String, int>{};
    for (final entry in audio) {
      counts.update(
        entry.stem.toLowerCase(),
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
    final reserved = counts.keys.toSet();
    final library = await SubtitleLibraryService.getSubtitleLibraryDirectory();
    final workSubtitles = await librarySubtitlesForWork(work.id);
    final savedSubtitles = await subtitleFilesIn(
      p.join(library.path, SubtitleLibraryService.savedFolderName),
    );
    final localSubtitles = <String, List<String>>{};
    final items = <WorkAudioItem>[];
    for (final entry in audio) {
      final duplicate = counts[entry.stem.toLowerCase()]! > 1;
      final relativePath = FileTreeUtils.localRelativePathOf(
        entry.file,
        entry.folder,
      );
      var output = entry.stem;
      if (duplicate) {
        final suffix = _pathHash(entry.folder);
        output = '${entry.stem}_$suffix';
        var sequence = 2;
        while (!reserved.add(output.toLowerCase())) {
          output = '${entry.stem}_${suffix}_${sequence++}';
        }
      }

      final url = await resolveUrl(entry.file, entry.folder);
      if (url == null || url.isEmpty) continue;
      final localPath = LocalFileUrl.pathFromUrl(url);
      final hash = FileTreeUtils.property(entry.file, 'hash')?.toString();
      final siblingSubtitles = <String>[...?subtitlesByFolder[entry.folder]];
      if (localPath != null) {
        final folder = p.dirname(localPath);
        siblingSubtitles.addAll(
          localSubtitles[folder] ??= await subtitleFilesIn(
            folder,
            recursive: false,
          ),
        );
      }
      final source = _subtitleSource(
        title: entry.title,
        output: output,
        duplicate: duplicate,
        siblings: siblingSubtitles,
        workSubtitles: workSubtitles,
        savedSubtitles: savedSubtitles,
      );
      items.add(
        WorkAudioItem(
          track: AudioTrack(
            id: hash ?? 'local:$relativePath',
            title: entry.title,
            url: url,
            album: work.title,
            workId: work.id,
            hash: hash,
            sourcePath: localPath,
            subtitleWorkDirPath: workDir,
          ),
          folderPath: entry.folder,
          outputBaseName: output,
          hasSubtitle: source != null,
          subtitleSourceLabel: source,
          isLocal: localPath != null,
        ),
      );
    }
    return items;
  }

  static String? _subtitleSource({
    required String title,
    required String output,
    required bool duplicate,
    required List<String> siblings,
    required List<String> workSubtitles,
    required List<String> savedSubtitles,
  }) {
    bool matches(String file) =>
        SubtitleLibraryService.isSubtitleForAudio(p.basename(file), title);
    bool matchesLibrary(String file) =>
        p.basenameWithoutExtension(file).toLowerCase() ==
            output.toLowerCase() ||
        (!duplicate && matches(file));
    if (siblings.any(matches)) return '同目录字幕';
    if (workSubtitles.any(matchesLibrary)) return '作品字幕库';
    if (savedSubtitles.any(matchesLibrary)) return '已保存字幕';
    return null;
  }

  static String _pathHash(String folder) {
    var hash = 0;
    for (final unit in folder.codeUnits) {
      hash = (hash * 31 + unit) & 0xffffff;
    }
    return hash.toRadixString(16).padLeft(6, '0');
  }
}

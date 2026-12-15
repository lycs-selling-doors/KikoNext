import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../utils/encoding_utils.dart';

/// Represents an optional script reference attached from a local file,
/// a file inside the current work, or pasted plain text.
class ScriptAttachment {
  const ScriptAttachment({
    required this.fileName,
    required this.mimeType,
    this.rawBytes,
    this.textContent,
    required this.isBinaryFile,
  });

  /// Maximum original file size allowed for script attachments (10 MiB).
  static const int maxFileBytes = 10 * 1024 * 1024;

  final String fileName;
  final String mimeType;
  final Uint8List? rawBytes;
  final String? textContent;
  final bool isBinaryFile;

  int get sizeBytes => rawBytes?.length ?? utf8.encode(textContent ?? '').length;

  bool get hasBinaryBytes => isBinaryFile && rawBytes != null;

  bool get hasText => textContent != null && textContent!.trim().isNotEmpty;

  String get base64Data => base64Encode(rawBytes!);

  String get dataUri => 'data:$mimeType;base64,$base64Data';

  String get extensionLabel {
    final ext = p.extension(fileName).replaceFirst('.', '').trim().toUpperCase();
    return ext.isEmpty ? 'TXT' : ext;
  }

  static ScriptAttachment? fromPastedText(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    return ScriptAttachment(
      fileName: '粘贴台本',
      mimeType: 'text/plain',
      textContent: trimmed,
      isBinaryFile: false,
    );
  }

  static ScriptAttachment fromBytes({
    required String fileName,
    required Uint8List bytes,
  }) {
    if (bytes.length > maxFileBytes) {
      throw const FormatException('台本原文件不能超过 10 MB');
    }
    final ext = p.extension(fileName).toLowerCase();
    final mimeType = _inferMimeType(ext, bytes);
    final binary = _isBinaryDocument(ext, bytes);
    if (!binary) {
      final decoded = EncodingUtils.decodeBytes(bytes, preferJapanese: true).$1;
      return ScriptAttachment(
        fileName: fileName,
        mimeType: mimeType,
        rawBytes: bytes,
        textContent: decoded,
        isBinaryFile: false,
      );
    }

    String? fallbackText;
    if (ext == '.docx') {
      fallbackText = _tryExtractDocxText(bytes);
    }
    return ScriptAttachment(
      fileName: fileName,
      mimeType: mimeType,
      rawBytes: bytes,
      textContent: fallbackText,
      isBinaryFile: true,
    );
  }

  static const Set<String> _textExtensions = {
    '.txt',
    '.lrc',
    '.vtt',
    '.srt',
    '.ass',
    '.ssa',
    '.sub',
    '.sbv',
    '.ttml',
    '.dfxp',
    '.md',
    '.markdown',
    '.csv',
    '.tsv',
    '.json',
    '.xml',
    '.html',
    '.htm',
    '.log',
    '.yaml',
    '.yml',
    '.ini',
    '.conf',
  };

  static const Set<String> _binaryExtensions = {
    '.pdf',
    '.doc',
    '.docx',
    '.rtf',
    '.odt',
    '.pages',
    '.png',
    '.jpg',
    '.jpeg',
    '.webp',
    '.gif',
    '.bmp',
  };

  static String _inferMimeType(String ext, Uint8List bytes) {
    switch (ext) {
      case '.pdf':
        return 'application/pdf';
      case '.docx':
        return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      case '.doc':
        return 'application/msword';
      case '.rtf':
        return 'application/rtf';
      case '.odt':
        return 'application/vnd.oasis.opendocument.text';
      case '.png':
        return 'image/png';
      case '.jpg':
      case '.jpeg':
        return 'image/jpeg';
      case '.webp':
        return 'image/webp';
      case '.gif':
        return 'image/gif';
      case '.vtt':
        return 'text/vtt';
      case '.md':
      case '.markdown':
        return 'text/markdown';
      case '.csv':
        return 'text/csv';
      case '.json':
        return 'application/json';
      case '.xml':
        return 'application/xml';
      case '.html':
      case '.htm':
        return 'text/html';
      case '.txt':
      case '.lrc':
      case '.srt':
      case '.ass':
      case '.ssa':
      case '.sub':
      case '.sbv':
      case '.ttml':
        return 'text/plain';
      default:
        if (bytes.length >= 4 &&
            bytes[0] == 0x25 &&
            bytes[1] == 0x50 &&
            bytes[2] == 0x44 &&
            bytes[3] == 0x46) {
          return 'application/pdf';
        }
        return _looksBinary(bytes) ? 'application/octet-stream' : 'text/plain';
    }
  }

  static bool _isBinaryDocument(String ext, Uint8List bytes) {
    if (_binaryExtensions.contains(ext)) return true;
    if (_textExtensions.contains(ext)) {
      // Guard against misnamed PDF/ZIP binaries.
      return _hasBinaryMagic(bytes);
    }
    return _hasBinaryMagic(bytes) || _looksBinary(bytes);
  }

  static bool _hasBinaryMagic(Uint8List bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x25 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x44 &&
        bytes[3] == 0x46) {
      return true; // %PDF
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x50 &&
        bytes[1] == 0x4B &&
        bytes[2] == 0x03 &&
        bytes[3] == 0x04) {
      return true; // ZIP / DOCX / ODT
    }
    return false;
  }

  static bool _looksBinary(Uint8List bytes) {
    final sampleLen = bytes.length < 4096 ? bytes.length : 4096;
    if (sampleLen == 0) return false;
    // Allow UTF-16 BOM files to decode as text.
    if (bytes.length >= 2 &&
        ((bytes[0] == 0xFF && bytes[1] == 0xFE) ||
            (bytes[0] == 0xFE && bytes[1] == 0xFF))) {
      return false;
    }
    for (var i = 0; i < sampleLen; i++) {
      if (bytes[i] == 0x00) return true;
    }
    return false;
  }

  static String? _tryExtractDocxText(Uint8List bytes) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      for (final file in archive) {
        if (file.isFile && file.name == 'word/document.xml') {
          final content = file.content;
          final rawBytes = content is List<int> ? content : <int>[];
          final xml = utf8.decode(rawBytes, allowMalformed: true);
          final withBreaks = xml
              .replaceAll(RegExp(r'</w:p>'), '\n')
              .replaceAll(RegExp(r'<w:br[^>]*/?>'), '\n')
              .replaceAll(RegExp(r'<w:tab[^>]*/?>'), '\t');
          final plain = withBreaks
              .replaceAll(RegExp(r'<[^>]+>'), '')
              .replaceAll('&amp;', '&')
              .replaceAll('&lt;', '<')
              .replaceAll('&gt;', '>')
              .replaceAll('&quot;', '"')
              .replaceAll('&apos;', "'")
              .replaceAll(RegExp(r'\n{3,}'), '\n\n')
              .trim();
          return plain.isEmpty ? null : plain;
        }
      }
    } catch (_) {}
    return null;
  }
}

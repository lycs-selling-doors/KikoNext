import 'dart:convert';

import 'package:crypto/crypto.dart';

class ServerUtils {
  static const String officialHostKeyword = 'api.asmr';
  static const String defaultRemoteHost = 'https://api.asmr-200.com';
  static const String defaultLocalHost = 'localhost:8888';

  static const List<String> preferredHosts = [
    'api.asmr-200.com',
    'api.asmr.one',
    'api.asmr-100.com',
    'api.asmr-300.com',
  ];

  static final _httpScheme = RegExp(r'^https?://', caseSensitive: false);
  static final _trailingSlashes = RegExp(r'/+$');

  /// Checks if the provided host string corresponds to the official server.
  static bool isOfficialServer(String? host) {
    final baseUrl = normalizeServerBaseUrl(host ?? '');
    return Uri.tryParse(baseUrl)?.host.contains(officialHostKeyword) ?? false;
  }

  static String normalizeServerBaseUrl(String rawHost) {
    final trimmedHost = rawHost.trim();
    final scheme = _httpScheme.stringMatch(trimmedHost);
    if (scheme != null) {
      return scheme.toLowerCase() +
          trimmedHost
              .substring(scheme.length)
              .replaceFirst(_trailingSlashes, '');
    }

    final trimmed = trimmedHost.replaceFirst(_trailingSlashes, '');
    if (trimmed.isEmpty) return '';
    final host = Uri.tryParse('http://$trimmed')?.host.toLowerCase() ?? '';
    return '${_isPrivateHost(host) ? 'http' : 'https'}://$trimmed';
  }

  static bool _isPrivateHost(String host) {
    if (host == 'localhost' ||
        host == '::1' ||
        host == '[::1]' ||
        host.endsWith('.local')) {
      return true;
    }

    final parts = host.split('.');
    if (parts.length != 4) return false;
    final octets = parts.map(int.tryParse).toList();
    if (octets.any((part) => part == null || part < 0 || part > 255)) {
      return false;
    }

    final first = octets[0]!;
    final second = octets[1]!;
    return first == 127 ||
        first == 10 ||
        (first == 192 && second == 168) ||
        (first == 172 && second >= 16 && second <= 31) ||
        (first == 100 && second >= 64 && second <= 127);
  }

  static String formatDisplayHost(String? rawHost) {
    return normalizeServerBaseUrl(rawHost ?? '').replaceFirst(_httpScheme, '');
  }

  static String resolveServerAssetUrl(
    String baseUrl,
    String rawPath, {
    String? token,
  }) {
    final normalizedBaseUrl = normalizeServerBaseUrl(baseUrl);
    final trimmedPath = rawPath.trim();
    final isAbsolute = _httpScheme.hasMatch(trimmedPath);
    var url = trimmedPath;
    if (!isAbsolute) {
      final baseUri = Uri.parse(normalizedBaseUrl);
      final basePath = baseUri.path.replaceFirst(_trailingSlashes, '');
      final path = trimmedPath.startsWith('/') ? trimmedPath : '/$trimmedPath';
      final pathWithoutQuery = path.split(RegExp(r'[?#]')).first;
      final hasBasePath = basePath.isNotEmpty &&
          (pathWithoutQuery == basePath ||
              pathWithoutQuery.startsWith('$basePath/'));
      url = hasBasePath
          ? '${baseUri.scheme}://${baseUri.authority}$path'
          : '$normalizedBaseUrl$path';
    }

    if (token == null ||
        token.isEmpty ||
        (isAbsolute && url.contains('token='))) {
      return url;
    }

    final uri = Uri.parse(url);
    if (uri.queryParameters.containsKey('token')) return url;
    final tokenQuery = Uri(queryParameters: {'token': token}).query;
    return uri
        .replace(
            query: uri.query.isEmpty ? tokenQuery : '${uri.query}&$tokenQuery')
        .toString();
  }

  static String cacheNamespaceForHost(String? host) {
    final normalized = normalizeServerBaseUrl(host ?? '');
    final canonical = Uri.tryParse(normalized)?.toString() ?? normalized;
    return sha256.convert(utf8.encode(canonical)).toString();
  }
}

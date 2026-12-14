import 'dart:io';

bool isAllowedLlmEndpoint(Uri? uri) {
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return false;
  }
  if (uri.scheme == 'https') return true;
  if (uri.scheme != 'http') return false;
  if (uri.host == 'localhost') return true;
  final ip = InternetAddress.tryParse(uri.host);
  if (ip == null) return false;
  if (ip.isLoopback) return true;
  final bytes = ip.rawAddress;
  if (bytes.length == 16) return (bytes.first & 0xfe) == 0xfc;
  return bytes.first == 10 ||
      (bytes.first == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
      (bytes.first == 192 && bytes[1] == 168);
}

enum LLMApiProtocol {
  chatCompletions(
    preferenceValue: 'chat_completions',
    endpointSuffix: '/chat/completions',
  ),
  responses(preferenceValue: 'responses', endpointSuffix: '/responses'),
  anthropic(preferenceValue: 'anthropic', endpointSuffix: '/messages');

  const LLMApiProtocol({
    required this.preferenceValue,
    required this.endpointSuffix,
  });

  final String preferenceValue;
  final String endpointSuffix;

  static LLMApiProtocol fromPreference(
    String? value, {
    required String apiUrl,
  }) {
    for (final protocol in values) {
      if (protocol.preferenceValue == value) return protocol;
    }

    final normalizedUrl = _withoutTrailingSlash(apiUrl);
    for (final protocol in values.reversed) {
      if (normalizedUrl.endsWith(protocol.endpointSuffix)) {
        return protocol;
      }
    }
    return chatCompletions;
  }

  static String baseUrlFrom(String apiUrl) {
    final normalizedUrl = _withoutTrailingSlash(apiUrl.trim());
    for (final protocol in values) {
      if (normalizedUrl.endsWith(protocol.endpointSuffix)) {
        return normalizedUrl.substring(
          0,
          normalizedUrl.length - protocol.endpointSuffix.length,
        );
      }
    }
    return normalizedUrl;
  }

  String resolveEndpoint(String baseUrl) {
    return '${baseUrlFrom(baseUrl)}$endpointSuffix';
  }

  String resolveModelsEndpoint(String baseUrl) {
    return '${baseUrlFrom(baseUrl)}/models';
  }

  static String _withoutTrailingSlash(String value) {
    var result = value;
    while (result.endsWith('/')) {
      result = result.substring(0, result.length - 1);
    }
    return result;
  }
}

enum LLMThinkingEffort {
  auto('auto', '自动（默认）'),
  none('none', '关闭思考'),
  low('low', '低强度'),
  medium('medium', '中强度'),
  high('high', '高强度');

  const LLMThinkingEffort(this.preferenceValue, this.label);

  final String preferenceValue;
  final String label;

  static LLMThinkingEffort fromPreference(String? value) {
    for (final effort in values) {
      if (effort.preferenceValue == value) return effort;
    }
    return auto;
  }
}

import 'package:dio/dio.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:convert';
import '../models/work.dart';
import '../utils/server_utils.dart';
import '../utils/tag_search_matcher.dart';
import 'cache_service.dart';
import 'log_service.dart';

final _log = LogService.instance;

void _logOutput(Object? object) => _log.captureOutput(object.toString());

class ServerProbeResult {
  const ServerProbeResult({
    required this.reachable,
    required this.normalizedBaseUrl,
    required this.isOfficial,
    required this.authRequired,
    this.latencyMs,
    this.serverVersion,
    this.error,
  });

  final bool reachable;
  final int? latencyMs;
  final String normalizedBaseUrl;
  final bool isOfficial;
  final bool authRequired;
  final String? serverVersion;
  final String? error;
}

class KikoeruApiService {
  static const String remoteHost = ServerUtils.defaultRemoteHost;
  static const String localHost = ServerUtils.defaultLocalHost;

  final Dio _dio = Dio();
  final bool _trackActiveHost;
  String? _sessionToken;
  String? _serverCookie;
  String _host = '';

  String? get _token => _sessionToken;

  set _token(String? token) {
    _sessionToken = token;
    if (token == null || token.isEmpty) {
      _dio.options.headers.remove('Authorization');
    } else {
      _dio.options.headers['Authorization'] = 'Bearer $token';
    }
  }

  int _subtitle = 0; // 1: 带字幕, 0: 不限制 (默认显示所有作品)
  String _order = 'create_date';
  String _sort = 'desc'; // 默认降序排列

  KikoeruApiService() : this._(true);

  KikoeruApiService._(this._trackActiveHost) {
    _setupInterceptors();
  }

  void _setupInterceptors() {
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.method == 'POST' &&
              (options.path.contains('/api/auth/me') ||
                  options.path.contains('/api/auth/signup') ||
                  options.path.contains('/api/auth/reg'))) {
            options.headers.remove('Authorization');
          }

          options.connectTimeout = const Duration(seconds: 15);
          options.receiveTimeout = const Duration(seconds: 15);
          handler.next(options);
        },
        onError: (error, handler) async {
          // Handle errors globally
          _logOutput('API Error: ${error.message}');

          // 自动重试连接超时错误（仅重试一次）
          if (error.type == DioExceptionType.connectionTimeout &&
              error.requestOptions.extra['retried'] != true) {
            _logOutput('Connection timeout detected, retrying once...');

            // 标记已重试，避免无限循环
            error.requestOptions.extra['retried'] = true;

            try {
              // 重试请求
              final response = await _dio.fetch(error.requestOptions);
              return handler.resolve(response);
            } catch (e) {
              // 重试也失败，返回错误
              return handler.next(error);
            }
          }

          handler.next(error);
        },
      ),
    );

    _dio.interceptors.add(
      LogInterceptor(
        requestHeader: false,
        responseHeader: false,
        logPrint: (object) {
          // Custom logging if needed
          _logOutput(object);
        },
      ),
    );
  }

  /// Creates a client for validating credentials before publishing a session.
  KikoeruApiService createSessionClient() => KikoeruApiService._(false);

  void init(String? token, String? host, {String? serverCookie}) {
    _serverCookie = serverCookie;
    _configureHost(host ?? '');
    _token = token;
  }

  void _configureHost(String host) {
    _host = ServerUtils.normalizeServerBaseUrl(host);
    _dio.options.baseUrl = _host;
    _dio.options.headers = _serverHeaders(_host, _serverCookie);
    if (_trackActiveHost) CacheService.setActiveServerHost(_host);
  }

  static Map<String, dynamic> _serverHeaders(String host, String? cookie) {
    final official = ServerUtils.isOfficialServer(host);
    return {
      'User-Agent': official
          ? 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36'
          : 'KikoFlu',
      if (official) 'Referer': 'https://www.asmr.one/',
      if (official) 'Origin': 'https://www.asmr.one',
      'Accept-Encoding': 'gzip',
      if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
    };
  }

  // Setters for configuration
  void setOrder(String order) {
    if (_order == order) {
      // Toggle sort direction
      _sort = _sort == 'asc' ? 'desc' : 'asc';
    } else {
      _order = order;
    }
  }

  void setSubtitle(int subtitle) {
    _subtitle = subtitle;
  }

  // Check network connectivity
  Future<bool> isConnected() async {
    final connectivityResult = await Connectivity().checkConnectivity();
    return connectivityResult != ConnectivityResult.none;
  }

  Future<bool> testHostConnection(String host) async =>
      (await probeServer(host)).reachable;

  Future<ServerProbeResult> probeServer(
    String rawHost, {
    String? serverCookie,
  }) async {
    final baseUrl = ServerUtils.normalizeServerBaseUrl(rawHost);
    final official = ServerUtils.isOfficialServer(baseUrl);
    final uri = Uri.tryParse(baseUrl);
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty) {
      return ServerProbeResult(
        reachable: false,
        normalizedBaseUrl: baseUrl,
        isOfficial: official,
        authRequired: true,
        error: '服务器地址无效',
      );
    }

    // Dio uses the app's global HttpOverrides for proxy routing.
    final probe = Dio(BaseOptions(
      baseUrl: baseUrl,
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 6),
      followRedirects: false,
      validateStatus: (_) => true,
      headers: _serverHeaders(baseUrl, serverCookie),
    ));

    Future<(Response<dynamic>?, int)> request(String path) async {
      final stopwatch = Stopwatch()..start();
      try {
        final response = await probe.get(path);
        return (response, stopwatch.elapsedMilliseconds);
      } on DioException catch (e) {
        return (e.response, stopwatch.elapsedMilliseconds);
      }
    }

    try {
      final results = await Future.wait([
        request('/api/health'),
        request('/api/version'),
        request('/api/works?page=1&pageSize=1'),
      ]);
      final version = results[1];
      final works = results[2];
      final reachable = results.any((result) => result.$1 != null);
      final latency = results.firstWhere(
        (result) => result.$1 != null && result.$1!.statusCode != 404,
        orElse: () => results.firstWhere(
          (result) => result.$1 != null,
          orElse: () => works,
        ),
      );

      String? serverVersion;
      if (version.$1?.statusCode == 200) {
        final body = _probePayload(version.$1?.data);
        final value = body is Map ? body['version'] : body;
        if (value is String && value.isNotEmpty && !value.startsWith('<')) {
          serverVersion = value;
        }
      }

      final body = _probePayload(works.$1?.data);
      final worksArePublic = works.$1?.statusCode == 200 &&
          (body is List ||
              (body is Map &&
                  (body.containsKey('works') ||
                      body.containsKey('pagination'))));
      bool requiresLogin = _isAuthDenied(works.$1);
      if (reachable && !worksArePublic && !requiresLogin) {
        final auth = await request('/api/auth/me');
        requiresLogin = _isAuthDenied(auth.$1);
      }

      return ServerProbeResult(
        reachable: reachable,
        latencyMs: reachable ? latency.$2 : null,
        normalizedBaseUrl: baseUrl,
        isOfficial: official,
        authRequired: !worksArePublic,
        serverVersion: serverVersion,
        error: !reachable
            ? '无法连接到服务器'
            : !worksArePublic && !requiresLogin
                ? '无法确认服务器是否支持免登录访问，请检查服务器地址及 API 路径'
                : null,
      );
    } finally {
      probe.close(force: true);
    }
  }

  static bool _isAuthDenied(Response<dynamic>? response) =>
      response?.statusCode == 401 || response?.statusCode == 403;

  static Object? _probePayload(Object? body) {
    if (body is! String) return body;
    final text = body.trim();
    try {
      return jsonDecode(text);
    } on FormatException {
      return text;
    }
  }

  // Helper to check if we are using the official server
  bool get isOfficialServer => ServerUtils.isOfficialServer(_host);
  bool get _isOfficialServer => isOfficialServer;

  // Helper to fetch combined pages for custom server
  Future<Map<String, dynamic>> _fetchCombinedPages({
    required int page,
    required int pageSize,
    required Future<Map<String, dynamic>> Function(int page) fetcher,
    String listKey = 'works',
    int serverPageSize = 12,
  }) async {
    // Calculate item range
    final startItemIndex = (page - 1) * pageSize;
    final endItemIndex = startItemIndex + pageSize;

    // Calculate server pages
    final startServerPage = (startItemIndex / serverPageSize).floor() + 1;
    final endServerPage = ((endItemIndex - 1) / serverPageSize).floor() + 1;

    List<dynamic> combinedList = [];
    int totalCount = 0;

    // Fetch pages
    final futures = <Future<Map<String, dynamic>>>[];
    for (int p = startServerPage; p <= endServerPage; p++) {
      futures.add(fetcher(p));
    }

    final results = await Future.wait(futures);

    // Merge results
    for (var result in results) {
      // Try to find the list with the given key, or fallback to common keys
      List<dynamic> list = [];
      if (result[listKey] != null) {
        list = (result[listKey] as List?) ?? [];
      } else if (result['works'] != null) {
        list = (result['works'] as List?) ?? [];
      } else if (result['reviews'] != null) {
        list = (result['reviews'] as List?) ?? [];
      }

      combinedList.addAll(list);

      // Try to get total count from any valid response
      if (result['pagination'] != null &&
          result['pagination']['totalCount'] != null) {
        totalCount = result['pagination']['totalCount'];
      }
    }

    // Slice the combined list to match requested page
    final globalStartIndex = (startServerPage - 1) * serverPageSize;
    final localStartIndex = startItemIndex - globalStartIndex;

    List<dynamic> finalItems = [];
    if (localStartIndex < combinedList.length) {
      final localEndIndex = localStartIndex + pageSize;
      final actualEndIndex = localEndIndex > combinedList.length
          ? combinedList.length
          : localEndIndex;
      finalItems = combinedList.sublist(localStartIndex, actualEndIndex);
    }

    return {
      listKey: finalItems,
      'pagination': {
        'currentPage': page,
        'pageSize': pageSize,
        'totalCount': totalCount,
      }
    };
  }

  // Authentication APIs
  Future<Map<String, dynamic>> login(
      String username, String password, String host) async {
    _configureHost(host);
    _token = null;

    if (_isOfficialServer) {
      return _loginOfficial(username, password);
    } else {
      return _loginCustom(username, password);
    }
  }

  Future<Map<String, dynamic>> _loginOfficial(
      String username, String password) async {
    try {
      final response = await _dio.post(
        '/api/auth/me',
        data: {'name': username, 'password': password},
      );

      // If login successful, extract and store token
      if (response.data is Map && response.data['token'] != null) {
        _token = response.data['token'];
      }

      return response.data;
    } catch (e) {
      throw KikoeruApiException('Login failed', e);
    }
  }

  Future<Map<String, dynamic>> _loginCustom(
      String username, String password) async {
    try {
      // Custom/Local server login logic
      // Currently same endpoint but separated for future customization
      final response = await _dio.post(
        '/api/auth/me',
        data: {'name': username, 'password': password},
      );

      // If login successful, extract and store token
      if (response.data is Map && response.data['token'] != null) {
        _token = response.data['token'];
      }

      return response.data;
    } catch (e) {
      throw KikoeruApiException('Login failed', e);
    }
  }

  Future<Map<String, dynamic>> register(
      String username, String password, String host) async {
    // Save the original token at the very beginning
    // This ensures we can restore it if registration fails
    final originalToken = _token;

    _configureHost(host);
    _token = null;

    if (_isOfficialServer) {
      return _registerOfficial(username, password, originalToken);
    } else {
      return _registerCustom(username, password, originalToken);
    }
  }

  Future<Map<String, dynamic>> _registerOfficial(
      String username, String password, String? originalToken) async {
    try {
      // Step 1: Get recommender UUID
      String recommenderUuid =
          '766cc58d-7f1e-4958-9a93-913400f378dc'; // Default recommender

      try {
        // Clear token to get registration info
        // (with token, this endpoint returns recommendations; without token, returns registration info)
        _token = null;

        final recommenderResponse = await _dio.post(
          '/api/recommender/recommend-for-user',
          data: {
            'keyword': ' ',
            'page': 1,
            'pageSize': 20,
          },
        );

        // Try to get recommender UUID from response
        if (recommenderResponse.data is Map) {
          if (recommenderResponse.data['uuid'] != null) {
            recommenderUuid = recommenderResponse.data['uuid'];
          } else if (recommenderResponse.data['recommenderUuid'] != null) {
            recommenderUuid = recommenderResponse.data['recommenderUuid'];
          }
        }
      } catch (e) {
        // If getting recommender fails, use default UUID
        _logOutput('Failed to get recommender, using default: $e');
      }

      // Step 2: Register with recommender UUID
      // Token is already cleared from step 1
      final response = await _dio.post(
        '/api/auth/reg',
        data: {
          'name': username,
          'password': password,
          'recommenderUuid': recommenderUuid,
        },
      );

      // If registration successful, extract and store token
      if (response.data is Map && response.data['token'] != null) {
        _token = response.data['token'];
      } else {
        // If no token returned, restore original token
        _token = originalToken;
      }

      return response.data;
    } catch (e) {
      // IMPORTANT: Restore original token on failure
      // This prevents logged-in users from losing their session
      _token = originalToken;
      throw KikoeruApiException('Registration failed', e);
    }
  }

  Future<Map<String, dynamic>> _registerCustom(
      String username, String password, String? originalToken) async {
    try {
      // Custom server registration might be simpler or different
      // For now, we'll use a simplified version without recommender logic
      // assuming local servers might not have the recommender system set up same way

      // Clear token for registration
      _token = null;

      final response = await _dio.post(
        '/api/auth/reg',
        data: {
          'name': username,
          'password': password,
          // 'recommenderUuid': ... // Skip recommender for custom server if not needed
        },
      );

      // If registration successful, extract and store token
      if (response.data is Map && response.data['token'] != null) {
        _token = response.data['token'];
      } else {
        // If no token returned, restore original token
        _token = originalToken;
      }

      return response.data;
    } catch (e) {
      _token = originalToken;
      throw KikoeruApiException('Registration failed', e);
    }
  }

  Future<Map<String, dynamic>> getUserInfo() async {
    if (_isOfficialServer) {
      return _getUserInfoOfficial();
    } else {
      return _getUserInfoCustom();
    }
  }

  Future<Map<String, dynamic>> _getUserInfoOfficial() async {
    try {
      final response = await _dio.get('/api/auth/me');
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to get user info', e);
    }
  }

  Future<Map<String, dynamic>> _getUserInfoCustom() async {
    try {
      final response = await _dio.get('/api/auth/me');
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to get user info', e);
    }
  }

  // Works APIs
  Future<Map<String, dynamic>> getWorks({
    int page = 1,
    int pageSize = 40,
    String? order,
    String? sort,
    int? subtitle,
    int? seed,
  }) async {
    if (_isOfficialServer) {
      return _getWorksOfficial(
        page: page,
        pageSize: pageSize,
        order: order,
        sort: sort,
        subtitle: subtitle,
        seed: seed,
      );
    } else {
      return _getWorksCustom(
        page: page,
        pageSize: pageSize,
        order: order,
        sort: sort,
        subtitle: subtitle,
        seed: seed,
      );
    }
  }

  Future<Map<String, dynamic>> _getWorksOfficial({
    int page = 1,
    int pageSize = 40,
    String? order,
    String? sort,
    int? subtitle,
    int? seed,
  }) async {
    try {
      final queryParams = {
        'page': page,
        'pageSize': pageSize,
        'order': order ?? _order,
        'sort': sort ?? _sort,
        'subtitle': subtitle ?? _subtitle,
        'seed': seed ?? (21),
      };

      final response = await _dio.get(
        '/api/works',
        queryParameters: queryParams,
      );
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to get works', e);
    }
  }

  Future<Map<String, dynamic>> _getWorksCustom({
    int page = 1,
    int pageSize = 40,
    String? order,
    String? sort,
    int? subtitle,
    int? seed,
  }) async {
    return _fetchCombinedPages(
      page: page,
      pageSize: pageSize,
      fetcher: (p) async {
        try {
          // Handle local backend compatibility for sort order
          String effectiveOrder = order ?? _order;
          int? nsfwParam;

          if (effectiveOrder == 'create_date') {
            effectiveOrder = 'release';
          } else if (effectiveOrder == 'nsfw') {
            effectiveOrder = 'release';
            nsfwParam = 1;
          }

          final queryParams = {
            'page': p,
            'pageSize': 12, // Force 12 for custom server
            'order': effectiveOrder,
            'sort': sort ?? _sort,
            'lyric': (subtitle ?? _subtitle) == 1 ? 'local' : '',
            'seed': seed ?? (21),
            if (nsfwParam != null) 'nsfw': nsfwParam,
          };

          final response = await _dio.get(
            '/api/works',
            queryParameters: queryParams,
          );
          final data = response.data;
          if (data is List) {
            return {
              'works': data,
              'pagination': {
                'totalCount':
                    (p - 1) * 12 + data.length + (data.length == 12 ? 1 : 0),
              },
            };
          }
          return data;
        } catch (e) {
          throw KikoeruApiException('Failed to get works', e);
        }
      },
    );
  }

  // Get popular recommended works (max 100 items, no sorting)
  Future<Map<String, dynamic>> getPopularWorks({
    int page = 1,
    int pageSize = 20,
    String? keyword,
    int? subtitle,
    List<String>? withPlaylistStatus,
  }) async {
    if (_isOfficialServer) {
      return _getPopularWorksOfficial(
        page: page,
        pageSize: pageSize,
        keyword: keyword,
        subtitle: subtitle,
        withPlaylistStatus: withPlaylistStatus,
      );
    } else {
      return _getPopularWorksCustom(
        page: page,
        pageSize: pageSize,
        keyword: keyword,
        subtitle: subtitle,
        withPlaylistStatus: withPlaylistStatus,
      );
    }
  }

  Future<Map<String, dynamic>> _getPopularWorksOfficial({
    int page = 1,
    int pageSize = 20,
    String? keyword,
    int? subtitle,
    List<String>? withPlaylistStatus,
  }) async {
    try {
      final data = {
        'keyword': keyword ?? ' ',
        'page': page,
        'pageSize': pageSize,
        'subtitle': subtitle ?? 0,
        'localSubtitledWorks': [],
        'withPlaylistStatus': withPlaylistStatus ?? [],
      };

      final response = await _dio.post(
        '/api/recommender/popular',
        data: data,
      );
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to get popular works', e);
    }
  }

  Future<Map<String, dynamic>> _getPopularWorksCustom({
    int page = 1,
    int pageSize = 20,
    String? keyword,
    int? subtitle,
    List<String>? withPlaylistStatus,
  }) async {
    return _fetchCombinedPages(
      page: page,
      pageSize: pageSize,
      fetcher: (p) async {
        try {
          // Custom backend doesn't have recommender, use /api/works with dl_count sort
          final queryParams = {
            'page': p,
            'pageSize': 12, // Force 12 for custom server
            'order': 'dl_count',
            'sort': 'desc',
            'lyric': (subtitle ?? 0) == 1 ? 'local' : '',
          };

          final response = await _dio.get(
            '/api/works',
            queryParameters: queryParams,
          );
          return response.data;
        } catch (e) {
          throw KikoeruApiException('Failed to get popular works', e);
        }
      },
    );
  }

  // Get recommended works for user (max 100 items, no sorting)
  // This endpoint returns registration info when not logged in,
  // and returns recommended works when logged in with token
  Future<Map<String, dynamic>> getRecommendedWorks({
    required String recommenderUuid,
    int page = 1,
    int pageSize = 20,
    String? keyword,
    int? subtitle,
    List<String>? withPlaylistStatus,
  }) async {
    if (_isOfficialServer) {
      return _getRecommendedWorksOfficial(
        recommenderUuid: recommenderUuid,
        page: page,
        pageSize: pageSize,
        keyword: keyword,
        subtitle: subtitle,
        withPlaylistStatus: withPlaylistStatus,
      );
    } else {
      return _getRecommendedWorksCustom(
        page: page,
        pageSize: pageSize,
        keyword: keyword,
        subtitle: subtitle,
        withPlaylistStatus: withPlaylistStatus,
      );
    }
  }

  Future<Map<String, dynamic>> _getRecommendedWorksOfficial({
    required String recommenderUuid,
    int page = 1,
    int pageSize = 20,
    String? keyword,
    int? subtitle,
    List<String>? withPlaylistStatus,
  }) async {
    try {
      final data = {
        'keyword': keyword ?? ' ',
        'recommenderUuid': recommenderUuid,
        'page': page,
        'pageSize': pageSize,
        'subtitle': subtitle ?? 0,
        'localSubtitledWorks': [],
        'withPlaylistStatus': withPlaylistStatus ?? [],
      };

      final response = await _dio.post(
        '/api/recommender/recommend-for-user',
        data: data,
      );
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to get recommended works', e);
    }
  }

  Future<Map<String, dynamic>> _getRecommendedWorksCustom({
    int page = 1,
    int pageSize = 20,
    String? keyword,
    int? subtitle,
    List<String>? withPlaylistStatus,
  }) async {
    return _fetchCombinedPages(
      page: page,
      pageSize: pageSize,
      fetcher: (p) async {
        try {
          // Custom backend doesn't have recommender, use /api/works with random sort
          final queryParams = {
            'page': p,
            'pageSize': 12, // Force 12 for custom server
            'order': 'random',
            'sort': 'desc',
            'lyric': (subtitle ?? 0) == 1 ? 'local' : '',
            'seed': DateTime.now().millisecondsSinceEpoch % 1000, // Random seed
          };

          final response = await _dio.get(
            '/api/works',
            queryParameters: queryParams,
          );
          return response.data;
        } catch (e) {
          throw KikoeruApiException('Failed to get recommended works', e);
        }
      },
    );
  }

  Future<Map<String, dynamic>> getWork(int workId,
      {bool forceRefresh = false}) async {
    if (_isOfficialServer) {
      return _getWorkOfficial(workId, forceRefresh: forceRefresh);
    } else {
      return _getWorkCustom(workId, forceRefresh: forceRefresh);
    }
  }

  Future<Map<String, dynamic>> _getWorkOfficial(int workId,
      {required bool forceRefresh}) async {
    final host = _host;
    try {
      // 1. 先检查缓存
      if (!forceRefresh) {
        final cachedData =
            await CacheService.getCachedWorkDetail(workId, host: host);
        if (cachedData != null) {
          _logOutput('[API] 作品详情缓存命中: $workId');
          return cachedData;
        }
      }

      // 2. 缓存未命中，从网络获取
      _logOutput(forceRefresh
          ? '[API] 强制刷新作品详情: $workId'
          : '[API] 作品详情缓存未命中，从网络获取: $workId');
      if (host != _host) throw StateError('Server changed during cache lookup');
      final response = await _dio.get('/api/work/$workId?v=2');
      final data = response.data as Map<String, dynamic>;

      // 3. 保存到缓存
      await CacheService.cacheWorkDetail(workId, data, host: host);

      return data;
    } catch (e) {
      throw KikoeruApiException('Failed to get work', e);
    }
  }

  Future<Map<String, dynamic>> _getWorkCustom(int workId,
      {required bool forceRefresh}) async {
    final host = _host;
    try {
      // 1. 先检查缓存
      if (!forceRefresh) {
        final cachedData =
            await CacheService.getCachedWorkDetail(workId, host: host);
        if (cachedData != null) {
          _logOutput('[API] 作品详情缓存命中: $workId');
          return cachedData;
        }
      }

      // 2. 缓存未命中，从网络获取
      _logOutput(forceRefresh
          ? '[API] 强制刷新作品详情: $workId'
          : '[API] 作品详情缓存未命中，从网络获取: $workId');
      if (host != _host) throw StateError('Server changed during cache lookup');
      final metadataResponse = await _dio.get('/api/work/$workId');
      final data = metadataResponse.data as Map<String, dynamic>;

      // 3. 保存到缓存
      await CacheService.cacheWorkDetail(workId, data, host: host);

      return data;
    } catch (e) {
      throw KikoeruApiException('Failed to get work', e);
    }
  }

  Future<Map<String, dynamic>> getWorksByTag({
    required int tagId,
    int page = 1,
    int pageSize = 40,
    String? order,
    String? sort,
    int? subtitle,
    int? seed,
  }) async {
    if (!_isOfficialServer) {
      return _fetchCombinedPages(
        page: page,
        pageSize: pageSize,
        fetcher: (p) async {
          try {
            final queryParams = {
              'page': p,
              'pageSize': 12, // Force 12 for custom server
              'order': order ?? _order,
              'sort': sort ?? _sort,
              'lyric': (subtitle ?? _subtitle) == 1 ? 'local' : '',
              'seed': seed ?? (21),
            };

            final response = await _dio.get(
              '/api/tags/$tagId/works',
              queryParameters: queryParams,
            );
            return response.data;
          } catch (e) {
            throw KikoeruApiException('Failed to get works by tag', e);
          }
        },
      );
    }

    try {
      final queryParams = {
        'page': page,
        'pageSize': pageSize,
        'order': order ?? _order,
        'sort': sort ?? _sort,
        'subtitle': subtitle ?? _subtitle,
        'seed': seed ?? (21),
      };

      final response = await _dio.get(
        '/api/tags/$tagId/works',
        queryParameters: queryParams,
      );
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to get works by tag', e);
    }
  }

  Future<Map<String, dynamic>> getWorksByVa({
    required String vaId,
    int page = 1,
    int pageSize = 40,
    String? order,
    String? sort,
    int? subtitle,
    int? seed,
  }) async {
    if (!_isOfficialServer) {
      return _fetchCombinedPages(
        page: page,
        pageSize: pageSize,
        fetcher: (p) async {
          try {
            final queryParams = {
              'page': p,
              'pageSize': 12, // Force 12 for custom server
              'order': order ?? _order,
              'sort': sort ?? _sort,
              'lyric': (subtitle ?? _subtitle) == 1 ? 'local' : '',
              'seed': seed ?? (21),
            };

            final response = await _dio.get(
              '/api/vas/$vaId/works',
              queryParameters: queryParams,
            );
            return response.data;
          } catch (e) {
            throw KikoeruApiException('Failed to get works by VA', e);
          }
        },
      );
    }

    try {
      final queryParams = {
        'page': page,
        'pageSize': pageSize,
        'order': order ?? _order,
        'sort': sort ?? _sort,
        'subtitle': subtitle ?? _subtitle,
        'seed': seed ?? (21),
      };

      final response = await _dio.get(
        '/api/vas/$vaId/works',
        queryParameters: queryParams,
      );
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to get works by VA', e);
    }
  }

  // Search API - 新版搜索接口
  Future<Map<String, dynamic>> searchWorks({
    required String keyword, // 搜索关键词（可以是组合的搜索条件）
    int page = 1,
    int pageSize = 40,
    String? order,
    String? sort,
    int? subtitle,
    int? seed,
    bool includeTranslationWorks = true,
  }) async {
    if (_isOfficialServer) {
      return _searchWorksOfficial(
        keyword: keyword,
        page: page,
        pageSize: pageSize,
        order: order,
        sort: sort,
        subtitle: subtitle,
        includeTranslationWorks: includeTranslationWorks,
      );
    } else {
      return _searchWorksCustom(
        keyword: keyword,
        page: page,
        pageSize: pageSize,
        order: order,
        sort: sort,
        subtitle: subtitle,
        seed: seed,
        includeTranslationWorks: includeTranslationWorks,
      );
    }
  }

  Future<Map<String, dynamic>> _searchWorksOfficial({
    required String keyword,
    int page = 1,
    int pageSize = 40,
    String? order,
    String? sort,
    int? subtitle,
    bool includeTranslationWorks = true,
  }) async {
    try {
      // URL编码关键词
      final encodedKeyword = Uri.encodeComponent(keyword);

      final queryParams = <String, dynamic>{
        'page': page,
        'pageSize': pageSize,
        'order': order ?? _order,
        'sort': sort ?? _sort,
        'subtitle': subtitle ?? _subtitle,
        'includeTranslationWorks': includeTranslationWorks,
      };

      final response = await _dio.get(
        '/api/search/$encodedKeyword',
        queryParameters: queryParams,
      );
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to search works', e);
    }
  }

  Future<Map<String, dynamic>> _searchWorksCustom({
    required String keyword,
    int page = 1,
    int pageSize = 40,
    String? order,
    String? sort,
    int? subtitle,
    int? seed,
    bool includeTranslationWorks = true,
  }) async {
    try {
      // Handle local backend compatibility for sort order
      String effectiveOrder = order ?? _order;
      if (effectiveOrder == 'create_date') {
        effectiveOrder = 'release';
      }

      var keywordValue = keyword;
      var nsfw = 0;
      var hasServerConditions = true;
      final excludes = <(String, String, Object?)>[];
      final includedTags = <(String, Object?)>[];
      final unresolvedIncludedTags = <String>[];
      final keywords = <String>[];
      final circles = <(String, Object)>[];
      Object? decoded;
      try {
        decoded = jsonDecode(keyword);
      } on FormatException {
        // The query uses the app's text and filter syntax.
      }

      if (decoded is! List) {
        final conditions = <Map<String, dynamic>>[];
        final pattern = RegExp(r'\$(-?)(tag|va|circle|age|rate|sell):([^$]+)\$');
        final entityTypes = {'tag': 3, 'va': 2, 'circle': 4};
        final lookups = <String, Future<List<dynamic>>>{};
        for (final match in pattern.allMatches(keyword)) {
          final type = match.group(2)!;
          final name = match.group(3)!.trim();
          if (name.isEmpty) continue;
          if (match.group(1) == '-') {
            if (entityTypes.containsKey(type)) {
              final id = await _customSearchEntityId(type, name, lookups);
              excludes.add((type, name.toLowerCase(), id));
            }
            continue;
          }

          if (type == 'age') {
            if (name == 'general') nsfw = 1;
            if (name == 'adult') nsfw = 2;
            continue;
          }
          if (!entityTypes.containsKey(type)) continue;

          final id = await _customSearchEntityId(type, name, lookups);
          if (type == 'tag') {
            includedTags.add((name.toLowerCase(), id));
            if (id == null) unresolvedIncludedTags.add(name);
          }
          conditions.add({
            't': id == null ? 1 : entityTypes[type],
            'd': id ?? name,
            'name': name
          });
          if (type == 'circle' && id != null) {
            circles.add((name.toLowerCase(), id));
          }
        }

        final plainText = keyword.replaceAll(pattern, ' ').trim();
        if (plainText.isNotEmpty) {
          for (final token in plainText.split(RegExp(r'\s+'))) {
            if (token.isEmpty) continue;
            keywords.add(token);
            final isWorkId =
                RegExp(r'^RJ\d+$', caseSensitive: false).hasMatch(token);
            conditions.add({
              't': isWorkId ? 5 : 1,
              'd': isWorkId ? token.toUpperCase() : token,
              'name': token,
            });
          }
        }
        hasServerConditions = conditions.isNotEmpty;
        keywordValue = jsonEncode(conditions);
      }

      Future<Map<String, dynamic>> fetcher(int p) async {
        if (!hasServerConditions) {
          final worksParams = <String, dynamic>{
            'page': p,
            'pageSize': 12,
            'order': effectiveOrder,
            'sort': sort ?? _sort,
            'nsfw': nsfw,
            'lyric': (subtitle ?? _subtitle) == 1 ? 'local' : '',
            'seed': seed ?? 0,
          };
          final response = await _dio.get(
            '/api/works',
            queryParameters: worksParams,
          );
          final data = response.data;
          return data is List ? {'works': data} : data as Map<String, dynamic>;
        }
        final queryParams = <String, dynamic>{
          'keyword': keywordValue,
          'page': p,
          'pageSize': 12, // Force 12 for custom server
          'order': effectiveOrder,
          'sort': sort ?? _sort,
          'isAdvance': 1, // Enable advanced search mode
          'nsfw': nsfw,
          'lyric': (subtitle ?? _subtitle) == 1 ? 'local' : '',
          'seed': seed ?? 0, // Default seed
        };

        final response = await _dio.get(
          '/api/search',
          queryParameters: queryParams,
        );
        final data = response.data;
        return data is List ? {'works': data} : data as Map<String, dynamic>;
      }

      final needsClientFilter = excludes.isNotEmpty ||
          circles.isNotEmpty ||
          unresolvedIncludedTags.isNotEmpty ||
          (keywords.isNotEmpty && includedTags.isNotEmpty);
      if (!needsClientFilter) {
        return await _fetchCombinedPages(
            page: page, pageSize: pageSize, fetcher: fetcher);
      }

      return await _fetchFilteredSearchPage(
        page,
        pageSize,
        fetcher,
        (work) =>
            !excludes.any((filter) => _matchesSearchEntity(
                work, filter.$1, filter.$2, id: filter.$3)) &&
            includedTags.every((tag) =>
                _matchesSearchEntity(work, 'tag', tag.$1, id: tag.$2)) &&
            circles.every((circle) =>
                _matchesSearchEntity(work, 'circle', circle.$1, id: circle.$2)) &&
            keywords.every((token) => _matchesRawWorkKeyword(work, token)),
      );
    } catch (e) {
      throw KikoeruApiException('Failed to search works', e);
    }
  }

  Future<Object?> _customSearchEntityId(
    String type,
    String name,
    Map<String, Future<List<dynamic>>> lookups,
  ) async {
    try {
      final entries = await lookups.putIfAbsent(
          type,
          () => switch (type) {
                'tag' => getAllTags(),
                'va' => getAllVas(),
                _ => getAllCircles(),
              });
      for (final entry in entries.whereType<Map>()) {
        final entryName = entry['name']?.toString().trim() ?? '';
        if (entryName.toLowerCase() == name.toLowerCase()) {
          return entry['id'];
        }
        if (type == 'tag' &&
            TagSearchMatcher.tagMatchesTarget(
              tagName: entryName,
              tagId: entry['id'],
              targetName: name,
            )) {
          return entry['id'];
        }
      }
    } catch (e) {
      _logOutput('[API] Failed to resolve $type ID for "$name": $e');
    }
    return null;
  }

  static bool _matchesSearchEntity(
    dynamic work,
    String type,
    String name, {
    Object? id,
  }) {
    if (work is! Map) return false;

    bool matches(dynamic entry) {
      final label = entry is Map ? entry['name'] : entry;
      final entityId = entry is Map ? entry['id'] : entry;
      if (type == 'tag') {
        return TagSearchMatcher.tagMatchesTarget(
          tagName: label?.toString() ?? '',
          tagId: entityId,
          targetName: name,
          targetId: id,
        );
      }
      return label?.toString().trim().toLowerCase() == name ||
          entityId?.toString().toLowerCase() == name ||
          (id != null && entityId?.toString() == id.toString());
    }

    if (type == 'circle') {
      return matches(work['circle']) ||
          matches(work['circle_id'] ?? work['circleId']) ||
          matches(work['name']);
    }
    final entries = work[type == 'tag' ? 'tags' : 'vas'];
    return entries is List && entries.any(matches);
  }

  static bool _matchesRawWorkKeyword(dynamic work, String token) {
    if (work is! Map) return false;
    final query = token.trim().toLowerCase();
    if (query.isEmpty) return true;
    final title = work['title']?.toString().toLowerCase() ?? '';
    if (title.contains(query)) return true;
    final circle = work['name']?.toString().toLowerCase() ?? '';
    if (circle.contains(query)) return true;
    final idStr = work['id']?.toString().toLowerCase() ?? '';
    if (idStr.isNotEmpty && (idStr == query || 'rj$idStr' == query)) return true;
    final vas = work['vas'];
    if (vas is List &&
        vas.any((va) {
          final vaName =
              (va is Map ? va['name'] : va)?.toString().toLowerCase() ?? '';
          return vaName.contains(query);
        })) {
      return true;
    }
    final tags = work['tags'];
    if (tags is List &&
        tags.any((tag) {
          final tagName = (tag is Map ? tag['name'] : tag)?.toString() ?? '';
          final tagId = tag is Map ? int.tryParse('${tag['id']}') : null;
          return TagSearchMatcher.aliasesFor(
            tagName,
            id: tagId,
          ).any((alias) => alias.contains(query));
        })) {
      return true;
    }
    return false;
  }

  Future<Map<String, dynamic>> _fetchFilteredSearchPage(
    int page,
    int pageSize,
    Future<Map<String, dynamic>> Function(int) fetcher,
    bool Function(dynamic) include,
  ) async {
    final start = (page - 1) * pageSize;
    final end = start + pageSize;
    final visible = <dynamic>[];
    var matched = 0;
    var scanned = 0;
    var total = 0;
    var exhausted = false;

    // Count matching rows before slicing so exclusions cannot create gaps
    // between pages or hide matches on later server pages.
    for (var serverPage = 1; matched <= end && !exhausted; serverPage++) {
      final data = await fetcher(serverPage);
      final works = data['works'] as List? ?? const [];
      final pagination = data['pagination'];
      final serverPageSize =
          pagination is Map ? (pagination['pageSize'] as int? ?? 12) : 12;
      final serverTotal =
          pagination is Map ? pagination['totalCount'] as int? : null;

      scanned += works.length;
      for (final work in works.where(include)) {
        if (matched >= start && matched < end) visible.add(work);
        matched++;
      }
      exhausted = works.isEmpty ||
          (serverTotal == null
              ? works.length < serverPageSize
              : scanned >= serverTotal);
      total =
          matched + (exhausted ? 0 : (serverTotal ?? scanned + 1) - scanned);
    }

    return {
      'works': visible,
      'pagination': {
        'currentPage': page,
        'pageSize': pageSize,
        'totalCount': total,
      },
    };
  }

  // Tags API
  Future<List<dynamic>> getAllTags() async {
    try {
      final response = await _dio.get('/api/tags/');
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to get tags', e);
    }
  }

  Future<List<Tag>> searchTags(String query) async {
    try {
      final tags = await getAllTags();
      final filteredTags = tags
          .where((tag) => tag['name']
              .toString()
              .toLowerCase()
              .contains(query.toLowerCase()))
          .map((tag) => Tag.fromJson(tag))
          .toList();
      return filteredTags;
    } catch (e) {
      throw KikoeruApiException('Failed to search tags', e);
    }
  }

  // VAs API
  Future<List<dynamic>> getAllVas() async {
    try {
      final response = await _dio.get('/api/vas/');
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to get VAs', e);
    }
  }

  Future<List<Va>> searchVas(String query) async {
    try {
      final vas = await getAllVas();
      final filteredVas = vas
          .where((va) =>
              va['name'].toString().toLowerCase().contains(query.toLowerCase()))
          .map((va) => Va.fromJson(va))
          .toList();
      return filteredVas;
    } catch (e) {
      throw KikoeruApiException('Failed to search VAs', e);
    }
  }

  // Circles API
  Future<List<dynamic>> getAllCircles() async {
    try {
      final response = await _dio.get('/api/circles/');
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to get circles', e);
    }
  }

  // Tracks API
  Future<List<dynamic>> getWorkTracks(int workId,
      {bool forceRefresh = false}) async {
    final host = _host;
    try {
      // 1. 尝试从缓存获取
      if (!forceRefresh) {
        final cachedJson =
            await CacheService.getCachedWorkTracks(workId, host: host);
        if (cachedJson != null) {
          _logOutput('[API] 从缓存加载作品文件列表: $workId');
          return jsonDecode(cachedJson) as List<dynamic>;
        }
      }

      // 2. 缓存未命中，从网络获取
      if (forceRefresh) {
        _logOutput('[API] 强制刷新作品文件列表: $workId');
      }
      if (host != _host) throw StateError('Server changed during cache lookup');
      final response = await _dio.get('/api/tracks/$workId');
      final tracks = response.data as List<dynamic>;

      // 3. 保存到缓存
      await CacheService.cacheWorkTracks(workId, jsonEncode(tracks),
          host: host);
      _logOutput('[API] 已缓存作品文件列表: $workId');

      return tracks;
    } catch (e) {
      throw KikoeruApiException('Failed to get tracks', e);
    }
  }

  // Reviews API
  Future<Map<String, dynamic>> getWorkReviews(int workId,
      {int page = 1, int pageSize = 20}) async {
    if (_isOfficialServer) {
      return _getWorkReviewsOfficial(workId, page: page, pageSize: pageSize);
    } else {
      return _getWorkReviewsCustom(workId, page: page, pageSize: pageSize);
    }
  }

  Future<Map<String, dynamic>> _getWorkReviewsOfficial(int workId,
      {int page = 1, int pageSize = 20}) async {
    try {
      final response = await _dio.get(
        '/api/review/$workId',
        queryParameters: {
          'page': page,
          'pageSize': pageSize,
        },
      );
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to get reviews', e);
    }
  }

  Future<Map<String, dynamic>> _getWorkReviewsCustom(int workId,
      {int page = 1, int pageSize = 20}) async {
    // Local backend does not support getting reviews for a specific work
    // Return empty structure to avoid errors
    return {
      'reviews': [],
      'pagination': {
        'currentPage': 1,
        'pageSize': pageSize,
        'totalCount': 0,
      }
    };
  }

  /// 获取当前账户的 Review/收藏状态列表
  /// 支持的 filter: marked, listening, listened, replay, postponed
  /// 传入 null 或空字符串时为全部
  Future<Map<String, dynamic>> getMyReviews({
    int page = 1,
    int pageSize = 20,
    String? filter,
    String order = 'updated_at',
    String sort = 'desc',
  }) async {
    if (!_isOfficialServer) {
      return _fetchCombinedPages(
        page: page,
        pageSize: pageSize,
        fetcher: (p) async {
          try {
            final query = <String, dynamic>{
              'page': p,
              'pageSize': 12, // Force 12 for custom server
              'order': order,
              'sort': sort,
            };
            if (filter != null && filter.isNotEmpty) {
              query['filter'] = filter;
            }
            final response = await _dio.get(
              '/api/review',
              queryParameters: query,
            );
            return response.data;
          } catch (e) {
            throw KikoeruApiException('Failed to get my reviews', e);
          }
        },
      );
    }

    // Official server also has a limit of 20 items per page for reviews
    return _fetchCombinedPages(
      page: page,
      pageSize: pageSize,
      serverPageSize: 20,
      fetcher: (p) async {
        try {
          final query = <String, dynamic>{
            'page': p,
            'pageSize': 20, // Force 20 for official server
            'order': order,
            'sort': sort,
          };
          if (filter != null && filter.isNotEmpty) {
            query['filter'] = filter;
          }
          final response = await _dio.get(
            '/api/review',
            queryParameters: query,
          );
          return response.data;
        } catch (e) {
          throw KikoeruApiException('Failed to get my reviews', e);
        }
      },
    );
  }

  /// 更新作品的收藏/进度状态
  Future<Map<String, dynamic>> updateReviewProgress(
    int workId, {
    String? progress,
    int? rating,
    String? reviewText,
  }) async {
    if (_isOfficialServer) {
      return _updateReviewProgressOfficial(workId,
          progress: progress, rating: rating, reviewText: reviewText);
    } else {
      return _updateReviewProgressCustom(workId,
          progress: progress, rating: rating, reviewText: reviewText);
    }
  }

  Future<Map<String, dynamic>> _updateReviewProgressOfficial(
    int workId, {
    String? progress,
    int? rating,
    String? reviewText,
  }) async {
    try {
      final data = <String, dynamic>{
        'work_id': workId,
      };
      if (progress != null) data['progress'] = progress;
      if (rating != null) data['rating'] = rating;
      if (reviewText != null) data['review_text'] = reviewText;

      final response = await _dio.put(
        '/api/review',
        data: data,
      );

      await CacheService.invalidateWorkDetailCache(
        workId,
        host: response.requestOptions.baseUrl,
      );
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to update review progress', e);
    }
  }

  Future<Map<String, dynamic>> _updateReviewProgressCustom(
    int workId, {
    String? progress,
    int? rating,
    String? reviewText,
  }) async {
    _logOutput(
        '[API] 更新评论状态: workId=$workId, progress=$progress, rating=$rating, reviewText=${reviewText != null ? "exists" : "null"}');
    try {
      final data = <String, dynamic>{
        'work_id': workId,
      };
      final queryParams = <String, dynamic>{};

      if (progress != null) {
        data['progress'] = progress;
      } else {
        queryParams['starOnly'] = true;
      }
      if (rating != null) {
        data['rating'] = rating;
      } else {
        queryParams['starOnly'] = false;
        queryParams['progressOnly'] = true;
      }
      if (reviewText != null) data['review_text'] = reviewText;
      if ((progress != null && rating != null) || reviewText != null) {
        queryParams['starOnly'] = false;
      }

      final response = await _dio.put(
        '/api/review',
        data: data,
        queryParameters: queryParams,
      );

      // 更新成功后清除该作品的详情缓存，确保下次获取最新状态
      await CacheService.invalidateWorkDetailCache(
        workId,
        host: response.requestOptions.baseUrl,
      );

      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to update review progress', e);
    }
  }

  /// 删除作品的评论/收藏状态
  Future<void> deleteReview(int workId) async {
    if (_isOfficialServer) {
      await _deleteReviewOfficial(workId);
    } else {
      await _deleteReviewCustom(workId);
    }
  }

  Future<void> _deleteReviewOfficial(int workId) async {
    try {
      final response = await _dio.delete(
        '/api/review',
        queryParameters: {'work_id': workId},
      );
      await CacheService.invalidateWorkDetailCache(
        workId,
        host: response.requestOptions.baseUrl,
      );
    } catch (e) {
      throw KikoeruApiException('Failed to delete review', e);
    }
  }

  Future<void> _deleteReviewCustom(int workId) async {
    try {
      final response = await _dio.delete(
        '/api/review',
        queryParameters: {'work_id': workId},
      );

      // 删除成功后清除该作品的详情缓存，确保下次获取最新状态
      await CacheService.invalidateWorkDetailCache(
        workId,
        host: response.requestOptions.baseUrl,
      );
    } catch (e) {
      throw KikoeruApiException('Failed to delete review', e);
    }
  }

  /// 投票作品标签
  /// status: 0=取消投票, 1=支持, 2=反对
  Future<Map<String, dynamic>> voteWorkTag({
    required int workId,
    required int tagId,
    required int status,
  }) async {
    try {
      final response = await _dio.post(
        '/api/vote/vote-work-tag',
        data: {
          'workID': workId,
          'tagID': tagId,
          'status': status,
        },
      );

      // 投票成功后清除该作品的详情缓存，确保下次获取最新状态
      await CacheService.invalidateWorkDetailCache(
        workId,
        host: response.requestOptions.baseUrl,
      );

      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to vote work tag', e);
    }
  }

  /// 添加标签到作品
  /// tagIds: 要添加的标签ID数组
  Future<Map<String, dynamic>> attachTagsToWork({
    required int workId,
    required List<int> tagIds,
  }) async {
    try {
      final response = await _dio.post(
        '/api/vote/attach-tags-to-work',
        data: {
          'workID': workId,
          'tagIDs': tagIds,
        },
      );

      // 添加成功后清除该作品的详情缓存，确保下次获取最新状态
      await CacheService.invalidateWorkDetailCache(
        workId,
        host: response.requestOptions.baseUrl,
      );

      return response.data;
    } on DioException catch (e) {
      // 检查是否是需要绑定邮箱的错误
      if (e.response?.statusCode == 400) {
        final errorData = e.response?.data;
        if (errorData is Map &&
            errorData['error'] == 'vote.mustBindEmailFirst') {
          throw KikoeruApiException(
            'Must bind email first',
            'vote.mustBindEmailFirst',
          );
        }
      }
      throw KikoeruApiException('Failed to attach tags to work', e);
    } catch (e) {
      throw KikoeruApiException('Failed to attach tags to work', e);
    }
  }

  // Favorites API
  Future<Map<String, dynamic>> getFavorites(
      {int page = 1, int pageSize = 20}) async {
    if (!_isOfficialServer) {
      return _fetchCombinedPages(
        page: page,
        pageSize: pageSize,
        fetcher: (p) async {
          try {
            final response = await _dio.get(
              '/api/favourites',
              queryParameters: {
                'page': p,
                'pageSize': 12, // Force 12 for custom server
              },
            );
            return response.data;
          } catch (e) {
            throw KikoeruApiException('Failed to get favorites', e);
          }
        },
      );
    }

    // Official server might also have a limit for favorites, applying similar logic
    return _fetchCombinedPages(
      page: page,
      pageSize: pageSize,
      serverPageSize: 20,
      fetcher: (p) async {
        try {
          final response = await _dio.get(
            '/api/favourites',
            queryParameters: {
              'page': p,
              'pageSize': 20, // Force 20 for official server
            },
          );
          return response.data;
        } catch (e) {
          throw KikoeruApiException('Failed to get favorites', e);
        }
      },
    );
  }

  Future<void> addToFavorites(int workId) async {
    try {
      await _dio.put('/api/favourites/$workId');
    } catch (e) {
      throw KikoeruApiException('Failed to add to favorites', e);
    }
  }

  Future<void> removeFromFavorites(int workId) async {
    try {
      await _dio.delete('/api/favourites/$workId');
    } catch (e) {
      throw KikoeruApiException('Failed to remove from favorites', e);
    }
  }

  // Playlists API
  Future<List<dynamic>> getPlaylists() async {
    try {
      final response = await _dio.get('/api/playlists');
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to get playlists', e);
    }
  }

  /// 获取用户的播放列表（需要token）
  /// page: 页码（从1开始）
  /// pageSize: 每页数量
  /// filterBy: 筛选条件（固定为'all'）
  Future<Map<String, dynamic>> getUserPlaylists({
    int page = 1,
    int pageSize = 20,
    String filterBy = 'all',
  }) async {
    try {
      final response = await _dio.get(
        '/api/playlist/get-playlists',
        queryParameters: {
          'page': page,
          'pageSize': pageSize,
          'filterBy': filterBy,
        },
      );
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to get user playlists', e);
    }
  }

  /// 创建播放列表（需要token）
  /// name: 播放列表名称（必填）
  /// privacy: 隐私设置 0=私享(只有您可以观看), 1=不公开(知道链接的人才能观看), 2=公开(任何人都可以观看)
  /// locale: 语言区域，默认'zh-CN'
  /// description: 描述（可选）
  /// works: 作品ID列表，默认为空列表
  Future<Map<String, dynamic>> createPlaylist({
    required String name,
    int privacy = 0,
    String locale = 'zh-CN',
    String? description,
    List<int>? works,
  }) async {
    try {
      final data = {
        'name': name,
        'privacy': privacy,
        'locale': locale,
        'works': works ?? [],
      };

      if (description != null && description.isNotEmpty) {
        data['description'] = description;
      }

      final response = await _dio.post(
        '/api/playlist/create-playlist',
        data: data,
      );
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to create playlist', e);
    }
  }

  /// 添加(收藏)别人的播放列表
  Future<Map<String, dynamic>> likePlaylist(String playlistId) async {
    try {
      final response = await _dio.post(
        '/api/playlist/like-playlist',
        data: {'id': playlistId},
      );
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to like playlist', e);
    }
  }

  /// 取消收藏播放列表（删除不属于自己的播放列表）
  Future<Map<String, dynamic>> removeLikePlaylist(String playlistId) async {
    try {
      final response = await _dio.post(
        '/api/playlist/remove-like-playlist',
        data: {'id': playlistId},
      );
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to remove liked playlist', e);
    }
  }

  /// 删除自己创建的播放列表
  Future<Map<String, dynamic>> deletePlaylist(String playlistId) async {
    try {
      final response = await _dio.post(
        '/api/playlist/delete-playlist',
        data: {'id': playlistId},
      );
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to delete playlist', e);
    }
  }

  /// 编辑播放列表元数据
  Future<Map<String, dynamic>> editPlaylistMetadata({
    required String id,
    required String name,
    required int privacy,
    required String description,
  }) async {
    try {
      final response = await _dio.post(
        '/api/playlist/edit-playlist-metadata',
        data: {
          'id': id,
          'data': {
            'name': name,
            'privacy': privacy,
            'description': description,
          },
        },
      );
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to edit playlist metadata', e);
    }
  }

  /// 添加作品到播放列表
  Future<Map<String, dynamic>> addWorksToPlaylist({
    required String playlistId,
    required List<String> works,
  }) async {
    try {
      final response = await _dio.post(
        '/api/playlist/add-works-to-playlist',
        data: {
          'id': playlistId,
          'works': works,
        },
      );
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to add works to playlist', e);
    }
  }

  /// 从播放列表移除作品
  Future<Map<String, dynamic>> removeWorksFromPlaylist({
    required String playlistId,
    required List<int> works,
  }) async {
    try {
      final response = await _dio.post(
        '/api/playlist/remove-works-from-playlist',
        data: {
          'id': playlistId,
          'works': works,
        },
      );
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to remove works from playlist', e);
    }
  }

  /// 获取播放列表元数据
  Future<Map<String, dynamic>> getPlaylistMetadata(String playlistId) async {
    try {
      final response = await _dio.get(
        '/api/playlist/get-playlist-metadata',
        queryParameters: {'id': playlistId},
      );
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to get playlist metadata', e);
    }
  }

  /// 获取播放列表中的作品
  Future<Map<String, dynamic>> getPlaylistWorks({
    required String playlistId,
    int page = 1,
    int pageSize = 12,
  }) async {
    try {
      final response = await _dio.get(
        '/api/playlist/get-playlist-works',
        queryParameters: {
          'id': playlistId,
          'page': page,
          'pageSize': pageSize,
        },
      );
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to get playlist works', e);
    }
  }

  // Progress API
  Future<void> updateProgress(int workId, double progress) async {
    try {
      await _dio.put(
        '/api/progress/$workId',
        data: {'progress': progress},
      );
    } catch (e) {
      throw KikoeruApiException('Failed to update progress', e);
    }
  }

  Future<Map<String, dynamic>> getProgress(int workId) async {
    try {
      final response = await _dio.get('/api/progress/$workId');
      return response.data;
    } catch (e) {
      throw KikoeruApiException('Failed to get progress', e);
    }
  }

  // Download API
  String getDownloadUrl(String hash, String fileName) {
    return ServerUtils.resolveServerAssetUrl(
      _host,
      '/api/media/download/$hash/${Uri.encodeComponent(fileName)}',
    );
  }

  String getStreamUrl(String hash, String fileName) {
    return ServerUtils.resolveServerAssetUrl(
      _host,
      '/api/media/stream/$hash/${Uri.encodeComponent(fileName)}',
    );
  }

  String getCoverUrl(int workId) {
    return ServerUtils.resolveServerAssetUrl(_host, '/api/cover/$workId');
  }

  // Cleanup
  void dispose() {
    _dio.close();
  }
}

// Provider
final kikoeruApiServiceProvider = Provider<KikoeruApiService>((ref) {
  return KikoeruApiService();
});

class KikoeruApiException implements Exception {
  final String message;
  final dynamic originalError;

  KikoeruApiException(this.message, this.originalError);

  @override
  String toString() => 'KikoeruApiException: $message';
}

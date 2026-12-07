import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/account.dart';
import '../models/user.dart';
import '../services/account_database.dart';
import '../services/kikoeru_api_service.dart';
import '../services/log_service.dart';
import '../services/storage_service.dart';
import '../utils/server_utils.dart';

final _log = LogService.instance;

final kikoeruApiServiceProvider = Provider<KikoeruApiService>((ref) {
  return KikoeruApiService();
});

class AuthState extends Equatable {
  static const _unchanged = Object();

  final User? currentUser;
  final String? token;
  final String? host;
  final bool isLoading;
  final String? error;
  final bool isLoggedIn;
  final AccountAuthMode authMode;
  final String? siteLabel;

  const AuthState({
    this.currentUser,
    this.token,
    this.host,
    this.isLoading = false,
    this.error,
    this.isLoggedIn = false,
    this.authMode = AccountAuthMode.credentials,
    this.siteLabel,
  });

  bool get isAuthenticated => isLoggedIn;

  AuthState copyWith({
    User? currentUser,
    String? token,
    String? host,
    bool? isLoading,
    String? error,
    bool? isLoggedIn,
    AccountAuthMode? authMode,
    Object? siteLabel = _unchanged,
  }) {
    return AuthState(
      currentUser: currentUser ?? this.currentUser,
      token: token ?? this.token,
      host: host ?? this.host,
      isLoading: isLoading ?? this.isLoading,
      error: error,
      isLoggedIn: isLoggedIn ?? this.isLoggedIn,
      authMode: authMode ?? this.authMode,
      siteLabel: identical(siteLabel, _unchanged)
          ? this.siteLabel
          : siteLabel as String?,
    );
  }

  @override
  List<Object?> get props => [
        currentUser,
        token,
        host,
        isLoading,
        error,
        isLoggedIn,
        authMode,
        siteLabel,
      ];
}

class AuthNotifier extends StateNotifier<AuthState> {
  static const _sessionKeys = [
    'auth_token',
    'server_host',
    'current_user',
    'server_cookie',
  ];

  final KikoeruApiService _apiService;
  final AccountDatabase _accounts = AccountDatabase.instance;
  late Future<void> _sessionOperations;

  AuthNotifier(this._apiService) : super(const AuthState()) {
    _sessionOperations = _loadCurrentUser();
  }

  Future<T> _runSessionOperation<T>(Future<T> Function() operation) {
    final result = _sessionOperations.then((_) => operation());
    _sessionOperations = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _loadCurrentUser() async {
    Account? activeAccount;
    try {
      activeAccount = await _accounts.getActiveAccount();
    } catch (e) {
      _log.captureOutput('[Auth] Failed to load active account: $e');
    }

    if (activeAccount?.authMode == AccountAuthMode.noAuth) {
      final account = activeAccount!;
      final host = ServerUtils.normalizeServerBaseUrl(account.host);
      _publishSession(
          account, _directUser(host, account.siteLabel, account.serverCookie));
      return;
    }

    try {
      final token = StorageService.getString('auth_token');
      final host = ServerUtils.normalizeServerBaseUrl(
        StorageService.getString('server_host') ?? '',
      );
      final savedUserData = StorageService.getMap('current_user');
      final savedUser =
          savedUserData == null ? null : User.fromJson(savedUserData);
      if (token != null &&
          token.isNotEmpty &&
          host.isNotEmpty &&
          (activeAccount == null ||
              (ServerUtils.normalizeServerBaseUrl(activeAccount.host) == host &&
                  (savedUser == null ||
                      activeAccount.username == savedUser.name)))) {
        final account = activeAccount ??
            Account(
              username: savedUser?.name ?? '',
              password: savedUser?.password ?? '',
              host: host,
              serverCookie: StorageService.getString('server_cookie'),
              authMode: AccountAuthMode.forCredentials(
                savedUser?.name ?? '',
                savedUser?.password ?? '',
              ),
            );
        final client = _apiService.createSessionClient();
        try {
          client.init(token, host, serverCookie: account.serverCookie);
          final user =
              _authenticatedUser(await client.getUserInfo(), account, token);
          _publishSession(account, user);
          return;
        } finally {
          client.dispose();
        }
      }
    } catch (e) {
      _log.captureOutput('[Auth] Failed to validate saved session: $e');
    }

    if (activeAccount == null) {
      _apiService.init(null, null);
      if (mounted) state = const AuthState();
      return;
    }

    try {
      final user = await _requestCredentials(activeAccount);
      await _commitSession(activeAccount, user);
    } catch (e) {
      _log.captureOutput('[Auth] Failed to renew saved session: $e');
      final host = ServerUtils.normalizeServerBaseUrl(activeAccount.host);
      _publishSession(
        activeAccount,
        User(
          name: activeAccount.username,
          group: 'guest',
          host: host,
          password: activeAccount.password,
          token: '',
          serverCookie: activeAccount.serverCookie,
          lastUpdateTime: DateTime.now(),
        ),
        isLoggedIn: false,
        error: '网络连接失败，以离线模式启动',
      );
    }
  }

  Future<bool> login(
    String username,
    String password,
    String host,
    String? serverCookie, {
    bool silent = false,
    String? siteLabel,
  }) =>
      _runSessionOperation(() => _openCredentials(
            username,
            password,
            host,
            serverCookie,
            siteLabel,
            silent: silent,
          ));

  Future<bool> register(
    String username,
    String password,
    String host, [
    String? serverCookie,
    String? siteLabel,
  ]) =>
      _runSessionOperation(() => _openCredentials(
            username,
            password,
            host,
            serverCookie,
            siteLabel,
            register: true,
          ));

  Future<bool> _openCredentials(
    String username,
    String password,
    String rawHost,
    String? serverCookie,
    String? siteLabel, {
    bool silent = false,
    bool register = false,
  }) async {
    if (!silent && mounted) state = state.copyWith(isLoading: true);
    try {
      final account = Account(
        username: username,
        password: password,
        host: ServerUtils.normalizeServerBaseUrl(rawHost),
        serverCookie: serverCookie,
        authMode: AccountAuthMode.forCredentials(username, password),
        siteLabel: siteLabel,
      );
      final user = await _requestCredentials(account, register: register);
      await _saveAndCommitAccount(account, user);
      return true;
    } catch (e) {
      _log.captureOutput('[Auth] Authentication failed: $e');
      if (!silent && mounted) {
        state = state.copyWith(
          isLoading: false,
          error: register ? _registrationError(e) : 'Login failed: $e',
        );
      }
      return false;
    }
  }

  Future<User> _requestCredentials(
    Account account, {
    bool register = false,
  }) async {
    final host = ServerUtils.normalizeServerBaseUrl(account.host);
    if (host.isEmpty) throw const FormatException('服务器地址不能为空');
    final client = _apiService.createSessionClient();
    try {
      client.init('', host, serverCookie: account.serverCookie);
      final response = register
          ? await client.register(account.username, account.password, host)
          : await client.login(account.username, account.password, host);
      final token = response['token'] as String?;
      if (token == null || token.isEmpty) {
        throw StateError('No token received from server');
      }
      client.init(token, host, serverCookie: account.serverCookie);
      final userInfo =
          response['user'] == null ? await client.getUserInfo() : response;
      return _authenticatedUser(userInfo, account, token);
    } finally {
      client.dispose();
    }
  }

  User _authenticatedUser(
    Map<String, dynamic> userInfo,
    Account account,
    String token,
  ) {
    final host = ServerUtils.normalizeServerBaseUrl(account.host);
    final user = User.fromJson(userInfo);
    if (ServerUtils.isOfficialServer(host) && !user.loggedIn) {
      throw StateError('User not logged in');
    }
    return user.copyWith(
      host: host,
      password: account.password,
      token: token,
      serverCookie: account.serverCookie,
      lastUpdateTime: DateTime.now(),
    );
  }

  String _registrationError(Object error) {
    final cause = error is KikoeruApiException ? error.originalError : null;
    if (cause is DioException && cause.response?.statusCode == 403) {
      var data = cause.response?.data;
      if (data is String) {
        try {
          data = jsonDecode(data);
        } on FormatException {
          // Keep the default message for non-JSON responses.
        }
      }
      if (data is Map && data['error'] != null) return data['error'].toString();
    }
    return 'Registration failed: $error';
  }

  Future<bool> connectWithoutAuth(
    String rawHost, {
    String? siteLabel,
    String? serverCookie,
  }) =>
      _runSessionOperation(() async {
        if (mounted) state = state.copyWith(isLoading: true);
        try {
          final host = await _probeDirectConnection(rawHost, serverCookie);
          final account = Account(
            username: '',
            password: '',
            host: host,
            serverCookie: serverCookie,
            authMode: AccountAuthMode.noAuth,
            siteLabel: siteLabel?.trim(),
          );
          await _saveAndCommitAccount(
            account,
            _directUser(host, account.siteLabel, serverCookie),
          );
          return true;
        } catch (e) {
          if (mounted) {
            state = state.copyWith(
                isLoading: false,
                error: '免登录连接失败：${e is StateError ? e.message : e}');
          }
          return false;
        }
      });

  Future<String> _probeDirectConnection(String host, String? cookie) async {
    final result = await _apiService.probeServer(
      ServerUtils.normalizeServerBaseUrl(host),
      serverCookie: cookie,
    );
    if (!result.reachable || result.error != null) {
      throw StateError(result.error ?? '无法连接到服务器');
    }
    if (result.authRequired) {
      throw StateError('此服务器需要登录，请使用账号和密码连接');
    }
    return result.normalizedBaseUrl;
  }

  User _directUser(String host, String? label, String? cookie) => User(
        name: label?.isNotEmpty == true ? label! : '免登录直连',
        group: 'local',
        host: host,
        token: '',
        serverCookie: cookie,
        loggedIn: true,
      );

  Future<void> _saveAndCommitAccount(Account account, User user) async {
    final accounts = await _accounts.getAllAccounts();
    final existing = accounts
        .where((saved) =>
            saved.username == account.username &&
            (saved.authMode == AccountAuthMode.noAuth) ==
                (account.authMode == AccountAuthMode.noAuth) &&
            ServerUtils.cacheNamespaceForHost(saved.host) ==
                ServerUtils.cacheNamespaceForHost(account.host))
        .firstOrNull;
    final now = DateTime.now();
    final updated = account.copyWith(
      id: existing?.id,
      createdAt: existing?.createdAt ?? now,
      lastUsedAt: now,
      isActive: true,
      siteLabel: account.siteLabel ?? existing?.siteLabel,
    );
    final sessionUser = updated.authMode == AccountAuthMode.noAuth
        ? _directUser(updated.host, updated.siteLabel, updated.serverCookie)
        : user;
    await _commitSession(updated, sessionUser, saveAccount: () async {
      if (updated.id == null) {
        await _accounts.createAccount(updated);
      } else if (await _accounts.updateAccount(updated) == 0) {
        throw StateError('账号已不存在');
      }
    });
  }

  Future<bool> switchAccount(Account account) => _runSessionOperation(() async {
        if (mounted) state = state.copyWith(isLoading: true);
        try {
          final id = account.id;
          final target = id == null ? null : await _accounts.getAccount(id);
          if (target == null || id == null) throw StateError('账号已不存在');

          final User user;
          if (target.authMode == AccountAuthMode.noAuth) {
            final host =
                await _probeDirectConnection(target.host, target.serverCookie);
            user = _directUser(host, target.siteLabel, target.serverCookie);
          } else {
            user = await _requestCredentials(target);
          }

          await _commitSession(target, user, saveAccount: () async {
            if (await _accounts.setActiveAccount(id) == 0) {
              throw StateError('账号已不存在');
            }
          });
          return true;
        } catch (e) {
          if (mounted) {
            state = state.copyWith(
                isLoading: false,
                error: '切换账号失败：${e is StateError ? e.message : e}');
          }
          return false;
        }
      });

  Future<void> _commitSession(
    Account account,
    User user, {
    Future<void> Function()? saveAccount,
  }) async {
    final previous = {
      for (final key in _sessionKeys) key: StorageService.getString(key),
    };
    try {
      await StorageService.setString('auth_token', user.token ?? '');
      await StorageService.setString('server_host', user.host!);
      await StorageService.setMap('current_user', user.toJson());
      await _writeStorageString('server_cookie', account.serverCookie);
      await saveAccount?.call();
    } catch (_) {
      for (final entry in previous.entries) {
        await _writeStorageString(entry.key, entry.value);
      }
      rethrow;
    }
    _publishSession(account, user);
  }

  Future<void> _writeStorageString(String key, String? value) {
    return value == null || (key == 'server_cookie' && value.isEmpty)
        ? StorageService.remove(key)
        : StorageService.setString(key, value);
  }

  void _publishSession(
    Account account,
    User user, {
    bool isLoggedIn = true,
    String? error,
  }) {
    _apiService.init(user.token, user.host, serverCookie: account.serverCookie);
    if (!mounted) return;
    state = AuthState(
      currentUser: user,
      token: user.token,
      host: user.host,
      isLoggedIn: isLoggedIn,
      authMode: account.authMode,
      siteLabel: account.siteLabel,
      error: error,
    );
  }

  Future<void> updateSiteLabel(int accountId, String? label) =>
      _runSessionOperation(() async {
        final cleaned = label?.trim();
        final siteLabel = cleaned?.isEmpty == true ? null : cleaned;
        await _accounts.updateSiteLabel(accountId, siteLabel);
        final account = await _accounts.getActiveAccount();
        if (!mounted || account?.id != accountId) return;

        final user = state.currentUser;
        if (user != null && state.authMode == AccountAuthMode.noAuth) {
          final updated =
              _directUser(user.host!, siteLabel, account!.serverCookie);
          await StorageService.setMap('current_user', updated.toJson());
          if (!mounted) return;
          state = state.copyWith(currentUser: updated, siteLabel: siteLabel);
        } else {
          state = state.copyWith(siteLabel: siteLabel);
        }
      });

  Future<void> updateHost(String host) => _runSessionOperation(() async {
        if (!mounted || state.token == null) return;
        final normalizedHost = ServerUtils.normalizeServerBaseUrl(host);
        final cookie = state.currentUser?.serverCookie;
        await _writeStorageString('server_cookie', cookie);
        await StorageService.setString('server_host', normalizedHost);
        _apiService.init(state.token, normalizedHost, serverCookie: cookie);
        if (mounted) {
          state = state.copyWith(
            host: normalizedHost,
            currentUser: state.currentUser?.copyWith(host: normalizedHost),
          );
        }
      });

  Future<void> logout() => _runSessionOperation(() async {
        try {
          await _accounts.clearActiveAccount();
        } catch (e) {
          _log.captureOutput('[Auth] Failed to clear active account: $e');
        }
        try {
          for (final key in _sessionKeys) {
            await StorageService.remove(key);
          }
        } catch (e) {
          _log.captureOutput('[Auth] Failed to clear storage: $e');
        }
        _apiService.init(null, null);
        if (mounted) state = const AuthState();
      });

  Future<void> switchUser(User user) => _runSessionOperation(() async {
        final token = user.token;
        final host = ServerUtils.normalizeServerBaseUrl(user.host ?? '');
        if (token == null || host.isEmpty) {
          throw StateError('Invalid user data: missing token or host');
        }
        final account = Account(
          username: user.name,
          password: user.password ?? '',
          host: host,
          serverCookie: user.serverCookie,
          authMode:
              AccountAuthMode.forCredentials(user.name, user.password ?? ''),
        );
        await _commitSession(
          account,
          user.copyWith(host: host),
          saveAccount: _accounts.clearActiveAccount,
        );
      });

  Future<List<User>> getSavedUsers() async {
    final userKeys = StorageService.getAllUserKeys();
    final users = <User>[];

    for (final key in userKeys) {
      if (key != 'current_user' &&
          key != 'auth_token' &&
          key != 'server_host') {
        final userData = StorageService.getUser<Map<String, dynamic>>(key);
        if (userData != null) {
          try {
            users.add(User.fromJson(userData));
          } catch (e) {
            // Invalid user data, remove it
            await StorageService.removeUser(key);
          }
        }
      }
    }

    return users;
  }

  Future<void> saveUser(User user) async {
    final key = 'user_${user.name}_${user.host}';
    await StorageService.setUser(key, user.toJson());
  }

  Future<void> removeUser(User user) async {
    final key = 'user_${user.name}_${user.host}';
    await StorageService.removeUser(key);

    // If removing current user, logout
    if (state.currentUser == user) {
      await logout();
    }
  }

  /// 重新尝试连接（用于从离线模式恢复）
  Future<void> retryConnection() async {
    _log.captureOutput('[Auth] Retrying connection...');
    await _runSessionOperation(_loadCurrentUser);
  }

  void clearError() {
    state = state.copyWith(error: null);
  }
}

// Providers
final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  final apiService = ref.watch(kikoeruApiServiceProvider);
  return AuthNotifier(apiService);
});

// Convenience providers
final isLoggedInProvider = Provider<bool>((ref) {
  return ref.watch(authProvider).isLoggedIn;
});

final currentUserProvider = Provider<User?>((ref) {
  return ref.watch(authProvider).currentUser;
});

final authTokenProvider = Provider<String?>((ref) {
  return ref.watch(authProvider).token;
});

final serverHostProvider = Provider<String?>((ref) {
  return ref.watch(authProvider).host;
});

import 'package:equatable/equatable.dart';

enum AccountAuthMode {
  credentials('credentials'),
  guest('guest'),
  noAuth('no_auth');

  const AccountAuthMode(this.storageValue);

  final String storageValue;

  static AccountAuthMode fromStorageValue(Object? value) =>
      values.firstWhere((mode) => mode.storageValue == value,
          orElse: () => credentials);

  static AccountAuthMode forCredentials(String username, String password) =>
      username == 'guest' && password == 'guest' ? guest : credentials;
}

class Account extends Equatable {
  static const _unchanged = Object();

  final int? id;
  final String username;
  final String password;
  final String host;
  final bool isActive;
  final String? serverCookie;
  final AccountAuthMode authMode;
  final String? siteLabel;
  final DateTime? createdAt;
  final DateTime? lastUsedAt;

  const Account({
    this.id,
    required this.username,
    required this.password,
    required this.host,
    this.isActive = false,
    this.serverCookie,
    this.authMode = AccountAuthMode.credentials,
    this.siteLabel,
    this.createdAt,
    this.lastUsedAt,
  });

  factory Account.fromMap(Map<String, dynamic> map) {
    return Account(
      id: map['id'] as int?,
      username: map['username'] as String,
      password: map['password'] as String,
      host: map['host'] as String,
      isActive: (map['isActive'] as int) == 1,
      serverCookie: map['serverCookie'] as String?,
      authMode: AccountAuthMode.fromStorageValue(map['authMode']),
      siteLabel: map['siteLabel'] as String?,
      createdAt: map['createdAt'] != null
          ? DateTime.parse(map['createdAt'] as String)
          : null,
      lastUsedAt: map['lastUsedAt'] != null
          ? DateTime.parse(map['lastUsedAt'] as String)
          : null,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'username': username,
      'password': password,
      'host': host,
      'isActive': isActive ? 1 : 0,
      'serverCookie': serverCookie,
      'authMode': authMode.storageValue,
      'siteLabel': siteLabel,
      'createdAt': createdAt?.toIso8601String(),
      'lastUsedAt': lastUsedAt?.toIso8601String(),
    };
  }

  Account copyWith({
    int? id,
    String? username,
    String? password,
    String? host,
    bool? isActive,
    String? serverCookie,
    AccountAuthMode? authMode,
    Object? siteLabel = _unchanged,
    DateTime? createdAt,
    DateTime? lastUsedAt,
  }) {
    return Account(
      id: id ?? this.id,
      username: username ?? this.username,
      password: password ?? this.password,
      host: host ?? this.host,
      isActive: isActive ?? this.isActive,
      serverCookie: serverCookie ?? this.serverCookie,
      authMode: authMode ?? this.authMode,
      siteLabel: identical(siteLabel, _unchanged)
          ? this.siteLabel
          : siteLabel as String?,
      createdAt: createdAt ?? this.createdAt,
      lastUsedAt: lastUsedAt ?? this.lastUsedAt,
    );
  }

  @override
  List<Object?> get props => [
        id,
        username,
        password,
        host,
        isActive,
        serverCookie,
        authMode,
        siteLabel,
        createdAt,
        lastUsedAt,
      ];

  @override
  String toString() =>
      'Account(id: $id, username: $username, host: $host, isActive: $isActive, authMode: $authMode, siteLabel: $siteLabel)';
}

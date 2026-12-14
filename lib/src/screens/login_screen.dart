import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../providers/proxy_provider.dart';
import '../services/kikoeru_api_service.dart';
import '../utils/server_utils.dart';
import '../utils/snackbar_util.dart';
import '../utils/l10n_extensions.dart';
import '../../l10n/app_localizations.dart';
import '../services/proxy_config.dart';
import '../widgets/responsive_dialog.dart';
import '../widgets/radio_option_group.dart';
import '../widgets/settings_option_dialog.dart';
import '../widgets/scrollable_appbar.dart';
import '../widgets/confirmation_dialog.dart';
import 'main_screen.dart';

class LoginScreen extends ConsumerStatefulWidget {
  final bool isAddingAccount; // true when adding from account management

  const LoginScreen({super.key, this.isAddingAccount = false});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

String _normalizedHostString(String host) =>
    ServerUtils.normalizeServerBaseUrl(host);

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _hostController = TextEditingController();
  final _siteLabelController = TextEditingController();
  final _serverCookieController = TextEditingController();
  final _proxyController = TextEditingController();
  final _proxyFocusNode = FocusNode();

  bool _isLogin = true; // true for login, false for register
  bool _obscurePassword = true;
  bool _isLoading = false;
  String? _proxyErrorText;
  bool _isProbing = false;
  ServerProbeResult? _probeResult;

  bool get _isBusy => _isLoading || _isProbing;
  String get _hostValue => _normalizedHostString(_hostController.text);

  String? get _siteLabel {
    final label = _siteLabelController.text.trim();
    return label.isEmpty ? null : label;
  }

  @override
  void initState() {
    super.initState();
    _hostController.text = _normalizedHostString(KikoeruApiService.remoteHost);
    _proxyController.text = ref.read(proxySettingsProvider).address;
    _proxyFocusNode.addListener(_handleProxyFocusChanged);
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    _hostController.dispose();
    _siteLabelController.dispose();
    _serverCookieController.dispose();
    _proxyController.dispose();
    _proxyFocusNode
      ..removeListener(_handleProxyFocusChanged)
      ..dispose();
    super.dispose();
  }

  String? _validateHost(String? input) {
    final raw = input?.trim() ?? '';
    if (raw.isEmpty) return S.of(context).pleaseEnterServerAddress;

    final uri = Uri.tryParse(_normalizedHostString(raw));
    final explicitScheme = RegExp(
      r'^([a-z][a-z0-9+.-]*)://',
      caseSensitive: false,
    ).firstMatch(raw)?.group(1)?.toLowerCase();
    if (uri == null ||
        uri.host.isEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty ||
        (explicitScheme != null &&
            explicitScheme != 'http' &&
            explicitScheme != 'https')) {
      return '请输入有效的 HTTP 或 HTTPS 站点地址';
    }
    return null;
  }

  bool _checkHost() {
    final error = _validateHost(_hostController.text);
    if (error == null) return true;
    SnackBarUtil.showError(context, error);
    return false;
  }

  Future<void> _submit() async {
    if (_isBusy || !_formKey.currentState!.validate()) return;

    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    final host = _hostValue;
    final serverCookie = _serverCookieController.text.trim();
    final siteLabel = _siteLabel;
    final isLogin = _isLogin;
    final s = S.of(context);

    await _openSession(
      (auth) => isLogin
          ? auth.login(
              username,
              password,
              host,
              serverCookie,
              siteLabel: siteLabel,
            )
          : auth.register(username, password, host, serverCookie, siteLabel),
      addedMessage: s.accountAdded(username),
      fallbackError: isLogin ? s.loginFailed : s.registerFailed,
    );
  }

  Future<void> _loginAsGuest() async {
    if (_isBusy || !_checkHost()) return;

    final confirmed = await showCommonConfirmationDialog(
      context: context,
      title: S.of(context).guestModeTitle,
      content: Text(S.of(context).guestModeMessage),
      confirmLabel: S.of(context).continueGuestMode,
      variant: ConfirmationDialogVariant.warning,
    );
    if (!confirmed || !mounted || _isBusy) return;

    final host = _hostValue;
    final serverCookie = _serverCookieController.text.trim();
    final siteLabel = _siteLabel;
    final s = S.of(context);

    await _openSession(
      (auth) => auth.login(
        'guest',
        'guest',
        host,
        serverCookie,
        siteLabel: siteLabel,
      ),
      addedMessage: s.guestAccountAdded,
      fallbackError: s.guestLoginFailed,
    );
  }

  Future<void> _connectWithoutAuth() async {
    if (_isBusy || !_checkHost()) return;

    final host = _hostValue;
    final siteLabel = _siteLabelController.text.trim();
    final serverCookie = _serverCookieController.text.trim();
    await _openSession(
      (auth) => auth.connectWithoutAuth(
        host,
        siteLabel: siteLabel,
        serverCookie: serverCookie,
      ),
      addedMessage: '站点已添加并连接',
      fallbackError: '免登录连接失败',
    );
  }

  Future<void> _openSession(
    Future<bool> Function(AuthNotifier auth) open, {
    required String addedMessage,
    required String fallbackError,
  }) async {
    FocusScope.of(context).unfocus();
    setState(() => _isLoading = true);
    try {
      if (!await _saveProxyAddress() || !mounted) return;

      final success = await open(ref.read(authProvider.notifier));
      if (!mounted) return;
      if (!success) {
        SnackBarUtil.showError(
          context,
          ref.read(authProvider).error ?? fallbackError,
        );
        return;
      }

      if (widget.isAddingAccount) {
        SnackBarUtil.showSuccess(context, addedMessage);
        Navigator.pop(context, true);
      } else {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const MainScreen()),
          (route) => false,
        );
      }
    } catch (_) {
      if (mounted) SnackBarUtil.showError(context, fallbackError);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _toggleMode() {
    setState(() {
      _isLogin = !_isLogin;
    });
    ref.read(authProvider.notifier).clearError();
  }

  Future<void> _showAdvancedSettings() async {
    var proxyMode = ref.read(proxySettingsProvider).mode;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> closeDialog() async {
            _proxyFocusNode.unfocus();
            final accepted = await _saveProxyAddress();
            if (!dialogContext.mounted) return;
            if (accepted) {
              Navigator.of(dialogContext).pop();
            } else {
              setDialogState(() {});
            }
          }

          final colorScheme = Theme.of(context).colorScheme;

          return ResponsiveDialog(
            maxWidth: 520,
            titlePadding: const EdgeInsets.fromLTRB(20, 14, 8, 0),
            contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            title: Row(
              children: [
                Icon(Icons.tune, size: 22, color: colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    S.of(context).loginAdvancedSettings,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: closeDialog,
                  icon: const Icon(Icons.close),
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CompactRadioOptionGroup<ProxyMode>(
                  groupValue: proxyMode,
                  options: [
                    for (final mode in ProxyMode.values)
                      RadioOption(
                        value: mode,
                        title: Text(mode.localizedName(context)),
                        subtitle: Text(mode.localizedDescription(context)),
                      ),
                  ],
                  onChanged: (value) async {
                    if (proxyMode == ProxyMode.manual) {
                      await _saveProxyAddress();
                    }
                    if (!mounted || !dialogContext.mounted) return;
                    await ref
                        .read(proxySettingsProvider.notifier)
                        .setMode(value);
                    if (!dialogContext.mounted) return;
                    setDialogState(() => proxyMode = value);
                  },
                ),
                if (proxyMode == ProxyMode.manual) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: _proxyController,
                    focusNode: _proxyFocusNode,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.done,
                    decoration: settingsDialogInputDecoration(
                      context,
                      labelText: S.of(context).proxyAddress,
                      hintText: '127.0.0.1:7890',
                      helperText: S.of(context).proxyAddressFormat,
                      errorText: _proxyErrorText,
                      prefixIcon: const Icon(Icons.dns_outlined),
                    ),
                    onChanged: (_) {
                      if (_proxyErrorText == null) return;
                      setState(() => _proxyErrorText = null);
                      setDialogState(() {});
                    },
                    onSubmitted: (_) async {
                      await _saveProxyAddress();
                      if (!dialogContext.mounted) return;
                      setDialogState(() {});
                    },
                    onTapOutside: (_) async {
                      _proxyFocusNode.unfocus();
                      await _saveProxyAddress();
                      if (!dialogContext.mounted) return;
                      setDialogState(() {});
                    },
                  ),
                ],
                const SizedBox(height: 16),
                TextField(
                  controller: _serverCookieController,
                  onChanged: (_) => _clearProbeResult(),
                  decoration: settingsDialogInputDecoration(
                    context,
                    labelText: 'Cookie',
                    prefixIcon: const Icon(Icons.security_outlined),
                  ),
                  textInputAction: TextInputAction.done,
                ),
              ],
            ),
          );
        },
      ),
    );
    if (!mounted) return;
    await _saveProxyAddress();
  }

  void _handleProxyFocusChanged() {
    if (!_proxyFocusNode.hasFocus) {
      _saveProxyAddress();
    }
  }

  Future<bool> _saveProxyAddress() async {
    if (ref.read(proxySettingsProvider).mode != ProxyMode.manual) return true;
    final accepted = await ref
        .read(proxySettingsProvider.notifier)
        .setAddress(_proxyController.text);
    if (!mounted) return accepted;
    if (!accepted) {
      setState(() => _proxyErrorText = S.of(context).invalidProxyAddress);
      return false;
    }
    final normalized = ref.read(proxySettingsProvider).address;
    if (!_proxyFocusNode.hasFocus && _proxyController.text != normalized) {
      _proxyController.text = normalized;
    }
    if (_proxyErrorText != null) {
      setState(() => _proxyErrorText = null);
    }
    return true;
  }

  void _clearProbeResult() {
    if (_probeResult != null) setState(() => _probeResult = null);
  }

  Future<void> _probeServer() async {
    if (_isBusy || !_checkHost()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _isProbing = true;
      _probeResult = null;
    });
    final service = KikoeruApiService();
    try {
      if (!await _saveProxyAddress() || !mounted) return;
      final result = await service.probeServer(
        _hostValue,
        serverCookie: _serverCookieController.text.trim(),
      );
      if (mounted) setState(() => _probeResult = result);
    } catch (_) {
      if (mounted)
        SnackBarUtil.showError(context, S.of(context).connectionFailed);
    } finally {
      service.dispose();
      if (mounted) setState(() => _isProbing = false);
    }
  }

  Widget _buildProbeResult(ServerProbeResult result) {
    final theme = Theme.of(context);
    final latency = result.latencyMs;
    final version = result.serverVersion;
    final error = result.error;
    final status = result.reachable ? '站点可达' : '站点不可达';

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              latency == null ? status : '$status · $latency ms',
              style: theme.textTheme.titleSmall?.copyWith(
                color: result.reachable
                    ? theme.colorScheme.primary
                    : theme.colorScheme.error,
              ),
            ),
            const SizedBox(height: 4),
            Text(result.normalizedBaseUrl),
            Text(result.isOfficial ? '官方镜像' : '自建 Kikoeru-express'),
            if (version != null) Text('服务器版本 $version'),
            if (error != null)
              Text(error)
            else if (result.reachable)
              Text(
                result.isOfficial
                    ? '官方镜像支持账号登录或游客模式浏览'
                    : (result.authRequired
                          ? '需要账号密码登录'
                          : '已检测到免鉴权模式 (auth: false)，可直接免登录连接'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final title = Text(
      widget.isAddingAccount
          ? (_isLogin
                ? S.of(context).addAccount
                : S.of(context).registerAccount)
          : (_isLogin ? S.of(context).login : S.of(context).register),
    );

    return Scaffold(
      appBar: ScrollableAppBar(
        title: isLandscape ? null : title,
        centerTitle: !isLandscape,
        flexibleSpace: isLandscape
            ? SafeArea(
                bottom: false,
                child: Row(
                  children: [
                    const Expanded(flex: 2, child: SizedBox.shrink()),
                    Expanded(
                      flex: 3,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: Center(child: title),
                      ),
                    ),
                  ],
                ),
              )
            : null,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: IconButton(
              onPressed: _isBusy ? null : _showAdvancedSettings,
              icon: const Icon(Icons.tune, size: 20),
              tooltip: S.of(context).loginAdvancedSettings,
            ),
          ),
        ],
        // Show back button in adding account mode
        automaticallyImplyLeading: widget.isAddingAccount,
      ),
      body: SafeArea(
        child: isLandscape ? _buildLandscapeLayout() : _buildPortraitLayout(),
      ),
    );
  }

  // 竖屏布局
  Widget _buildPortraitLayout() {
    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Logo/Header
              Container(
                height: 112,
                margin: const EdgeInsets.only(bottom: 12),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Image.asset(
                      'assets/icons/app_icon_login.png',
                      width: 52,
                      height: 52,
                      errorBuilder: (context, error, stackTrace) {
                        // 如果图片加载失败，显示默认图标
                        return Icon(
                          Icons.audiotrack,
                          size: 52,
                          color: Theme.of(context).colorScheme.primary,
                        );
                      },
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'KikoNext',
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                  ],
                ),
              ),
              ..._buildFormFields(),
            ],
          ),
        ),
      ),
    );
  }

  // 横屏布局
  Widget _buildLandscapeLayout() {
    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: Row(
        children: [
          // 左侧：Logo区域
          Expanded(
            flex: 2,
            child: Container(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Image.asset(
                    'assets/icons/app_icon_login.png',
                    width: 80,
                    height: 80,
                    errorBuilder: (context, error, stackTrace) {
                      // 如果图片加载失败，显示默认图标
                      return Icon(
                        Icons.audiotrack,
                        size: 80,
                        color: Theme.of(context).colorScheme.primary,
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'KikoNext',
                    style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
          // 右侧：表单区域
          Expanded(
            flex: 3,
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _buildFormFields(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // 表单字段列表
  List<Widget> _buildFormFields() {
    return [
      TextFormField(
        controller: _hostController,
        enabled: !_isBusy,
        keyboardType: TextInputType.url,
        autocorrect: false,
        textInputAction: TextInputAction.next,
        decoration: InputDecoration(
          labelText: S.of(context).serverAddress,
          hintText: 'http://192.168.1.10:8888',
          helperText: null,
          helperMaxLines: 2,
          prefixIcon: const Icon(Icons.dns_outlined),
          suffixIcon: PopupMenuButton<String>(
            enabled: !_isBusy,
            tooltip: '选择官方镜像',
            icon: const Icon(Icons.arrow_drop_down),
            itemBuilder: (_) => [
              for (final host in ServerUtils.preferredHosts)
                PopupMenuItem(value: host, child: Text(host)),
            ],
            onSelected: (host) {
              _hostController.text = _normalizedHostString(host);
              setState(() => _probeResult = null);
            },
          ),
          border: const OutlineInputBorder(),
        ),
        onChanged: (_) => setState(() => _probeResult = null),
        validator: _validateHost,
      ),
      const SizedBox(height: 12),
      const SizedBox(height: 8),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          onPressed: _isBusy ? null : _probeServer,
          icon: _isProbing
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.sensors),
          label: Text(_isProbing ? S.of(context).testing : '探测站点'),
        ),
      ),
      if (_probeResult case final result?) _buildProbeResult(result),
      if (!ServerUtils.isOfficialServer(_hostValue) ||
          (_probeResult != null &&
              _probeResult!.reachable &&
              !_probeResult!.authRequired &&
              !_probeResult!.isOfficial))
        (_probeResult?.authRequired == false
            ? FilledButton.tonalIcon(
                onPressed: _isBusy ? null : _connectWithoutAuth,
                icon: const Icon(Icons.link),
                label: const Text('免登录直连（无需账号）'),
              )
            : OutlinedButton.icon(
                onPressed: _isBusy ? null : _connectWithoutAuth,
                icon: const Icon(Icons.link),
                label: const Text('免登录直连（无需账号）'),
              )),
      if (_isLoading) const LinearProgressIndicator(),
      const SizedBox(height: 12),

      // Username field
      TextFormField(
        controller: _usernameController,
        enabled: !_isBusy,
        autofillHints: const [AutofillHints.username],
        decoration: InputDecoration(
          labelText: S.of(context).username,
          prefixIcon: const Icon(Icons.person),
          border: const OutlineInputBorder(),
        ),
        validator: (value) {
          if (value == null || value.trim().isEmpty) {
            return S.of(context).pleaseEnterUsername;
          }
          if (!_isLogin && value.trim().length < 5) {
            return S.of(context).usernameMinLength;
          }
          return null;
        },
        textInputAction: TextInputAction.next,
      ),

      const SizedBox(height: 16),

      // Password field
      TextFormField(
        controller: _passwordController,
        enabled: !_isBusy,
        autofillHints: const [AutofillHints.password],
        obscureText: _obscurePassword,
        decoration: InputDecoration(
          labelText: S.of(context).password,
          prefixIcon: const Icon(Icons.lock),
          suffixIcon: IconButton(
            icon: Icon(
              _obscurePassword ? Icons.visibility : Icons.visibility_off,
            ),
            onPressed: () {
              setState(() {
                _obscurePassword = !_obscurePassword;
              });
            },
          ),
          border: const OutlineInputBorder(),
        ),
        validator: (value) {
          if (value == null || value.isEmpty) {
            return S.of(context).pleaseEnterPassword;
          }
          if (!_isLogin && value.length < 5) {
            return S.of(context).passwordMinLength;
          }
          return null;
        },
        textInputAction: TextInputAction.next,
      ),

      ExpansionTile(
        title: const Text('站点备注'),
        tilePadding: EdgeInsets.zero,
        children: [
          TextField(
            controller: _siteLabelController,
            enabled: !_isBusy,
            decoration: const InputDecoration(
              labelText: '站点备注名（选填）',
              prefixIcon: Icon(Icons.label_outline),
              border: OutlineInputBorder(),
            ),
            textInputAction: TextInputAction.next,
          ),
        ],
      ),
      const SizedBox(height: 16),

      FilledButton(
        onPressed: _isBusy ? null : _submit,
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        child: Text(_isLogin ? S.of(context).login : S.of(context).register),
      ),

      const SizedBox(height: 12),

      // Guest login button (only show in login mode)
      if (_isLogin)
        OutlinedButton.icon(
          onPressed: _isBusy ? null : _loginAsGuest,
          icon: const Icon(Icons.person_outline),
          label: Text(S.of(context).guestMode),
          style: OutlinedButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.secondary,
            minimumSize: const Size.fromHeight(52),
          ),
        ),

      const SizedBox(height: 16),

      // Toggle mode button
      TextButton(
        onPressed: _isBusy ? null : _toggleMode,
        child: Text(
          _isLogin
              ? S.of(context).noAccountTapToRegister
              : S.of(context).haveAccountTapToLogin,
          style: TextStyle(color: Theme.of(context).colorScheme.primary),
        ),
      ),
    ];
  }
}

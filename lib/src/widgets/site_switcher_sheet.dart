import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../models/account.dart';
import '../providers/auth_provider.dart';
import '../providers/works_provider.dart';
import '../screens/account_management_screen.dart';
import '../screens/login_screen.dart';
import '../services/account_database.dart';
import '../utils/server_utils.dart';
import '../utils/snackbar_util.dart';

class SiteSwitcherSheet extends ConsumerStatefulWidget {
  const SiteSwitcherSheet({super.key});

  static Future<void> show(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => const SiteSwitcherSheet(),
    );
  }

  @override
  ConsumerState<SiteSwitcherSheet> createState() => _SiteSwitcherSheetState();
}

class _SiteSwitcherSheetState extends ConsumerState<SiteSwitcherSheet> {
  late Future<List<Account>> _accounts;
  Account? _switchingAccount;
  String? _switchError;

  @override
  void initState() {
    super.initState();
    _accounts = AccountDatabase.instance.getAllAccounts();
  }

  void _reloadAccounts() {
    setState(() {
      _accounts = AccountDatabase.instance.getAllAccounts();
      _switchError = null;
    });
  }

  void _refreshWorks() {
    unawaited(ref.read(worksProvider.notifier).loadWorks(
          refresh: true,
          targetPage: 1,
          supersede: true,
        ));
  }

  String _siteName(Account account) {
    final label = account.siteLabel?.trim();
    return label == null || label.isEmpty
        ? ServerUtils.formatDisplayHost(account.host)
        : label;
  }

  Future<void> _switchAccount(Account account) async {
    if (account.isActive || _switchingAccount != null) return;
    setState(() {
      _switchingAccount = account;
      _switchError = null;
    });

    try {
      final success =
          await ref.read(authProvider.notifier).switchAccount(account);
      if (!mounted) return;
      if (!success) {
        _showSwitchError(ref.read(authProvider).error ?? S.of(context).switchFailed);
        return;
      }

      _refreshWorks();
      SnackBarUtil.showSuccess(context, '已切换到 ${_siteName(account)}');
      Navigator.of(context).pop();
    } catch (_) {
      if (mounted) _showSwitchError(S.of(context).switchFailed);
    } finally {
      if (mounted) setState(() => _switchingAccount = null);
    }
  }

  void _showSwitchError(String error) {
    setState(() => _switchError = error);
    SnackBarUtil.showError(context, error);
  }

  Future<void> _addSite() async {
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const LoginScreen(isAddingAccount: true)),
    );
    if (!mounted || added != true) return;

    _refreshWorks();
    _reloadAccounts();
  }

  Future<void> _manageSites() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const AccountManagementScreen()),
    );
    if (mounted) _reloadAccounts();
  }

  Widget _buildSiteTile(Account account) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final labels = [
      ServerUtils.isOfficialServer(account.host) ? '官方镜像' : '自建站点',
      switch (account.authMode) {
        AccountAuthMode.noAuth => '免登录直连',
        AccountAuthMode.guest => '游客',
        AccountAuthMode.credentials => account.username,
      },
    ];

    return ListTile(
      selected: account.isActive,
      selectedTileColor: colors.primaryContainer,
      selectedColor: colors.onPrimaryContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      leading: Icon(account.isActive ? Icons.check_circle : Icons.dns_outlined),
      title: Text(_siteName(account)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(ServerUtils.normalizeServerBaseUrl(account.host)),
          Wrap(
            spacing: 6,
            children: [
              for (final label in labels)
                Chip(
                  label: Text(label),
                  labelStyle: theme.textTheme.labelSmall,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
            ],
          ),
        ],
      ),
      trailing: _switchingAccount == account
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : null,
      onTap: account.isActive || _switchingAccount != null
          ? null
          : () => _switchAccount(account),
    );
  }

  @override
  Widget build(BuildContext context) {
    final switching = _switchingAccount != null;
    final theme = Theme.of(context);
    return PopScope<void>(
      canPop: !switching,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('切换站点', style: theme.textTheme.titleLarge),
                  ),
                  IconButton(
                    onPressed: switching ? null : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                    tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  ),
                ],
              ),
              Flexible(
                child: FutureBuilder<List<Account>>(
                  future: _accounts,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(
                          heightFactor: 1,
                          child: CircularProgressIndicator(),
                        ),
                      );
                    }
                    if (snapshot.hasError) {
                      return TextButton(
                        onPressed: _reloadAccounts,
                        child: const Text('无法读取已保存的站点，点击重试'),
                      );
                    }

                    final accounts = snapshot.requireData;
                    if (accounts.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 20),
                        child: Text('暂无已保存的站点或账号'),
                      );
                    }
                    return ListView.builder(
                      shrinkWrap: true,
                      itemCount: accounts.length,
                      itemBuilder: (_, index) => _buildSiteTile(accounts[index]),
                    );
                  },
                ),
              ),
              if (_switchError case final error?)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    error,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              const Divider(),
              FilledButton.tonalIcon(
                onPressed: switching ? null : _addSite,
                icon: const Icon(Icons.add),
                label: const Text('添加自建站点 / 登录账号'),
              ),
              TextButton.icon(
                onPressed: switching ? null : _manageSites,
                icon: const Icon(Icons.settings_outlined),
                label: const Text('管理全部站点'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

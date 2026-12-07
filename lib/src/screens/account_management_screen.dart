import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../models/account.dart';
import '../providers/auth_provider.dart';
import '../providers/works_provider.dart';
import '../services/account_database.dart';
import '../utils/server_utils.dart';
import '../utils/snackbar_util.dart';
import '../utils/ui_tokens.dart';
import '../widgets/common_input_dialog.dart';
import '../widgets/confirmation_dialog.dart';
import '../widgets/scrollable_appbar.dart';
import '../widgets/settings_section.dart';
import 'login_screen.dart';

enum _AccountAction { rename, switchSite, delete }

class AccountManagementScreen extends ConsumerStatefulWidget {
  const AccountManagementScreen({super.key});

  @override
  ConsumerState<AccountManagementScreen> createState() =>
      _AccountManagementScreenState();
}

class _AccountManagementScreenState
    extends ConsumerState<AccountManagementScreen> {
  late Future<List<Account>> _accounts;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _accounts = AccountDatabase.instance.getAllAccounts();
  }

  void _reloadAccounts() {
    setState(() => _accounts = AccountDatabase.instance.getAllAccounts());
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

  String _accountName(Account account) => account.authMode == AccountAuthMode.credentials
      ? '${_siteName(account)} · ${account.username}'
      : _siteName(account);

  Future<void> _switchAccount(Account account) async {
    if (account.isActive || _isBusy) return;

    final s = S.of(context);
    final name = _accountName(account);
    final confirmed = await showCommonConfirmationDialog(
      context: context,
      title: s.switchAccountTitle,
      content: Text(s.switchAccountConfirm(name)),
      confirmLabel: s.confirm,
    );
    if (!confirmed || !mounted || _isBusy) return;

    setState(() => _isBusy = true);
    try {
      final success =
          await ref.read(authProvider.notifier).switchAccount(account);
      if (!mounted) return;
      if (!success) {
        SnackBarUtil.showError(context, ref.read(authProvider).error ?? s.switchFailed);
        return;
      }

      _refreshWorks();
      _reloadAccounts();
      SnackBarUtil.showSuccess(context, s.switchedToAccount(name));
    } catch (_) {
      if (mounted) SnackBarUtil.showError(context, s.switchFailed);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _addAccount() async {
    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => const LoginScreen(isAddingAccount: true),
      ),
    );
    if (!mounted || result != true) return;

    _refreshWorks();
    _reloadAccounts();
  }

  Future<void> _editSiteLabel(Account account) async {
    final id = account.id;
    if (id == null || _isBusy) return;

    final label = await showCommonTextInputDialog(
      context,
      title: '编辑站点备注名',
      labelText: '站点备注名',
      initialValue: account.siteLabel ?? '',
      helperText: '留空时显示站点地址',
      confirmLabel: S.of(context).save,
    );
    if (!mounted || label == null || _isBusy) return;

    setState(() => _isBusy = true);
    try {
      await ref.read(authProvider.notifier).updateSiteLabel(id, label);
      if (mounted) _reloadAccounts();
    } catch (_) {
      if (mounted) SnackBarUtil.showError(context, '保存站点备注名失败');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _deleteAccount(Account account) async {
    final id = account.id;
    if (id == null || account.isActive || _isBusy) return;

    final s = S.of(context);
    final confirmed = await showCommonConfirmationDialog(
      context: context,
      title: s.deleteAccount,
      content: Text(s.deleteAccountConfirm(_accountName(account))),
      confirmLabel: s.delete,
      variant: ConfirmationDialogVariant.danger,
    );
    if (!confirmed || !mounted || _isBusy) return;

    setState(() => _isBusy = true);
    try {
      final database = AccountDatabase.instance;
      if ((await database.getActiveAccount())?.id == id) {
        if (mounted) {
          SnackBarUtil.showError(context, s.cannotDeleteActiveAccount);
          _reloadAccounts();
        }
        return;
      }

      await database.deleteAccount(id);
      if (mounted) {
        SnackBarUtil.showSuccess(context, s.accountDeleted);
        _reloadAccounts();
      }
    } catch (error) {
      if (mounted) SnackBarUtil.showError(context, s.deletionFailedWithError('$error'));
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Widget _buildAccountTile(Account account) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final authMode = switch (account.authMode) {
      AccountAuthMode.noAuth => '免鉴权直连',
      AccountAuthMode.guest => '游客模式',
      AccountAuthMode.credentials => '账号密码',
    };
    final labels = [
      ServerUtils.isOfficialServer(account.host) ? '官方镜像' : '自建站点',
      authMode,
      if (account.isActive) s.currentAccount,
    ];

    return SettingsSectionCard(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: ListTile(
        selected: account.isActive,
        leading: CircleAvatar(
          backgroundColor: account.isActive
              ? colorScheme.primaryContainer
              : colorScheme.surfaceContainerHighest,
          child: Icon(
            account.isActive ? Icons.check : Icons.dns_outlined,
            color: account.isActive
                ? colorScheme.onPrimaryContainer
                : colorScheme.onSurfaceVariant,
          ),
        ),
        title: Text(_siteName(account)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(ServerUtils.normalizeServerBaseUrl(account.host)),
            if (account.authMode == AccountAuthMode.credentials)
              Text(account.username),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final label in labels)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      label,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        color: theme.colorScheme.onSecondaryContainer,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
        trailing: PopupMenuButton<_AccountAction>(
          enabled: !_isBusy,
          itemBuilder: (_) => [
            const PopupMenuItem(
              value: _AccountAction.rename,
              child: Text('编辑站点备注名'),
            ),
            if (!account.isActive) ...[
              PopupMenuItem(
                value: _AccountAction.switchSite,
                child: Text(s.switchAction),
              ),
              PopupMenuItem(
                value: _AccountAction.delete,
                child: Text(s.delete),
              ),
            ],
          ],
          onSelected: (action) {
            switch (action) {
              case _AccountAction.rename:
                _editSiteLabel(account);
              case _AccountAction.switchSite:
                _switchAccount(account);
              case _AccountAction.delete:
                _deleteAccount(account);
            }
          },
        ),
        onTap: account.isActive || _isBusy ? null : () => _switchAccount(account),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const ScrollableAppBar(
        title: Text('站点与账号管理', style: UiTextStyles.pageTitle),
      ),
      body: Column(
        children: [
          if (_isBusy) const LinearProgressIndicator(),
          Expanded(
            child: FutureBuilder<List<Account>>(
              future: _accounts,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: TextButton(
                      onPressed: _reloadAccounts,
                      child: const Text('无法读取已保存的站点，点击重试'),
                    ),
                  );
                }

                final accounts = snapshot.requireData;
                if (accounts.isEmpty) {
                  return const Center(child: Text('暂无已保存的站点或账号'));
                }
                return ListView.builder(
                  padding: const EdgeInsets.only(bottom: 88),
                  itemCount: accounts.length,
                  itemBuilder: (_, index) => _buildAccountTile(accounts[index]),
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _isBusy ? null : _addAccount,
        icon: const Icon(Icons.add),
        label: const Text('添加站点或账号'),
      ),
    );
  }
}

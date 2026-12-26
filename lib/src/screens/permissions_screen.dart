import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../l10n/app_localizations.dart';
import '../utils/snackbar_util.dart';
import '../utils/ui_tokens.dart';
import '../widgets/settings_section.dart';

/// 权限管理页面（仅安卓平台）
class PermissionsScreen extends StatefulWidget {
  const PermissionsScreen({super.key});

  @override
  State<PermissionsScreen> createState() => _PermissionsScreenState();
}

class _PermissionsScreenState extends State<PermissionsScreen> {
  static const _floatingChannel = MethodChannel(
    'com.kikoeru.flutter/floating_lyric',
  );

  bool _notificationGranted = false;
  bool _ignoreBatteryOptimizationsGranted = false;
  bool _overlayGranted = false;
  bool _storageGranted = false;
  bool _isCheckingPermissions = true;

  @override
  void initState() {
    super.initState();
    _checkPermissions();
  }

  Future<void> _checkPermissions() async {
    setState(() {
      _isCheckingPermissions = true;
    });

    try {
      // 检查通知权限
      final notificationStatus = await Permission.notification.status;
      _notificationGranted = notificationStatus.isGranted;

      // 检查电池优化豁免权限（后台运行）
      final batteryStatus = await Permission.ignoreBatteryOptimizations.status;
      _ignoreBatteryOptimizationsGranted = batteryStatus.isGranted;

      // 检查桌面悬浮窗权限（悬浮字幕）
      try {
        _overlayGranted =
            await _floatingChannel.invokeMethod<bool>('hasPermission') ?? false;
      } catch (_) {
        final overlayStatus = await Permission.systemAlertWindow.status;
        _overlayGranted = overlayStatus.isGranted;
      }

      // 检查本地存储权限（导入字幕/自定义下载目录）
      final manageStorage = await Permission.manageExternalStorage.status;
      final legacyStorage = await Permission.storage.status;
      final audioAccess = await Permission.audio.status;
      _storageGranted =
          manageStorage.isGranted ||
          legacyStorage.isGranted ||
          audioAccess.isGranted;
    } catch (e) {
      debugPrint('检查权限失败: $e');
    }

    if (mounted) {
      setState(() {
        _isCheckingPermissions = false;
      });
    }
  }

  Future<void> _requestOverlayPermission() async {
    try {
      await _floatingChannel.invokeMethod<bool>('requestPermission');
      if (mounted) {
        SnackBarUtil.showInfo(context, '请在系统设置中开启悬浮窗权限后返回刷新');
      }
    } catch (_) {
      final status = await Permission.systemAlertWindow.request();
      if (mounted && status.isPermanentlyDenied) {
        _showOpenSettingsDialog('悬浮窗权限');
      }
    }
    if (mounted) await _checkPermissions();
  }

  Future<void> _requestStoragePermission() async {
    try {
      var status = await Permission.storage.request();
      if (!status.isGranted) {
        status = await Permission.audio.request();
      }
      if (!status.isGranted) {
        status = await Permission.manageExternalStorage.request();
      }
      if (mounted) {
        if (status.isGranted) {
          SnackBarUtil.showSuccess(context, '存储访问权限已授权');
        } else if (status.isPermanentlyDenied) {
          _showOpenSettingsDialog('本地存储权限');
        } else {
          SnackBarUtil.showWarning(context, '未授予存储访问权限');
        }
        await _checkPermissions();
      }
    } catch (e) {
      if (mounted) {
        SnackBarUtil.showError(context, '请求存储权限失败: $e');
      }
    }
  }

  Future<void> _requestNotificationPermission() async {
    try {
      final status = await Permission.notification.request();

      if (mounted) {
        if (status.isGranted) {
          SnackBarUtil.showSuccess(
              context, S.of(context).notificationPermissionGranted);
          await _checkPermissions();
        } else if (status.isDenied) {
          SnackBarUtil.showWarning(
              context, S.of(context).notificationPermissionDenied);
        } else if (status.isPermanentlyDenied) {
          _showOpenSettingsDialog(S.of(context).notificationPermission);
        }
      }
    } catch (e) {
      if (mounted) {
        SnackBarUtil.showError(
            context, S.of(context).requestNotificationFailed(e.toString()));
      }
    }
  }

  Future<void> _requestIgnoreBatteryOptimizations() async {
    try {
      final status = await Permission.ignoreBatteryOptimizations.request();

      if (mounted) {
        if (status.isGranted) {
          SnackBarUtil.showSuccess(
              context, S.of(context).backgroundPermissionGranted);
          await _checkPermissions();
        } else if (status.isDenied) {
          SnackBarUtil.showWarning(
              context, S.of(context).backgroundPermissionDenied);
        } else if (status.isPermanentlyDenied) {
          _showOpenSettingsDialog(S.of(context).backgroundRunningPermission);
        }
      }
    } catch (e) {
      if (mounted) {
        SnackBarUtil.showError(
            context, S.of(context).requestBackgroundFailed(e.toString()));
      }
    }
  }

  void _showOpenSettingsDialog(String permissionName) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.of(context).permissionRequired(permissionName)),
        content:
            Text(S.of(context).permissionPermanentlyDenied(permissionName)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(S.of(context).cancel),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.of(context).pop();
              await openAppSettings();
              // 用户从设置返回后重新检查权限
              if (mounted) {
                await _checkPermissions();
              }
            },
            child: Text(S.of(context).openSettings),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 非安卓平台显示提示信息
    if (!Platform.isAndroid) {
      return Scaffold(
        appBar: AppBar(
          title: Text(S.of(context).permissionManagement,
              style: UiTextStyles.pageTitle),
        ),
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.info_outline,
                size: 64,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 16),
              Text(
                S.of(context).permissionsAndroidOnly,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(
                S.of(context).permissionsNotNeeded,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(S.of(context).permissionManagement,
            style: UiTextStyles.pageTitle),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _checkPermissions,
            tooltip: S.of(context).refreshPermissionStatus,
          ),
        ],
      ),
      body: _isCheckingPermissions
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // 权限说明
                SettingsInfoCard(
                  icon: Icons.lightbulb_outline,
                  title: S.of(context).permissionExplanation,
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  iconColor: Theme.of(context).colorScheme.onSurfaceVariant,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildPermissionExplanation(
                        context,
                        S.of(context).notificationPermission,
                        S.of(context).notificationPermissionDesc,
                      ),
                      const SizedBox(height: 8),
                      _buildPermissionExplanation(
                        context,
                        S.of(context).backgroundRunningPermission,
                        S.of(context).backgroundRunningPermissionDesc,
                      ),
                      const SizedBox(height: 8),
                      _buildPermissionExplanation(
                        context,
                        '悬浮窗权限',
                        '用于在其他应用上层显示桌面悬浮字幕。',
                      ),
                      const SizedBox(height: 8),
                      _buildPermissionExplanation(
                        context,
                        '本地存储权限',
                        '用于自定义下载目录、读取本地音频与批量导入外部字幕。',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // 通知权限
                SettingsSectionCard(
                  child: SettingsListTile(
                    icon: Icons.notifications_outlined,
                    iconColor: _notificationGranted
                        ? Colors.green
                        : Theme.of(context).colorScheme.primary,
                    iconSize: 32,
                    title: S.of(context).notificationPermission,
                    subtitle: _notificationGranted
                        ? S.of(context).notificationGrantedStatus
                        : S.of(context).notificationDeniedStatus,
                    trailing: _notificationGranted
                        ? const Icon(Icons.check_circle, color: Colors.green)
                        : FilledButton(
                            onPressed: _requestNotificationPermission,
                            child: Text(S.of(context).requestPermission),
                          ),
                  ),
                ),
                const SizedBox(height: 8),

                // 后台运行权限
                SettingsSectionCard(
                  child: SettingsListTile(
                    icon: Icons.battery_charging_full,
                    iconColor: _ignoreBatteryOptimizationsGranted
                        ? Colors.green
                        : Theme.of(context).colorScheme.primary,
                    iconSize: 32,
                    title: S.of(context).backgroundRunningPermission,
                    subtitle: _ignoreBatteryOptimizationsGranted
                        ? S.of(context).backgroundGrantedStatus
                        : S.of(context).notificationDeniedStatus,
                    trailing: _ignoreBatteryOptimizationsGranted
                        ? const Icon(Icons.check_circle, color: Colors.green)
                        : FilledButton(
                            onPressed: _requestIgnoreBatteryOptimizations,
                            child: Text(S.of(context).requestPermission),
                          ),
                  ),
                ),
                const SizedBox(height: 8),

                // 悬浮窗权限（桌面悬浮字幕）
                SettingsSectionCard(
                  child: SettingsListTile(
                    icon: Icons.picture_in_picture_alt_outlined,
                    iconColor: _overlayGranted
                        ? Colors.green
                        : Theme.of(context).colorScheme.primary,
                    iconSize: 32,
                    title: '悬浮窗权限',
                    subtitle: _overlayGranted
                        ? '已授权 - 可在其他应用上方显示桌面悬浮字幕'
                        : '未授权 - 开启桌面悬浮字幕时需要此权限',
                    trailing: _overlayGranted
                        ? const Icon(Icons.check_circle, color: Colors.green)
                        : FilledButton(
                            onPressed: _requestOverlayPermission,
                            child: Text(S.of(context).requestPermission),
                          ),
                  ),
                ),
                const SizedBox(height: 8),

                // 本地存储权限
                SettingsSectionCard(
                  child: SettingsListTile(
                    icon: Icons.folder_open_outlined,
                    iconColor: _storageGranted
                        ? Colors.green
                        : Theme.of(context).colorScheme.primary,
                    iconSize: 32,
                    title: '本地存储权限',
                    subtitle: _storageGranted
                        ? '已授权 - 可访问本地下载路径与外部字幕文件'
                        : '未授权 - 用于自定义下载路径与读取外部音频/字幕',
                    trailing: _storageGranted
                        ? const Icon(Icons.check_circle, color: Colors.green)
                        : FilledButton(
                            onPressed: _requestStoragePermission,
                            child: Text(S.of(context).requestPermission),
                          ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildPermissionExplanation(
    BuildContext context,
    String title,
    String description,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.check_circle_outline,
          size: 16,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
              Text(
                description,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

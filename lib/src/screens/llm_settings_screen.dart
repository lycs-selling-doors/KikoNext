import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../l10n/app_localizations.dart';
import '../models/llm_api_protocol.dart';
import '../providers/settings_provider.dart';
import '../services/llm_translator.dart';
import '../services/translation_service.dart';
import '../utils/kiko_next_palette.dart';
import '../widgets/settings_section.dart';
import '../widgets/studio_menu.dart';

class LLMSettingsScreen extends ConsumerStatefulWidget {
  const LLMSettingsScreen({super.key});

  @override
  ConsumerState<LLMSettingsScreen> createState() => _LLMSettingsScreenState();
}

class _LLMSettingsScreenState extends ConsumerState<LLMSettingsScreen> {
  bool _showKey = false;
  bool get _validEndpoint =>
      isAllowedLlmEndpoint(Uri.tryParse(_apiUrlController.text.trim()));
  late TextEditingController _apiUrlController;
  late TextEditingController _apiKeyController;
  late TextEditingController _modelController;
  late TextEditingController _promptController;
  late LLMSettingsNotifier _settingsNotifier;
  late LLMApiProtocol _apiProtocol;
  late double _concurrency;
  late LLMThinkingEffort _thinkingEffort;
  bool _fetchingModels = false;
  Timer? _saveTimer;
  Future<void>? _saveFuture;
  LLMSettings? _pendingSettings;
  bool _syncingSettings = false;
  bool _hasLocalChanges = false;
  final Set<String> _dirtyFields = <String>{};

  static const _apiUrlField = 'apiUrl';
  static const _apiKeyField = 'apiKey';
  static const _modelField = 'model';
  static const _promptField = 'prompt';
  static const _protocolField = 'protocol';
  static const _thinkingEffortField = 'thinkingEffort';
  static const _concurrencyField = 'concurrency';

  @override
  void initState() {
    super.initState();
    final settings = ref.read(llmSettingsProvider);
    _apiUrlController = TextEditingController(text: settings.apiUrl);
    _apiKeyController = TextEditingController(text: settings.apiKey);
    _modelController = TextEditingController(text: settings.model);
    _promptController = TextEditingController(text: settings.prompt);
    _settingsNotifier = ref.read(llmSettingsProvider.notifier);
    _apiProtocol = settings.apiProtocol;
    _thinkingEffort = settings.thinkingEffort;
    _concurrency = settings.concurrency.toDouble();

    _apiUrlController.addListener(() => _handleTextChanged(_apiUrlField));
    _apiKeyController.addListener(() => _handleTextChanged(_apiKeyField));
    _modelController.addListener(() => _handleTextChanged(_modelField));
    _promptController.addListener(() => _handleTextChanged(_promptField));

    ref.listenManual<LLMSettings>(llmSettingsProvider, (previous, next) {
      if (!mounted) return;
      if (_hasLocalChanges) {
        if (_saveFuture == null) setState(() => _applySettings(next));
        if (_settingsNotifier.isLoaded && _saveFuture == null) {
          _scheduleSave();
        }
        return;
      }
      setState(() => _applySettings(next));
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_promptController.text.isEmpty) {
      _fillDefaultPrompt();
    }
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    if (_hasLocalChanges) {
      _queueSettingsForSave();
    }
    _apiUrlController.dispose();
    _apiKeyController.dispose();
    _modelController.dispose();
    _promptController.dispose();
    super.dispose();
  }

  void _applySettings(LLMSettings settings) {
    _syncingSettings = true;
    if (!_dirtyFields.contains(_apiUrlField)) {
      _apiUrlController.text = settings.apiUrl;
    }
    if (!_dirtyFields.contains(_apiKeyField)) {
      _apiKeyController.text = settings.apiKey;
    }
    if (!_dirtyFields.contains(_modelField)) {
      _modelController.text = settings.model;
    }
    if (!_dirtyFields.contains(_promptField) && settings.prompt.isNotEmpty) {
      _promptController.text = settings.prompt;
    }
    if (!_dirtyFields.contains(_protocolField)) {
      _apiProtocol = settings.apiProtocol;
    }
    if (!_dirtyFields.contains(_thinkingEffortField)) {
      _thinkingEffort = settings.thinkingEffort;
    }
    if (!_dirtyFields.contains(_concurrencyField)) {
      _concurrency = settings.concurrency.toDouble();
    }
    _syncingSettings = false;
  }

  void _handleTextChanged(String field) {
    if (_syncingSettings) return;
    _dirtyFields.add(field);
    if (field != _promptField && mounted) setState(() {});
    _scheduleSave();
  }

  void _scheduleSave() {
    _hasLocalChanges = true;
    if (!_settingsNotifier.isLoaded) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(
      const Duration(milliseconds: 450),
      _queueSettingsForSave,
    );
  }

  LLMSettings _buildSettings() {
    final prompt = _promptController.text.trim();
    return LLMSettings(
      apiUrl: _apiUrlController.text.trim(),
      apiProtocol: _apiProtocol,
      apiKey: _apiKeyController.text.trim(),
      model: _modelController.text.trim(),
      prompt: TranslationService.isGeneratedDefaultLLMPrompt(prompt)
          ? ''
          : prompt,
      concurrency: _concurrency.toInt(),
      thinkingEffort: _thinkingEffort,
    );
  }

  void _queueSettingsForSave() {
    _saveTimer?.cancel();
    if (!_validEndpoint) return;
    _pendingSettings = _buildSettings();
    _saveFuture ??= Future<void>.microtask(_drainSaveQueue);
  }

  Future<void> _drainSaveQueue() async {
    while (_pendingSettings != null) {
      final settings = _pendingSettings!;
      _pendingSettings = null;
      await _settingsNotifier.updateSettings(settings);
    }
    _saveFuture = null;
    if (_saveTimer?.isActive != true) {
      _hasLocalChanges = false;
      _dirtyFields.clear();
    }
  }

  Future<void> _fillDefaultPrompt() async {
    final prompt = await TranslationService()
        .getDefaultLLMPromptForCurrentLocale();
    if (!mounted || _promptController.text.isNotEmpty) return;
    _syncingSettings = true;
    _promptController.text = prompt;
    _syncingSettings = false;
  }

  Future<void> _restoreDefaultPrompt() async {
    final prompt = await TranslationService()
        .getDefaultLLMPromptForCurrentLocale();
    if (!mounted) return;
    _promptController.text = prompt;
  }

  Future<void> _fetchModels() async {
    if (_fetchingModels || !_validEndpoint) return;
    setState(() => _fetchingModels = true);
    List<String> models;
    try {
      models = await LLMTranslator().fetchAvailableModels(
        protocol: _apiProtocol,
        baseUrl: _apiUrlController.text.trim(),
        apiKey: _apiKeyController.text.trim(),
      );
      if (models.isEmpty) throw StateError('Empty model list');
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('未能拉取模型，请检查 API 地址、密钥和模型列表权限。')),
        );
      }
      return;
    } finally {
      if (mounted) setState(() => _fetchingModels = false);
    }
    if (!mounted) return;
    var query = '';
    final selected = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final filtered = models
              .where((model) => model.toLowerCase().contains(query))
              .toList();
          return AlertDialog(
            title: const Text('选择模型'),
            content: SizedBox(
              width: 440,
              height: 340,
              child: Column(
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      labelText: '搜索模型 ID',
                    ),
                    onChanged: (value) => setDialogState(
                      () => query = value.trim().toLowerCase(),
                    ),
                  ),
                  Expanded(
                    child: filtered.isEmpty
                        ? const Center(child: Text('没有匹配的模型'))
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (context, index) => ListTile(
                              title: Text(filtered[index]),
                              onTap: () =>
                                  Navigator.pop(context, filtered[index]),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (mounted && selected != null) _modelController.text = selected;
  }

  String _protocolLabel(BuildContext context, LLMApiProtocol protocol) {
    switch (protocol) {
      case LLMApiProtocol.chatCompletions:
        return S.of(context).chatCompletionsProtocol;
      case LLMApiProtocol.responses:
        return S.of(context).responsesProtocol;
      case LLMApiProtocol.anthropic:
        return S.of(context).anthropicProtocol;
    }
  }

  @override
  Widget build(BuildContext context) {
    return SettingsSubpageScaffold(
      title: S.of(context).llmTranslationSettings,
      body: Form(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SettingsSectionCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '翻译服务',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${Uri.tryParse(_apiUrlController.text)?.host ?? ""}  ·  ${_modelController.text}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (_apiKeyController.text.trim().isEmpty) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: context.kikoPalette.orange.withValues(
                            alpha: 0.12,
                          ),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: context.kikoPalette.orange.withValues(
                              alpha: 0.35,
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              size: 18,
                              color: context.kikoPalette.orange,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '尚未配置 API Key，随听随译、字幕精校与 AI 剧情章节需要有效密钥。',
                                style: TextStyle(
                                  color: context.kikoPalette.text,
                                  fontSize: 12,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      TextButton.icon(
                        icon: const Icon(Icons.bolt),
                        label: const Text('使用 DeepSeek 快速配置'),
                        onPressed: () {
                          if (_apiKeyController.text.isNotEmpty) return;
                          setState(() {
                            _apiProtocol = LLMApiProtocol.chatCompletions;
                            _dirtyFields.add(_protocolField);
                            _apiUrlController.text = 'https://api.deepseek.com';
                            _modelController.text = 'deepseek-flash';
                          });
                        },
                      ),
                    ],
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _apiKeyController,
                      autovalidateMode: AutovalidateMode.onUserInteraction,
                      enableSuggestions: false,
                      autocorrect: false,
                      obscureText: !_showKey,
                      decoration: InputDecoration(
                        labelText: 'API Key',
                        hintText: 'sk-...',
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          tooltip: _showKey ? '隐藏密钥' : '显示密钥',
                          icon: Icon(
                            _showKey ? Icons.visibility_off : Icons.visibility,
                          ),
                          onPressed: () => setState(() => _showKey = !_showKey),
                        ),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return S.of(context).pleaseEnterApiKey;
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: const Text('高级设置'),
                      subtitle: const Text('服务地址、协议、模型与并发'),
                      children: [
                        TextFormField(
                          controller: _apiUrlController,
                          autovalidateMode: AutovalidateMode.onUserInteraction,
                          decoration: InputDecoration(
                            labelText: S.of(context).apiBaseUrl,
                            hintText: _apiProtocol == LLMApiProtocol.anthropic
                                ? 'https://api.anthropic.com/v1'
                                : 'https://api.openai.com/v1',
                            helperText: Uri.tryParse(_apiUrlController.text.trim())?.scheme == 'http'
                                ? 'HTTP 会明文传输密钥，仅限可信本机或内网。'
                                : S.of(context).openaiCompatibleEndpoint,
                            border: const OutlineInputBorder(),
                          ),
                          validator: (value) {
                            if (value == null || value.isEmpty) {
                              return S.of(context).pleaseEnterApiUrl;
                            }
                            final uri = Uri.tryParse(value.trim());
                            if (!isAllowedLlmEndpoint(uri)) {
                              if (uri?.scheme == 'http') {
                                return '公网地址请使用 HTTPS，当前设置未保存';
                              }
                              return S.of(context).pleaseEnterValidUrl;
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 16),
                        StudioSelectField<LLMApiProtocol>(
                          label: S.of(context).apiProtocol,
                          sheetSubtitle: '选择与当前大模型服务匹配的接口协议',
                          value: _apiProtocol,
                          options: [
                            for (final protocol in LLMApiProtocol.values)
                              StudioOptionItem(
                                value: protocol,
                                title: _protocolLabel(context, protocol),
                                icon: Icons.api_rounded,
                              ),
                          ],
                          onChanged: (protocol) {
                            if (protocol == _apiProtocol) return;
                            setState(() => _apiProtocol = protocol);
                            _dirtyFields.add(_protocolField);
                            _scheduleSave();
                          },
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _modelController,
                                autovalidateMode:
                                    AutovalidateMode.onUserInteraction,
                                decoration: InputDecoration(
                                  labelText: S.of(context).modelName,
                                  hintText: 'gpt-3.5-turbo',
                                  border: const OutlineInputBorder(),
                                ),
                                validator: (value) {
                                  if (value == null || value.isEmpty) {
                                    return S.of(context).pleaseEnterModelName;
                                  }
                                  return null;
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: _fetchingModels ? null : _fetchModels,
                              child: _fetchingModels
                                  ? const SizedBox.square(
                                      dimension: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Text('拉取模型'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        StudioSelectField<LLMThinkingEffort>(
                          label: '思考强度',
                          sheetSubtitle: '控制推理模型的思考深度与响应耗时',
                          value: _thinkingEffort,
                          options: [
                            for (final effort in LLMThinkingEffort.values)
                              StudioOptionItem(
                                value: effort,
                                title: effort.label,
                                icon: Icons.psychology_outlined,
                              ),
                          ],
                          onChanged: (effort) {
                            if (effort == _thinkingEffort) return;
                            setState(() => _thinkingEffort = effort);
                            _dirtyFields.add(_thinkingEffortField);
                            _scheduleSave();
                          },
                        ),
                        const SizedBox(height: 16),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  S.of(context).concurrencyCount,
                                  style: const TextStyle(fontSize: 16),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '${_concurrency.toInt()}',
                                  style: TextStyle(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.primary,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              S.of(context).concurrencyDescription,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.grey,
                              ),
                            ),
                            Slider(
                              value: _concurrency,
                              min: 1,
                              max: 10,
                              divisions: 9,
                              label: '${_concurrency.toInt()}',
                              onChanged: (value) {
                                setState(() {
                                  _concurrency = value;
                                });
                                _dirtyFields.add(_concurrencyField);
                                _scheduleSave();
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            ExpansionTile(
              title: const Text('自定义翻译提示词'),
              children: [
                SettingsSectionCard(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          S.of(context).promptSection,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          S.of(context).promptDescription,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.grey,
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _promptController,
                          autovalidateMode: AutovalidateMode.onUserInteraction,
                          maxLines: 5,
                          decoration: InputDecoration(
                            border: const OutlineInputBorder(),
                            hintText: S.of(context).enterSystemPrompt,
                          ),
                          validator: (value) {
                            if (value == null || value.isEmpty) {
                              return S.of(context).pleaseEnterPrompt;
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 8),
                        TextButton.icon(
                          onPressed: _restoreDefaultPrompt,
                          icon: const Icon(Icons.restore),
                          label: Text(S.of(context).restoreDefaultPrompt),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

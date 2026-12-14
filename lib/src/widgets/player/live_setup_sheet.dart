import 'dart:io';
import 'package:file_picker/file_picker.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../../services/script_reference.dart';
import '../../services/deepseek_live.dart';
import '../../utils/encoding_utils.dart';
import '../../utils/kiko_next_palette.dart';

typedef LiveSetup = ({
  String key,
  ScriptReference? script,
  int batch,
  int preload,
  LiveEffort effort,
});

class LiveSetupSheet extends StatefulWidget {
  const LiveSetupSheet({
    super.key,
    required this.savedKey,
    this.serviceHost,
    required this.model,
    this.initialEffort = LiveEffort.none,
  });
  final String? savedKey, serviceHost;
  final String model;
  final LiveEffort initialEffort;

  @override
  State<LiveSetupSheet> createState() => _LiveSetupSheetState();
}

class _LiveSetupSheetState extends State<LiveSetupSheet> {
  late LiveEffort _effort = widget.initialEffort;
  final _key = TextEditingController();
  final _script = TextEditingController();
  late bool _translate = widget.savedKey != null;
  bool _loading = false;
  String? _error;
  int _batch = 6, _preload = 30;

  @override
  void dispose() {
    _key.dispose();
    _script.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final files = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        withData: true,
        allowedExtensions: ['txt', 'srt', 'vtt', 'lrc'],
      );
      if (files == null || !mounted) return;
      final file = files.files.single;
      if (file.size > 512 * 1024) {
        throw const FormatException();
      }
      final bytes = file.bytes ?? await File(file.path!).readAsBytes();
      final text = EncodingUtils.decodeBytes(bytes, preferJapanese: true).$1;
      if (text.length > 100000) throw const FormatException();
      if (mounted) setState(() => _script.text = text);
    } catch (_) {
      if (mounted) setState(() => _error = '请使用 10 万字以内的文本，也可以直接粘贴节选。');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _start() {
    final key = _translate ? widget.savedKey ?? _key.text.trim() : '';
    if (_translate && key.isEmpty) {
      setState(() => _error = '请输入 DeepSeek 密钥，或关闭翻译只用本地听写。');
      return;
    }
    ScriptReference? script;
    if (_translate && _script.text.trim().isNotEmpty) {
      script = ScriptReference(_script.text);
      if (script.length == 0) {
        setState(() => _error = '没有找到可匹配的台词，请按句分行。');
        return;
      }
    }
    Navigator.pop<LiveSetup>(context, (
      key: key,
      script: script,
      batch: _batch,
      preload: _preload,
      effort: _effort,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          22,
          12,
          22,
          18 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '生成字幕',
                    style: TextStyle(
                      color: p.text,
                      fontSize: 23,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Icon(Icons.bookmark_added_outlined, size: 16, color: p.muted),
                const SizedBox(width: 4),
                Text('自动保存', style: TextStyle(color: p.muted, fontSize: 12)),
              ],
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: p.surface2,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  for (final bilingual in [false, true])
                    Expanded(
                      child: Semantics(
                        selected: _translate == bilingual,
                        button: true,
                        child: GestureDetector(
                          onTap: () => setState(() {
                            _translate = bilingual;
                            _error = null;
                          }),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            alignment: Alignment.center,
                            constraints: const BoxConstraints(minHeight: 48),
                            decoration: BoxDecoration(
                              color: _translate == bilingual
                                  ? p.surface
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              bilingual ? '日中双语' : '日语原文',
                              style: TextStyle(
                                color: _translate == bilingual
                                    ? p.accent
                                    : p.muted,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            if (_translate) ...[
              if (widget.savedKey == null)
                TextField(
                  controller: _key,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'DeepSeek API 密钥',
                    helperText: '仅本次使用。长期使用可在大模型设置中保存。',
                  ),
                ),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                leading: Icon(Icons.menu_book_outlined, color: p.accent),
                title: const Text('参考台本'),
                subtitle: Text(
                  _script.text.trim().isEmpty
                      ? '选填 · 导入特典或粘贴台词'
                      : '已附加 · 仅本曲有效',
                ),
                children: [
                  TextField(
                    controller: _script,
                    maxLines: 4,
                    maxLength: 100000,
                    onChanged: (_) => setState(() => _error = null),
                    decoration: const InputDecoration(
                      hintText: '在这里粘贴日文台本，建议每句一行',
                    ),
                  ),
                  Row(
                    children: [
                      TextButton.icon(
                        onPressed: _loading ? null : _pick,
                        icon: const Icon(Icons.upload_file),
                        label: const Text('选择文本文件'),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => setState(() {
                          _script.clear();
                          _error = null;
                        }),
                        child: const Text('清空'),
                      ),
                    ],
                  ),
                ],
              ),
            ],
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('更多设置'),
              leading: Icon(Icons.tune_rounded, color: p.muted),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    widget.model,
                    style: TextStyle(color: p.muted, fontSize: 13),
                  ),
                ),
                if (_translate) ...[
                  Row(
                    children: [
                      const Expanded(child: Text('思考强度')),
                      DropdownButton<LiveEffort>(
                        value: _effort,
                        items: [
                          for (final e in LiveEffort.values)
                            DropdownMenuItem(value: e, child: Text(e.label)),
                        ],
                        onChanged: (e) {
                          if (e != null) setState(() => _effort = e);
                        },
                      ),
                    ],
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '强度越高，等待时间和费用可能越多。',
                      style: TextStyle(color: p.muted, fontSize: 12),
                    ),
                  ),
                ],
                _choice('预载上限（秒）', _preload, [
                  10,
                  20,
                  30,
                ], (v) => setState(() => _preload = v)),
                if (_translate)
                  _choice('每批最多句数', _batch, [
                    2,
                    4,
                    6,
                    8,
                  ], (v) => setState(() => _batch = v)),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              _translate
                  ? '仅将听写文本、相邻上文和匹配到的台本片段发给 ${widget.serviceHost ?? "DeepSeek"}，按用量计费。音频留在本机。'
                  : '在手机上听写，字幕保留在这首音轨下。',
              style: TextStyle(fontSize: 13, height: 1.5, color: p.muted),
            ),
            if (_error != null) Text(_error!, style: TextStyle(color: p.red)),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: _loading ? null : _start,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
              ),
              child: Text(_translate ? '开始随译' : '开始听写'),
            ),
            Text(
              '从当前进度开始，最多等待 $_preload 秒。',
              textAlign: TextAlign.center,
              style: TextStyle(color: p.dim, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget _choice(
    String label,
    int current,
    List<int> values,
    ValueChanged<int> change,
  ) => Row(
    children: [
      Expanded(child: Text(label)),
      DropdownButton<int>(
        value: current,
        items: [
          for (final v in values) DropdownMenuItem(value: v, child: Text('$v')),
        ],
        onChanged: (v) {
          if (v != null) change(v);
        },
      ),
    ],
  );
}

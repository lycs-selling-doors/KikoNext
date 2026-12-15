// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../../services/deepseek_live.dart';
import '../../services/script_attachment.dart';
import '../../utils/kiko_next_palette.dart';
import '../script_picker_section.dart';

typedef LiveSetup = ({
  String key,
  ScriptAttachment? script,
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
    this.workId,
    this.localDirectory,
    this.fileTree,
  });
  final String? savedKey, serviceHost;
  final String model;
  final LiveEffort initialEffort;
  final int? workId;
  final String? localDirectory;
  final List<dynamic>? fileTree;

  @override
  State<LiveSetupSheet> createState() => _LiveSetupSheetState();
}

class _LiveSetupSheetState extends State<LiveSetupSheet> {
  late LiveEffort _effort = widget.initialEffort;
  final _key = TextEditingController();
  ScriptAttachment? _script;
  late bool _translate = widget.savedKey != null;
  String? _error;
  int _batch = 6, _preload = 30;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  void _start() {
    final key = _translate ? widget.savedKey ?? _key.text.trim() : '';
    if (_translate && key.isEmpty) {
      setState(() => _error = '请输入 DeepSeek 密钥，或关闭翻译只用本地听写。');
      return;
    }
    Navigator.pop<LiveSetup>(context, (
      key: key,
      script: _translate ? _script : null,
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
              ScriptPickerSection(
                workId: widget.workId,
                localDirectory: widget.localDirectory,
                fileTree: widget.fileTree,
                onChanged: (script) => setState(() {
                  _script = script;
                  _error = null;
                }),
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
                  ? '仅将听写文本、相邻上文与所选台本发给 ${widget.serviceHost ?? "DeepSeek"}，按用量计费。音频留在本机。'
                  : '在手机上听写，字幕保留在这首音轨下。',
              style: TextStyle(fontSize: 13, height: 1.5, color: p.muted),
            ),
            if (_error != null) Text(_error!, style: TextStyle(color: p.red)),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: _start,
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

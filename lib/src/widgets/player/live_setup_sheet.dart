// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../../services/deepseek_live.dart';
import '../../services/script_attachment.dart';
import '../../utils/kiko_next_palette.dart';
import '../compact_ai_controls.dart';
import '../script_picker_section.dart';

typedef LiveSetup = ({
  String key,
  bool useLocalPlamo,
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
    this.localPlamoReady = false,
    this.localPlamoModelName,
    this.localPlamoGlossaryCount = 0,
    this.localPlamoGlossaryEnabled = true,
    this.onOpenLocalPlamo,
  });
  final String? savedKey, serviceHost;
  final String model;
  final LiveEffort initialEffort;
  final int? workId;
  final String? localDirectory;
  final List<dynamic>? fileTree;
  final bool localPlamoReady;
  final String? localPlamoModelName;
  final int localPlamoGlossaryCount;
  final bool localPlamoGlossaryEnabled;
  final VoidCallback? onOpenLocalPlamo;

  @override
  State<LiveSetupSheet> createState() => _LiveSetupSheetState();
}

class _LiveSetupSheetState extends State<LiveSetupSheet> {
  late LiveEffort _effort = widget.initialEffort;
  final _key = TextEditingController();
  ScriptAttachment? _script;
  late bool _translate = widget.localPlamoReady || widget.savedKey != null;
  late bool _useLocalPlamo = widget.localPlamoReady;
  String? _error;
  int _batch = 6, _preload = 30;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  void _start() {
    if (_translate && _useLocalPlamo) {
      if (!widget.localPlamoReady) {
        setState(() => _error = '请先导入本地 PLaMo 3 模型，或改用云端 DeepSeek 翻译。');
        return;
      }
      Navigator.pop<LiveSetup>(context, (
        key: '',
        useLocalPlamo: true,
        script: null,
        batch: _batch,
        preload: _preload,
        effort: _effort,
      ));
      return;
    }
    final key = _translate ? widget.savedKey ?? _key.text.trim() : '';
    if (_translate && key.isEmpty) {
      setState(() => _error = '请输入 DeepSeek 密钥，或关闭翻译只用本地听写。');
      return;
    }
    Navigator.pop<LiveSetup>(context, (
      key: key,
      useLocalPlamo: false,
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
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: p.surface2,
                borderRadius: BorderRadius.circular(14),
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
                            constraints: const BoxConstraints(minHeight: 42),
                            decoration: BoxDecoration(
                              color: _translate == bilingual
                                  ? p.surface
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              bilingual ? '日中双语' : '日语',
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
            const SizedBox(height: 12),
            if (_translate) ...[
              CompactSegmentRow<bool>(
                values: const [true, false],
                selected: _useLocalPlamo,
                labelOf: (local) => local
                    ? (widget.localPlamoReady
                          ? '本地 PLaMo 3（离线）'
                          : '本地 PLaMo 3（未就绪）')
                    : '云端 ${widget.serviceHost ?? "DeepSeek"}',
                onChanged: (local) => setState(() {
                  _useLocalPlamo = local;
                  _error = null;
                }),
              ),
              const SizedBox(height: 10),
              if (_useLocalPlamo) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: p.surface2,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: p.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.localPlamoModelName ?? 'PLaMo 3 ASMR V2',
                        style: TextStyle(
                          color: p.text,
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        widget.localPlamoReady
                            ? '端侧离线日→中翻译 · 上句语境${widget.localPlamoGlossaryEnabled && widget.localPlamoGlossaryCount > 0 ? " · 术语库 ${widget.localPlamoGlossaryCount} 条已开启" : ""}'
                            : '尚未导入本地 PLaMo 3 GGUF 权重。导入 0.8B 或 2B V2 后即可免密钥离线双语随译。',
                        style: TextStyle(
                          color: p.muted,
                          fontSize: 12,
                          height: 1.45,
                        ),
                      ),
                      if (widget.onOpenLocalPlamo != null) ...[
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: widget.onOpenLocalPlamo,
                          icon: const Icon(Icons.tune_rounded, size: 16),
                          label: Text(
                            widget.localPlamoReady ? '管理模型与术语库' : '去导入 PLaMo 3 模型',
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ] else ...[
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
            ],
            ExpansionTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              tilePadding: EdgeInsets.zero,
              shape: const Border(),
              collapsedShape: const Border(),
              title: const Text('更多设置', style: TextStyle(fontSize: 13.5)),
              leading: Icon(Icons.tune_rounded, size: 19, color: p.muted),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    widget.model,
                    style: TextStyle(color: p.muted, fontSize: 12.5),
                  ),
                ),
                if (_translate && !_useLocalPlamo) ...[
                  const SizedBox(height: 8),
                  LiveEffortSlider(
                    value: _effort,
                    onChanged: (e) => setState(() => _effort = e),
                  ),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '强度越高，等待时间和费用可能越多。',
                      style: TextStyle(color: p.muted, fontSize: 11.5),
                    ),
                  ),
                ],
                _choice('预载上限（秒）', _preload, [
                  10,
                  20,
                  30,
                ], (v) => setState(() => _preload = v)),
                if (_translate && !_useLocalPlamo)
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
                  ? (_useLocalPlamo
                        ? '听写与翻译全程在手机本地离线运行，不上传任何音频或台词，免费且保护隐私。'
                        : '仅将听写文本、相邻上文与所选台本发给 ${widget.serviceHost ?? "DeepSeek"}，按用量计费。音频留在本机。')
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
              child: Text(
                _translate
                    ? (_useLocalPlamo ? '开始本地随译' : '开始随译')
                    : '开始听写',
              ),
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

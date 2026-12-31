import 'dart:io';

import 'package:file_picker/file_picker.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../services/script_attachment.dart';
import '../services/work_script_collector.dart';
import '../utils/kiko_next_palette.dart';

class ScriptPickerSection extends ConsumerStatefulWidget {
  const ScriptPickerSection({
    super.key,
    required this.onChanged,
    this.workId,
    this.localDirectory,
    this.fileTree,
    this.enabled = true,
    this.emptySubtitle = '选填 · 上传原文件、选作品内文件或粘贴台词',
  });

  final ValueChanged<ScriptAttachment?> onChanged;
  final int? workId;
  final String? localDirectory;
  final List<dynamic>? fileTree;
  final bool enabled;
  final String emptySubtitle;

  @override
  ConsumerState<ScriptPickerSection> createState() =>
      _ScriptPickerSectionState();
}

class _ScriptPickerSectionState extends ConsumerState<ScriptPickerSection> {
  final _textController = TextEditingController();
  ScriptAttachment? _fileAttachment;
  bool _loading = false;
  String? _error;

  bool get _canPickFromWork =>
      (widget.workId != null && widget.workId! > 0) ||
      (widget.localDirectory != null && widget.localDirectory!.trim().isNotEmpty);

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  void _setFileAttachment(ScriptAttachment attachment) {
    setState(() {
      _fileAttachment = attachment;
      _error = null;
      _textController.clear();
    });
    widget.onChanged(attachment);
  }

  void _clear() {
    setState(() {
      _fileAttachment = null;
      _error = null;
      _textController.clear();
    });
    widget.onChanged(null);
  }

  Future<void> _pickLocalFile() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: true,
      );
      if (result == null || !mounted) return;
      final file = result.files.single;
      if (file.size > ScriptAttachment.maxFileBytes) {
        throw const FormatException('台本原文件不能超过 10 MB');
      }
      final bytes = file.bytes ?? await File(file.path!).readAsBytes();
      final attachment = ScriptAttachment.fromBytes(
        fileName: file.name,
        bytes: bytes,
      );
      if (!mounted) return;
      _setFileAttachment(attachment);
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = '无法读取所选文件，请检查文件权限或大小（10 MB 以内）');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickWorkFile() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final auth = ref.read(authProvider);
      final api = ref.read(kikoeruApiServiceProvider);
      final candidates = await WorkScriptCollector.collect(
        workId: widget.workId,
        localDirectory: widget.localDirectory,
        fileTree: widget.fileTree,
        auth: auth,
        api: api,
      );
      if (!mounted) return;
      if (candidates.isEmpty) {
        setState(() => _error = '当前作品中没有找到可用的文本、字幕或文档文件');
        return;
      }

      final chosen = await showModalBottomSheet<WorkScriptFile>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: context.kikoPalette.surface,
        builder: (sheetCtx) => _WorkScriptFilePickerSheet(files: candidates),
      );
      if (chosen == null || !mounted) return;

      final attachment = await WorkScriptCollector.loadAttachment(
        chosen,
        auth: auth,
      );
      if (!mounted) return;
      _setFileAttachment(attachment);
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '读取作品内文件失败：$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    final hasPasted = _textController.text.trim().isNotEmpty;
    final hasAny = _fileAttachment != null || hasPasted;

    final subtitle = _fileAttachment != null
        ? '已附加原文件：${_fileAttachment!.fileName}'
        : hasPasted
        ? '已附加文本（${_textController.text.trim().length} 字）· 完整发送'
        : widget.emptySubtitle;

    return ExpansionTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      tilePadding: EdgeInsets.zero,
      shape: const Border(),
      collapsedShape: const Border(),
      leading: Icon(Icons.menu_book_outlined, size: 19, color: p.accent),
      title: const Text('参考台本', style: TextStyle(fontSize: 13.5)),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11.5, color: p.muted),
      ),
      children: [
        if (_fileAttachment != null) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: p.surface2,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      _fileAttachment!.isBinaryFile
                          ? Icons.description_outlined
                          : Icons.article_outlined,
                      size: 18,
                      color: p.accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _fileAttachment!.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.text,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: p.accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${_fileAttachment!.extensionLabel} · ${_formatSize(_fileAttachment!.sizeBytes)}',
                        style: TextStyle(color: p.accent, fontSize: 11),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: '移除原文件',
                      onPressed: widget.enabled && !_loading ? _clear : null,
                      icon: const Icon(Icons.close, size: 18),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  _fileAttachment!.isBinaryFile
                      ? '将直接随翻译请求上传原文件以提高兼容性'
                      : '已载入完整原文（${_fileAttachment!.textContent?.length ?? 0} 字），不经分句筛选直接发送',
                  style: TextStyle(color: p.muted, fontSize: 12),
                ),
              ],
            ),
          ),
        ] else
          TextField(
            controller: _textController,
            enabled: widget.enabled && !_loading,
            maxLines: 4,
            onChanged: (value) {
              setState(() => _error = null);
              widget.onChanged(ScriptAttachment.fromPastedText(value));
            },
            decoration: const InputDecoration(
              hintText: '在这里粘贴日文台本或角色说明，将完整发送给模型',
            ),
          ),
        const SizedBox(height: 4),
        if (_loading) const LinearProgressIndicator(),
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton.icon(
              onPressed: widget.enabled && !_loading ? _pickLocalFile : null,
              icon: const Icon(Icons.upload_file),
              label: const Text('选择原文件'),
            ),
            if (_canPickFromWork)
              TextButton.icon(
                onPressed: widget.enabled && !_loading ? _pickWorkFile : null,
                icon: const Icon(Icons.folder_open),
                label: const Text('作品内文件'),
              ),
            if (hasAny)
              TextButton(
                onPressed: widget.enabled && !_loading ? _clear : null,
                child: const Text('清空'),
              ),
          ],
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _error!,
                style: TextStyle(color: p.red, fontSize: 12),
              ),
            ),
          ),
      ],
    );
  }
}

class _WorkScriptFilePickerSheet extends StatelessWidget {
  const _WorkScriptFilePickerSheet({required this.files});

  final List<WorkScriptFile> files;

  String _formatSize(int? bytes) {
    if (bytes == null) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.kikoPalette;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('选择作品内文件作为台本'),
              subtitle: Text('共找到 ${files.length} 个文档/字幕文件'),
              trailing: IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: files.length,
                itemBuilder: (context, index) {
                  final file = files[index];
                  final sizeText = _formatSize(file.size);
                  return ListTile(
                    dense: true,
                    leading: Icon(
                      file.extensionLabel == 'PDF'
                          ? Icons.picture_as_pdf_outlined
                          : Icons.description_outlined,
                      color: p.accent,
                    ),
                    title: Text(
                      file.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        file.relativePath,
                        file.isLocal ? '本地' : '在线',
                        if (sizeText.isNotEmpty) sizeText,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.muted, fontSize: 12),
                    ),
                    onTap: () => Navigator.pop(context, file),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

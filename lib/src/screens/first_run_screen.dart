// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/local_asr_provider.dart';
import '../models/local_asr_models.dart';
import '../utils/kiko_next_palette.dart';
import '../widgets/kiko_next_brand.dart';
import 'local_asr_screen.dart';

class StartupScreen extends StatelessWidget {
  const StartupScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.kikoPalette.bg,
    body: Center(
      child: Semantics(
        label: '正在恢复上次会话',
        child: const KikoNextLogoMark(size: 58),
      ),
    ),
  );
}

class FirstRunScreen extends ConsumerWidget {
  const FirstRunScreen({super.key, required this.onDone});
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.kikoPalette;
    final asr = ref.watch(localAsrProvider);
    final model = asr.modelStatus;
    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(26),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const KikoNextLogoMark(size: 40),
                      const SizedBox(width: 12),
                      Text(
                        'KikoNext',
                        style: TextStyle(
                          color: p.text,
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const Spacer(),
                      TextButton(onPressed: onDone, child: const Text('跳过')),
                    ],
                  ),
                  const SizedBox(height: 42),
                  Text(
                    '先听一段吧',
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w800,
                      color: p.text,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '下一步可以直接用默认站点登录，或选择访客模式。自建站点填好地址后，点「探测站点」即可查看连接方式。',
                    style: TextStyle(color: p.muted, height: 1.6),
                  ),
                  const SizedBox(height: 26),
                  if (asr.runtimeInfo.supported)
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: p.surface,
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              for (final h in [9, 15, 25, 14, 20, 8])
                                Container(
                                  margin: const EdgeInsets.only(right: 3),
                                  width: 3,
                                  height: h.toDouble(),
                                  decoration: BoxDecoration(
                                    color: p.accent,
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  '听写字幕 · 选装',
                                  style: TextStyle(
                                    color: p.text,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Transcribe 2 Nano 日语 Galgame / ASMR 微调版在手机上听写，仅限非商用。随听随译可在播放器单独开启，需要 DeepSeek 密钥，会发送台词并按用量计费。',
                            style: TextStyle(color: p.muted, height: 1.5),
                          ),
                          const SizedBox(height: 12),
                          if (model.downloading)
                            LinearProgressIndicator(
                              value: model.downloadProgress,
                            ),
                          if (asr.errorMessage != null || model.error != null)
                            Text(
                              '下载未完成，可以在听写页重试。',
                              style: TextStyle(color: p.red),
                            ),
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (!model.installed &&
                                  !model.downloading &&
                                  (model.modelId ==
                                          LocalAsrModelStatus.nanoW8 ||
                                      model.modelId ==
                                          'qwen3-asr-0.6b-ja-anime-galgame-q8_0'))
                                OutlinedButton(
                                  onPressed: () async {
                                    final notifier = ref.read(
                                      localAsrProvider.notifier,
                                    );
                                    if (model.modelId !=
                                        LocalAsrModelStatus.nanoW8) {
                                      await notifier.selectModel(
                                        LocalAsrModelStatus.nanoW8,
                                      );
                                    }
                                    if (!context.mounted ||
                                        ref
                                                .read(localAsrProvider)
                                                .modelStatus
                                                .modelId !=
                                            LocalAsrModelStatus.nanoW8) {
                                      return;
                                    }
                                    await notifier.startModelDownload();
                                  },
                                  child: const Text('下载 Nano W8 微调版 · 623 MiB'),
                                ),
                              TextButton(
                                onPressed: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        const LocalAsrScreen(initialTab: 1),
                                  ),
                                ),
                                child: Text(
                                  model.installed ? '已就绪 · 管理模型' : '查看模型',
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 32),
                  FilledButton.icon(
                    onPressed: onDone,
                    icon: const Icon(Icons.arrow_forward_rounded),
                    label: const Text('开始连接'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

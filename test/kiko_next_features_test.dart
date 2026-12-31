import 'dart:async';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kikoeru_flutter/l10n/app_localizations.dart';
import 'package:kikoeru_flutter/src/models/llm_api_protocol.dart';
import 'package:kikoeru_flutter/src/models/lyric.dart';
import 'package:kikoeru_flutter/src/models/sort_options.dart';
import 'package:kikoeru_flutter/src/models/work.dart';
import 'package:kikoeru_flutter/src/providers/auth_provider.dart';
import 'package:kikoeru_flutter/src/providers/lyric_provider.dart';
import 'package:kikoeru_flutter/src/providers/settings_provider.dart';
import 'package:kikoeru_flutter/src/providers/subtitle_library_provider.dart';
import 'package:kikoeru_flutter/src/providers/works_provider.dart';
import 'package:kikoeru_flutter/src/screens/about_screen.dart';
import 'package:kikoeru_flutter/src/screens/audio_player_screen.dart';
import 'package:kikoeru_flutter/src/screens/llm_settings_screen.dart';
import 'package:kikoeru_flutter/src/screens/works_screen.dart';
import 'package:kikoeru_flutter/src/services/kikoeru_api_service.dart'
    hide kikoeruApiServiceProvider;
import 'package:kikoeru_flutter/src/services/log_service.dart';
import 'package:kikoeru_flutter/src/services/subtitle_polish_service.dart';
import 'package:kikoeru_flutter/src/services/update_service.dart';
import 'package:kikoeru_flutter/src/utils/age_rating.dart';
import 'package:kikoeru_flutter/src/utils/kiko_next_palette.dart';
import 'package:kikoeru_flutter/src/utils/local_file_url.dart';
import 'package:kikoeru_flutter/src/widgets/pagination_bar.dart';
import 'package:kikoeru_flutter/src/widgets/privacy_blur_cover.dart';
import 'package:kikoeru_flutter/src/widgets/subtitle_polish_dialog.dart';
import 'package:kikoeru_flutter/src/widgets/works_filter_sheet.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // Complete the missing-plugin response within the widget test's fake clock.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.kikonext.app/secure_storage'),
          (call) async => throw MissingPluginException(),
        );
  });

  test('KikoeruApp sets the MaterialApp title to KikoNext', () {
    final source = File('lib/main.dart').readAsStringSync();
    expect(source, contains('class KikoeruApp'));
    expect(
      source,
      matches(
        RegExp(
          r"MaterialApp\(\s*scaffoldMessengerKey:[^,]*,\s*title: 'KikoNext'",
        ),
      ),
    );
  });

  testWidgets('AboutScreen shows lycs-selling-doors as author', (
    tester,
  ) async {
    PackageInfo.setMockInitialValues(
      appName: 'KikoNext',
      packageName: 'com.kikonext.app',
      version: '0.1.0',
      buildNumber: '1',
      buildSignature: '',
    );
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(_featureApp(container, const AboutScreen()));
    await tester.pumpAndSettle();
    expect(find.text('lycs-selling-doors'), findsOneWidget);
    expect(find.text('Meteor-Sage'), findsNothing);
    expect(
      find.text('https://github.com/lycs-selling-doors/KikoNext'),
      findsOneWidget,
    );
  });

  testWidgets('AudioGainDialog formats labels, warns above +4dB, and resets', (
    tester,
  ) async {
    expect(AudioGainDialog.formatPillLabel(0), '0dB');
    expect(AudioGainDialog.formatPillLabel(1.5), '+1.5dB');
    expect(AudioGainDialog.formatPillLabel(2.0), '+2dB');
    expect(AudioGainDialog.formatPillLabel(-3.0), '-3dB');

    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      _featureApp(
        container,
        const Scaffold(
          body: AudioGainDialog(
            palette: KikoNextPalette.dark,
            initialDb: 0.0,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('+1.5dB'));
    await tester.pumpAndSettle();
    expect(container.read(audioGainSettingsProvider).decibels, 1.5);
    expect(find.text('增益较高，请注意保护听力并避免削波爆音'), findsNothing);

    await tester.tap(find.text('+5dB'));
    await tester.pumpAndSettle();
    expect(container.read(audioGainSettingsProvider).decibels, 5.0);
    expect(find.text('增益较高，请注意保护听力并避免削波爆音'), findsOneWidget);

    await tester.tap(find.text('重置'));
    await tester.pumpAndSettle();
    expect(container.read(audioGainSettingsProvider).decibels, 0.0);
  });

  testWidgets('R18 cover shields, reveals and resets with the shield mode', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(privacyModeSettingsProvider.notifier);
    await notifier.setNsfwShieldMode(NsfwCoverShieldMode.r18Only);

    await tester.pumpWidget(
      _featureApp(
        container,
        const Scaffold(
          body: Center(
            child: PrivacyBlurCover(
              ageRating: 'R18',
              allowTapReveal: true,
              child: SizedBox(width: 160, height: 160),
            ),
          ),
        ),
      ),
    );
    final cover = find.byType(PrivacyBlurCover);
    final blur = find.descendant(
      of: cover,
      matching: find.byType(ImageFiltered),
    );
    expect(tester.widget<ImageFiltered>(blur).enabled, isTrue);
    expect(find.text('R18'), findsOneWidget);

    await tester.tap(cover);
    await tester.pump();
    expect(tester.widget<ImageFiltered>(blur).enabled, isFalse);
    expect(find.text('R18'), findsNothing);
    await tester.tapAt(tester.getCenter(find.byIcon(Icons.visibility_off)));
    await tester.pump();
    expect(tester.widget<ImageFiltered>(blur).enabled, isTrue);

    await tester.tap(cover);
    await tester.pump();
    await notifier.setNsfwShieldMode(NsfwCoverShieldMode.off);
    await tester.pump();
    expect(blur, findsNothing);
    expect(find.byIcon(Icons.visibility_off), findsNothing);
    await notifier.setNsfwShieldMode(NsfwCoverShieldMode.r18Only);
    await tester.pump();
    expect(tester.widget<ImageFiltered>(blur).enabled, isTrue);
  });

  testWidgets('works filter sheet drafts and applies choices at 360 dp', (
    tester,
  ) async {
    _usePhoneSize(tester);
    final container = _worksContainer(_WorksApi(), _SubtitleLibrary());
    addTearDown(container.dispose);
    await tester.pumpWidget(
      _featureApp(
        container,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => WorksFilterSheet.show(context),
              child: const Text('Open filters'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open filters'));
    await tester.pumpAndSettle();

    for (final heading in ['分级筛选', '字幕筛选', '作品时长', '快捷标签', '排序方式']) {
      expect(find.text(heading), findsOneWidget);
    }
    for (final label in ['R18', '仅本地字幕库', '30–90分钟', 'ASMR', '低语', '升序']) {
      final chip = find.text(label);
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();
    }
    expect(container.read(worksProvider).hasActiveFilters, isFalse);
    await tester.tap(find.text('应用筛选'));
    await tester.pumpAndSettle();

    final state = container.read(worksProvider);
    expect(state.ageFilter, AgeRatingLevel.r18);
    expect(state.localSubtitleOnly, isTrue);
    expect(state.durationFilter, WorksDurationFilter.between30And90m);
    expect(state.selectedQuickTags, {'ASMR', '低语'});
    expect(state.sortDirection, SortDirection.asc);
    expect(find.byType(WorksFilterSheet), findsNothing);
  });

  testWidgets('works toolbar and empty filter actions fit at 360 dp', (
    tester,
  ) async {
    _usePhoneSize(tester);
    final container = _worksContainer(_WorksApi(), _SubtitleLibrary());
    addTearDown(container.dispose);
    final notifier = container.read(worksProvider.notifier);
    await notifier.loadWorks();
    notifier.setAgeFilter(AgeRatingLevel.unknown);

    await tester.pumpWidget(
      _featureApp(container, const WorksScreen(), locale: const Locale('en')),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('NSFW 封面屏蔽: 关闭'), findsOneWidget);
    expect(find.byTooltip('作品筛选'), findsOneWidget);
    expect(find.text('未知分级'), findsOneWidget);
    expect(find.text('重置筛选'), findsOneWidget);
    expect(find.text('加载下一页'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'works header v0.1.1 removes pagination and keeps fixed 2-row studio bar at 360 dp',
    (tester) async {
      _usePhoneSize(tester);
      final container = _worksContainer(_WorksApi(), _SubtitleLibrary());
      addTearDown(container.dispose);
      await container.read(worksProvider.notifier).loadWorks();

      await tester.pumpWidget(_featureApp(container, const WorksScreen()));
      await tester.pumpAndSettle();

      expect(find.text('KikoNext'), findsOneWidget);
      expect(find.byIcon(Icons.search_rounded), findsOneWidget);
      expect(find.byIcon(Icons.shuffle_rounded), findsOneWidget);
      expect(find.byIcon(Icons.shield_outlined), findsOneWidget);
      expect(find.byIcon(Icons.light_mode_outlined), findsNothing);
      expect(find.byIcon(Icons.dark_mode_outlined), findsNothing);
      expect(find.byIcon(Icons.person_outline_rounded), findsNothing);
      expect(find.byType(PaginationBar), findsNothing);

      final allTabY = tester.getCenter(find.text('全部')).dy;
      final filterBtnY = tester.getCenter(find.byTooltip('作品筛选')).dy;
      expect((allTabY - filterBtnY).abs(), lessThan(8.0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'subtitle polish shows modes and directs missing keys to LLM settings',
    (tester) async {
      _usePhoneSize(tester);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        _featureApp(
          container,
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => SubtitlePolishDialog.show(
                  context,
                  initialLines: [_cue(123, '原文')],
                ),
                child: const Text('Open polish'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open polish'));
      await tester.pumpAndSettle();

      expect(find.text('输出语言'), findsOneWidget);
      expect(find.text('日语'), findsOneWidget);
      expect(find.byType(Slider), findsOneWidget);
      expect(find.textContaining('chatCompletions'), findsNothing);
      expect(find.text('尚未配置 LLM API Key'), findsOneWidget);
      final start = find.widgetWithText(FilledButton, '开始 AI 润色');
      expect(tester.widget<FilledButton>(start).onPressed, isNull);

      await tester.tap(find.text('配置 LLM'));
      await tester.pumpAndSettle();
      expect(find.byType(LLMSettingsScreen), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        LLMSettingsNotifier.apiKeyPreferenceKey,
        'widget-test-key',
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('尚未配置 LLM API Key'), findsNothing);
      expect(tester.widget<FilledButton>(start).onPressed, isNotNull);
    },
  );

  testWidgets('subtitle polish reports progress and applies exact saved cues', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final directory = Directory.systemTemp.createTempSync(
      'kikonext-polish-widget-',
    );
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File(p.join(directory.path, 'test.lrc'))
      ..writeAsStringSync('[00:00.12]原文');
    SharedPreferences.setMockInitialValues({
      LLMSettingsNotifier.apiKeyPreferenceKey: 'widget-test-key',
    });
    final reply = Completer<String>();
    final service = SubtitlePolishService(
      llmCaller: (prompt, text) {
        expect(prompt, contains('场景'));
        expect(text, contains('原文'));
        return reply.future;
      },
    );
    final original = _cue(123, '原文');
    await tester.pumpWidget(
      _featureApp(
        container,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => SubtitlePolishDialog(
                  localFilePath: file.path,
                  initialLines: [original],
                  titleHint: '场景',
                  service: service,
                ),
              ),
              child: const Text('Open polish'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open polish'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始 AI 润色'));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    reply.complete('[0]精校');
    await tester.pumpAndSettle();
    final state = container.read(lyricControllerProvider);
    expect(state.lyrics.single.text, '精校');
    expect(state.lyrics.single.startTime, original.startTime);
    expect(state.lyrics.single.endTime, original.endTime);
    expect(state.lyricUrl, LocalFileUrl.fromPath(file.path));
    expect(
      File(p.join(directory.path, 'test.raw.lrc')).readAsStringSync(),
      '[00:00.12]原文',
    );
    expect(find.text('字幕润色完成，已备份原文件'), findsOneWidget);
  });

  group('UpdateService', () {
    test('uses KikoNext release endpoints and orders semantic versions', () {
      expect(
        UpdateService.githubApiUrl,
        'https://api.github.com/repos/lycs-selling-doors/KikoNext/releases/latest',
      );
      expect(
        UpdateService.releasePageUrl,
        'https://github.com/lycs-selling-doors/KikoNext/releases/latest',
      );
      const compare = UpdateService.compareVersions;
      expect(compare('1.9.0', 'v1.10.0(1024)'), -1);
      expect(compare('v1.10.0(1024)', '1.9.0'), 1);
      expect(compare('1.10.0+5', 'v1.10.0+1'), 0);
      expect(compare('1.2.0-rc.2', '1.2.0-rc.10'), -1);
      expect(compare('1.2.0-rc.10', '1.2.0'), -1);
      expect(compare('1.2.0-alpha', '1.2.0-alpha.1'), -1);
      expect(compare('1.2.0-1', '1.2.0--1'), -1);
    });

    test('only a newer cached version raises an update alert', () async {
      PackageInfo.setMockInitialValues(
        appName: 'KikoNext',
        packageName: 'com.kikonext.app',
        version: '1.2.0',
        buildNumber: '1',
        buildSignature: '',
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        'kikonext_last_check_time',
        DateTime.now().millisecondsSinceEpoch,
      );
      final service = UpdateService();
      for (final version in ['1.1.0', 'v1.2.0+9', '1.2.0-rc.2']) {
        await prefs.setString('kikonext_last_checked_version', version);
        expect(await service.checkForUpdates(), isNull, reason: version);
        expect(await service.shouldShowRedDot(), isFalse, reason: version);
      }
      await prefs.setString('kikonext_last_checked_version', 'v1.3.0');
      expect((await service.checkForUpdates())?.hasNewVersion, isTrue);
      expect(await service.shouldShowRedDot(), isTrue);
      await service.markAsNotified();
      expect(await service.shouldShowRedDot(), isFalse);
    });
  });

  test('log exports use the KikoNext brand', () {
    final logs = LogService.instance;
    expect(logs.exportAsText(), startsWith('=== KikoNext Logs ==='));
    expect(logs.exportFileName, matches(r'^kikonext_log_.*\.txt$'));
  });

  test('palette copyWith overrides only the requested accent', () {
    const original = KikoNextPalette.dark;
    const accent = Color(0xFF112233);
    final copy = original.copyWith(accent: accent);
    expect(copy.accent, accent);
    expect(original.accent, isNot(accent));
    expect(_otherColors(copy), _otherColors(original));
    expect(copy.copyWith(amber: accent).orange, accent);
  });

  group('Privacy and player settings', () {
    test('each shield mode handles general, R15, R18, and unrated works', () {
      const ratings = ['general', 'r15', 'r18', null];
      const expected = [
        [false, false, false, false],
        [false, false, true, false],
        [false, true, true, false],
        [true, true, true, true],
      ];
      for (final mode in NsfwCoverShieldMode.values) {
        expect(ratings.map(mode.shouldBlur), expected[mode.index]);
        expect(
          mode.nextQuickToggle,
          NsfwCoverShieldMode.values[(mode.index + 1) % expected.length],
        );
      }
    });

    test('shield mode persists, cycles, and resets', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(
        container.read(privacyModeSettingsProvider),
        const PrivacyModeSettings(),
      );
      final notifier = container.read(privacyModeSettingsProvider.notifier);
      await notifier.setEnabled(true);
      await notifier.setNsfwShieldMode(NsfwCoverShieldMode.r15AndR18);
      await notifier.cycleNsfwShieldMode();
      final expected = const PrivacyModeSettings(
        enabled: true,
      ).copyWith(nsfwShieldMode: NsfwCoverShieldMode.all);
      expect(container.read(privacyModeSettingsProvider), expected);
      expect(
        container.read(privacyModeSettingsProvider).hashCode,
        expected.hashCode,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('privacy_nsfw_cover_shield_mode'), 'all');

      final reopened = ProviderContainer();
      addTearDown(reopened.dispose);
      final reopenedNotifier = reopened.read(
        privacyModeSettingsProvider.notifier,
      );
      await reopened.pump();
      expect(reopened.read(privacyModeSettingsProvider), expected);
      await reopenedNotifier.resetToDefault();
      expect(
        reopened.read(privacyModeSettingsProvider),
        const PrivacyModeSettings(),
      );
      expect(prefs.getString('privacy_nsfw_cover_shield_mode'), 'off');
    });

    test('dynamic color defaults on and persists its toggle', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(playerDynamicColorProvider), isTrue);

      await container.read(playerDynamicColorProvider.notifier).toggle();
      expect(container.read(playerDynamicColorProvider), isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('player_dynamic_color_enabled'), isFalse);

      final reopened = ProviderContainer();
      addTearDown(reopened.dispose);
      final notifier = reopened.read(playerDynamicColorProvider.notifier);
      await reopened.pump();
      expect(reopened.read(playerDynamicColorProvider), isFalse);
      await notifier.setEnabled(true);
      expect(reopened.read(playerDynamicColorProvider), isTrue);
    });
  });

  group('Works filters', () {
    test('duration filters handle missing values and boundary seconds', () {
      const durations = [null, -1, 0, 1, 1799, 1800, 5400, 5401];
      const expected = [
        [true, true, true, true, true, true, true, true],
        [false, false, false, true, true, false, false, false],
        [false, false, false, false, false, true, true, false],
        [false, false, false, false, false, false, false, true],
      ];
      for (final filter in WorksDurationFilter.values) {
        expect(durations.map(filter.matches), expected[filter.index]);
      }
    });

    test(
      'combines filters and reacts to local subtitles without reloading',
      () async {
        final api = _WorksApi();
        final library = _SubtitleLibrary()..updateIds({1, 2, 3, 4, 6});
        final container = _worksContainer(api, library);
        addTearDown(container.dispose);
        final notifier = container.read(worksProvider.notifier);
        await notifier.loadWorks();

        notifier.applyFilters(
          durationFilter: WorksDurationFilter.between30And90m,
          localSubtitleOnly: true,
        );
        final localOnly = container.read(worksProvider);
        expect(localOnly.activeFilterCount, 2);
        expect(localOnly.works.map((work) => work.id), [1, 2, 4, 6]);
        expect(api.requests, hasLength(1));
        expect(api.searchRequests, isEmpty);

        library.updateIds({5});
        expect(container.read(worksProvider).works.map((work) => work.id), [5]);
        expect(api.requests, hasLength(1));
        expect(api.searchRequests, isEmpty);

        notifier.applyFilters(
          ageFilter: AgeRatingLevel.r18,
          quickTags: {'  WHISPER ', 'BINAURAL'},
        );
        await container.pump();
        final filtered = container.read(worksProvider);
        expect(filtered.activeFilterCount, 5);
        expect(filtered.pageSize, filtered.basePageSize * 2);
        expect(api.searchRequests, isNotEmpty);

        notifier.toggleQuickTag('binaural');
        await container.pump();
        expect(container.read(worksProvider).activeFilterCount, 4);

        notifier.setAgeFilter(null);
        await container.pump();
        expect(container.read(worksProvider).ageFilter, isNull);

        notifier.resetFilters();
        await container.pump();
        final reset = container.read(worksProvider);
        expect(reset.hasActiveFilters, isFalse);
        expect(reset.works.map((work) => work.id), [1, 2, 3, 4, 5, 6]);
        expect(reset.pageSize, reset.basePageSize);
      },
    );

    test(
      'subtitle toggle preserves page offset and applying sort resets page',
      () async {
        final api = _WorksApi();
        final container = _worksContainer(api, _SubtitleLibrary());
        addTearDown(container.dispose);
        final notifier = container.read(worksProvider.notifier);
        await notifier.loadWorks(targetPage: 5);
        final baseSize = container.read(worksProvider).basePageSize;

        notifier.toggleSubtitleFilter();
        await container.pump();
        expect(container.read(worksProvider).currentPage, 3);
        expect(api.requests.last, (page: 3, size: baseSize * 2, sort: 'desc'));

        notifier.applyFilters(
          subtitleFilter: 0,
          sortDirection: SortDirection.asc,
        );
        await container.pump();
        expect(container.read(worksProvider).currentPage, 1);
        expect(api.requests.last, (page: 1, size: baseSize, sort: 'asc'));
        expect(api.requests, hasLength(3));
      },
    );
  });

  group('Subtitle polish', () {
    test('builds indexed payloads and parses fenced multiline responses', () {
      final lines = [_cue(1000, 'おはよう\n早上好'), _cue(2000, 'はい')];
      expect(
        SubtitlePolishService.buildIndexedChunkPayload(lines, 24),
        '[24] おはよう / 早上好\n[25] はい',
      );
      expect(
        SubtitlePolishService.parseIndexedChunkResponse(
          'Preamble\n```text\r\n[24] おはよう。\r\n早上好。\n'
          '【26】 はい。\n27. いいえ。\n[28] \n```',
        ),
        {24: 'おはよう。\n早上好。', 26: 'はい。', 27: 'いいえ。'},
      );
    });

    test('LRC and VTT round-trip multiline text and cue start timestamps', () {
      final lines = [
        _cue(1234, 'おはよう。\n早上好。'),
        _cue(3000, r'Keep \n literal.'),
      ];
      final lrc = SubtitlePolishService.formatAsLrc(lines);
      expect(lrc, contains(r'[00:01.234]おはよう。\n早上好。'));
      expect(lrc, contains('[00:03.00]'));
      final lrcParsed = LyricParser.parse(lrc);
      final vtt = SubtitlePolishService.formatAsVtt(lines);
      expect(vtt, startsWith('WEBVTT\n\n'));
      expect(vtt, contains('00:00:01.234 --> 00:00:02.234'));
      expect(vtt, contains('おはよう。\n早上好。'));
      final vttParsed = LyricParser.parse(vtt);

      for (final parsed in [lrcParsed, vttParsed]) {
        expect(
          parsed.map((line) => line.startTime),
          lines.map((line) => line.startTime),
        );
        expect(parsed.map((line) => line.text), lines.map((line) => line.text));
      }
    });

    test('keeps ordinary LRC timestamp and backslash behavior', () {
      final parsed = LyricParser.parseLRC(
        r'[00:01.00][00:03.00]Keep \n literal.',
      );
      expect(parsed.map((line) => line.startTime.inSeconds), [1, 3]);
      expect(parsed.map((line) => line.text), [
        r'Keep \n literal.',
        r'Keep \n literal.',
      ]);
    });

    test('loads the selected LLM configuration and verifies its key', () async {
      final service = SubtitlePolishService();
      expect((await service.loadConfigStatus()).hasApiKey, isFalse);
      final empty = await service.polishLines(
        lines: [],
        mode: SubtitlePolishMode.polishJa,
      );
      expect(empty.totalChunks, 0);
      await expectLater(
        service.polishLines(
          lines: [_cue(0, 'はい')],
          mode: SubtitlePolishMode.polishJa,
        ),
        throwsStateError,
      );

      SharedPreferences.setMockInitialValues({
        LLMSettingsNotifier.apiKeyPreferenceKey: 'mock-key',
        LLMSettingsNotifier.apiUrlPreferenceKey: 'https://example.test/v1',
        LLMSettingsNotifier.apiProtocolPreferenceKey: 'anthropic',
        LLMSettingsNotifier.modelPreferenceKey: 'test-model',
      });
      final config = await service.loadConfigStatus();
      expect(config.hasApiKey, isTrue);
      expect(config.model, 'test-model');
      expect(config.apiUrl, 'https://example.test/v1/messages');
      expect(config.protocol, LLMApiProtocol.anthropic);
    });

    test(
      'polishes chunks, preserves missing cues, and saves one raw backup',
      () async {
        final dir = await Directory.systemTemp.createTemp(
          'kikonext_polish_test_',
        );
        addTearDown(() async => dir.delete(recursive: true));
        final target = File(p.join(dir.path, 'sample.lrc'));
        const original = '[00:00.00]原文\n';
        await target.writeAsString(original);
        final lines = List.generate(26, (i) => _cue(i * 2000, '原文 $i'));
        final progress = <(int, int)>[];
        final service = SubtitlePolishService(
          llmCaller: (prompt, payload) async {
            expect(prompt, contains('雨天'));
            if (payload.startsWith('[0]')) {
              expect(payload.split('\n'), hasLength(25));
              return '```text\n[0] 校正。\n翻译。\n[25] Wrong chunk\n```';
            }
            expect(payload, '[25] 原文 25');
            expect(prompt, contains('[23] 原文 23\n[24] 原文 24'));
            return '[25] 最後。\n最后一句。';
          },
        );

        Future<SubtitlePolishResult> polish() => service.polishLines(
          lines: lines,
          mode: SubtitlePolishMode.bilingualZh,
          contextHint: '雨天',
          targetFilePath: target.path,
          onProgress: (done, total) => progress.add((done, total)),
        );

        final result = await polish();
        expect(result.processedChunks, 2);
        expect(result.totalChunks, 2);
        expect(progress, [(1, 2), (2, 2)]);
        expect(result.polishedLines.first.text, '校正。\n翻译。');
        expect(result.polishedLines[1].text, lines[1].text);
        expect(result.polishedLines.last.text, '最後。\n最后一句。');
        expect(
          result.polishedLines.map((line) => line.startTime),
          lines.map((line) => line.startTime),
        );
        expect(
          result.polishedLines.map((line) => line.endTime),
          lines.map((line) => line.endTime),
        );
        expect(result.savedPath, target.path);
        expect(result.backupPath, p.join(dir.path, 'sample.raw.lrc'));
        final backup = File(result.backupPath!);
        expect(await backup.readAsString(), original);
        final reloaded = LyricParser.parse(await target.readAsString());
        expect(
          reloaded.map((line) => line.text),
          result.polishedLines.map((line) => line.text),
        );

        await polish();
        expect(await backup.readAsString(), original);
      },
    );

    test('controller uses polished cues and retains the saved lyric path', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final controller = container.read(lyricControllerProvider.notifier);
      controller.applyPolishedLyrics([
        _cue(0, '最初'),
      ], savedFilePath: 'saved.lrc');
      final updated = [_cue(0, '二回目')];
      controller.applyPolishedLyrics(updated);
      final state = container.read(lyricControllerProvider);
      expect(state.lyricUrl, 'saved.lrc');
      expect(state.displayLyrics, updated);
      expect(state.translatedLyrics, isNull);
      expect(state.showTranslated, isFalse);
    });
  });
}

List<Color> _otherColors(KikoNextPalette palette) => [
  palette.bg,
  palette.bg2,
  palette.surface,
  palette.surface2,
  palette.surface3,
  palette.track,
  palette.text,
  palette.muted,
  palette.dim,
  palette.accent2,
  palette.green,
  palette.orange,
  palette.amber,
  palette.red,
  palette.line,
  palette.tabbar,
  palette.mini,
  palette.toast,
  palette.border,
];

LyricLine _cue(int startMillis, String text) => LyricLine(
  startTime: Duration(milliseconds: startMillis),
  endTime: Duration(milliseconds: startMillis + 1000),
  text: text,
);

Widget _featureApp(
  ProviderContainer container,
  Widget home, {
  Locale locale = const Locale('zh'),
}) => UncontrolledProviderScope(
  container: container,
  child: MaterialApp(
    locale: locale,
    localizationsDelegates: S.localizationsDelegates,
    supportedLocales: S.supportedLocales,
    home: home,
  ),
);

void _usePhoneSize(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 740);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

ProviderContainer _worksContainer(_WorksApi api, _SubtitleLibrary library) =>
    ProviderContainer(
      overrides: [
        currentUserProvider.overrideWithValue(null),
        kikoeruApiServiceProvider.overrideWithValue(api),
        subtitleLibraryProvider.overrideWith((ref) => library),
      ],
    );

class _SubtitleLibrary extends SubtitleLibraryNotifier {
  @override
  Future<void> refresh() async {}

  void updateIds(Set<int> ids) => state = ids;
}

class _WorksApi extends KikoeruApiService {
  final requests = <({int page, int size, String? sort})>[];
  final searchRequests = <({String keyword, int page, int size})>[];

  @override
  Future<Map<String, dynamic>> searchWorks({
    required String keyword,
    int page = 1,
    int pageSize = 40,
    String? order,
    String? sort,
    int? subtitle,
    int? seed,
    bool includeTranslationWorks = false,
  }) async {
    searchRequests.add((keyword: keyword, page: page, size: pageSize));
    final resp = await getWorks(
      page: page,
      pageSize: pageSize,
      order: order,
      sort: sort,
      subtitle: subtitle,
    );
    var works = List<Map<String, dynamic>>.from(resp['works'] as List);
    if (keyword.contains(r'$age:general$')) {
      works = works.where((w) => w['age'] == 'general').toList();
    } else if (keyword.contains(r'$age:r15$')) {
      works = works.where((w) => w['age'] == 'r15').toList();
    } else if (keyword.contains(r'$age:adult$')) {
      works = works.where((w) => w['age'] == 'adult').toList();
    }
    return {
      'works': works,
      'pagination': {'currentPage': page, 'totalCount': works.length},
    };
  }

  @override
  Future<Map<String, dynamic>> getWorks({
    int page = 1,
    int pageSize = 40,
    String? order,
    String? sort,
    int? subtitle,
    int? seed,
  }) async {
    requests.add((page: page, size: pageSize, sort: sort));
    const tag = Tag(id: 1, name: 'Soft Binaural Audio');
    const works = [
      Work(id: 1, title: 'Whisper', age: 'R18', duration: 1800, tags: [tag]),
      Work(id: 2, title: 'Whisper', age: 'R15', duration: 1800, tags: [tag]),
      Work(id: 3, title: 'Whisper', age: 'R18', duration: 5410, tags: [tag]),
      Work(id: 4, title: 'Whisper', age: 'R18', duration: 1800),
      Work(
        id: 5,
        title: 'Whisper',
        age: 'R18',
        duration: 1800,
        tags: [tag],
        hasSubtitle: true,
      ),
      Work(id: 6, title: 'Binaural', age: 'R18', duration: 1800),
    ];
    return {
      'works': works.map((work) {
        return {
          ...work.toJson(),
          'tags': work.tags?.map((tag) => tag.toJson()).toList(),
        };
      }).toList(),
      'pagination': {'currentPage': page, 'totalCount': 1000},
    };
  }
}

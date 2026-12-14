// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../../providers/lyric_provider.dart';
import '../../utils/kiko_next_palette.dart';
import '../../utils/string_utils.dart';

/// Returns the original cue index, including when only its translation matched.
class LyricSearchSheet extends StatefulWidget {
  const LyricSearchSheet({super.key, required this.lyrics, this.duration});

  final LyricState lyrics;
  final Duration? duration;

  @override
  State<LyricSearchSheet> createState() => _LyricSearchSheetState();
}

class _LyricSearchSheetState extends State<LyricSearchSheet> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  RegExp? _pattern;
  List<int> _results = const [];

  @override
  void initState() {
    super.initState();
    _filter('');
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String? _translation(int index) {
    final translated = widget.lyrics.translatedLyrics;
    if (translated == null || index >= translated.length) return null;
    final text = translated[index].text;
    return text.isEmpty || text == widget.lyrics.lyrics[index].text
        ? null
        : text;
  }

  void _filter(String input) {
    final query = input.trim();
    final pattern = query.isEmpty
        ? null
        : RegExp(RegExp.escape(query), caseSensitive: false);
    final lines = widget.lyrics.lyrics;
    _pattern = pattern;
    _results = [
      for (var i = 0; i < lines.length; i++)
        if (lines[i].text.trim().isNotEmpty &&
            lines[i].text != '♪ - ♪' &&
            (pattern == null ||
                pattern.hasMatch(lines[i].text) ||
                pattern.hasMatch(_translation(i) ?? '')))
          i,
    ];
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Widget _highlight(String text, Color accent) {
    final pattern = _pattern;
    if (pattern == null) return Text(text);
    final spans = <TextSpan>[];
    var end = 0;
    for (final match in pattern.allMatches(text)) {
      spans.add(TextSpan(text: text.substring(end, match.start)));
      spans.add(
        TextSpan(
          text: match[0],
          style: TextStyle(color: accent, fontWeight: FontWeight.bold),
        ),
      );
      end = match.end;
    }
    spans.add(TextSpan(text: text.substring(end)));
    return Text.rich(TextSpan(children: spans));
  }

  @override
  Widget build(BuildContext context) {
    final strings = S.of(context);
    final p = context.kikoPalette;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: .9,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 4, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        autofocus: true,
                        controller: _input,
                        textInputAction: TextInputAction.search,
                        onChanged: (value) => setState(() => _filter(value)),
                        decoration: InputDecoration(
                          hintText: strings.searchSubtitles,
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: _input.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: strings.clear,
                                  icon: const Icon(Icons.clear),
                                  onPressed: () {
                                    _input.clear();
                                    setState(() => _filter(''));
                                  },
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${_results.length}',
                      style: TextStyle(color: p.accent),
                    ),
                    IconButton(
                      tooltip: strings.close,
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: p.border),
              Expanded(
                child: _results.isEmpty
                    ? Center(child: Text(strings.noResults))
                    : ListView.builder(
                        controller: _scroll,
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        itemCount: _results.length,
                        itemBuilder: (context, row) {
                          final index = _results[row];
                          final translated = _translation(index);
                          final time = widget.lyrics.seekTime(
                            index,
                            widget.duration,
                          );
                          return ListTile(
                            leading: Text(
                              formatDuration(time, padHours: false),
                              style: TextStyle(
                                color: p.accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            title: _highlight(
                              widget.lyrics.lyrics[index].text,
                              p.accent,
                            ),
                            subtitle: translated == null
                                ? null
                                : _highlight(translated, p.accent),
                            onTap: () => Navigator.pop(context, index),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'lyric_line.dart';
import 'parsers/ass_lyric_parser.dart';
import 'parsers/lrc_lyric_parser.dart';
import 'parsers/sbv_lyric_parser.dart';
import 'parsers/ttml_lyric_parser.dart';
import 'parsers/web_vtt_lyric_parser.dart';

class LyricParser {
  static List<LyricLine> parse(String content) {
    List<LyricLine> result = [];

    if (LrcLyricParser.matches(content)) {
      result = parseLRC(content);
    } else if (AssLyricParser.matches(content)) {
      result = parseASS(content);
    } else if (TtmlLyricParser.matches(content)) {
      result = parseTTML(content);
    } else if (SbvLyricParser.matches(content)) {
      result = parseSBV(content);
    } else {
      result = parseWebVTT(content);
    }

    if (result.isEmpty) {
      throw const FormatException("解析失败，格式不支持");
    }

    return result;
  }

  static List<LyricLine> parseLRC(String content) {
    return LrcLyricParser.parse(content);
  }

  static List<LyricLine> parseWebVTT(String content) {
    return WebVttLyricParser.parse(content);
  }

  static List<LyricLine> parseASS(String content) {
    return AssLyricParser.parse(content);
  }

  static List<LyricLine> parseSBV(String content) {
    return SbvLyricParser.parse(content);
  }

  static List<LyricLine> parseTTML(String content) {
    return TtmlLyricParser.parse(content);
  }

  /// Lines are sorted by finalizeLyrics. Equal timestamps select the last cue.
  static int indexAt(List<LyricLine> lyrics, Duration position) {
    var low = 0;
    var high = lyrics.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (lyrics[mid].startTime <= position) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low - 1;
  }

  static String? getCurrentLyric(List<LyricLine> lyrics, Duration position) {
    final index = indexAt(lyrics, position);
    if (index < 0) return null;
    final lyric = lyrics[index];
    if (position < lyric.endTime) return lyric.text;
    if (index + 1 < lyrics.length &&
        lyrics[index + 1].startTime - lyric.endTime < const Duration(seconds: 1)) {
      return lyric.text;
    }
    return null;
  }
}

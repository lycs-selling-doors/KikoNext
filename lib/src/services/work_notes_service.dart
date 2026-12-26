import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/work_private_note.dart';

class WorkNotesService {
  WorkNotesService({Future<Directory> Function()? directoryProvider})
    : _directoryProvider = directoryProvider;

  static final WorkNotesService instance = WorkNotesService();

  final Future<Directory> Function()? _directoryProvider;

  Future<File> _storeFile() async {
    final base = _directoryProvider != null
        ? await _directoryProvider()
        : await getApplicationDocumentsDirectory();
    if (!base.existsSync()) {
      await base.create(recursive: true);
    }
    return File(p.join(base.path, 'kikonext_work_notes.json'));
  }

  Future<Map<int, WorkPrivateNote>> loadAll() async {
    try {
      final file = await _storeFile();
      if (!file.existsSync()) return {};
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return {};
      final result = <int, WorkPrivateNote>{};
      decoded.forEach((key, value) {
        final id = int.tryParse(key.toString());
        if (id == null || value is! Map) return;
        final note = WorkPrivateNote.fromJson(Map<String, dynamic>.from(value));
        if (!note.isEmpty) {
          result[id] = note;
        }
      });
      return result;
    } catch (_) {
      return {};
    }
  }

  Future<void> saveAll(Map<int, WorkPrivateNote> notes) async {
    final file = await _storeFile();
    final map = <String, dynamic>{};
    notes.forEach((id, note) {
      if (!note.isEmpty) {
        map[id.toString()] = note.toJson();
      }
    });
    await file.writeAsString(jsonEncode(map), flush: true);
  }
}

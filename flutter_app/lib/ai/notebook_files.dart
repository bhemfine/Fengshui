import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// The notebook as a plain text file in the app's private documents folder,
/// so the user can see exactly what is kept (and share or edit it).
class NotebookFiles {
  NotebookFiles._();
  static const fileName = 'notebook.md';

  /// Tests point this at a temp folder.
  static Future<Directory> Function() directory = () => getApplicationDocumentsDirectory();

  static Future<File> _file() async {
    final d = await directory();
    if (!d.existsSync()) d.createSync(recursive: true);
    return File('${d.path}/$fileName');
  }

  /// Writes the notebook text. Returns the file.
  static Future<File> write(String markdown) async {
    final f = await _file();
    await f.writeAsString(markdown, flush: true);
    return f;
  }

  /// The saved file's text, or null if there is none.
  static Future<String?> read() async {
    try {
      final f = await _file();
      if (!f.existsSync()) return null;
      final r = await f.readAsString();
      print('DBG read len=${r.length}');
      return r;
    } catch (e) {
      print('DBG read err $e');
      return null;
    }
  }

  /// "Delete my data" and "Forget everything" remove the file too.
  static Future<void> delete() async {
    try {
      final f = await _file();
      if (f.existsSync()) await f.delete();
    } catch (_) {}
  }
}

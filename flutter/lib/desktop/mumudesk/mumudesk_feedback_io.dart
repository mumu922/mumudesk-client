import 'dart:io';

Future<void> writeFeedbackFile(String path, String content) async {
  await File(path).writeAsString(content, flush: true);
}

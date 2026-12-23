import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/services.dart';

import 'csv_exporter.dart';

@JS('window.open')
external JSAny? _windowOpen(String url, String target);

/// Web implementation copying CSV to clipboard and opening a CSV data URI.
Future<CsvExportResult> exportAndShareCsvImpl({
  required String csvContent,
  required String fileName,
}) async {
  await Clipboard.setData(ClipboardData(text: csvContent));
  try {
    final encoded = base64Encode(utf8.encode(csvContent));
    _windowOpen('data:text/csv;charset=utf-8;base64,$encoded', '_blank');
  } catch (_) {
    // Popup blockers may suppress tab opening; clipboard copy still succeeded.
  }
  return CsvExportResult(
    success: true,
    message: 'CSV copied to clipboard and prepared for download ($fileName).',
  );
}

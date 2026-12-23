import 'csv_exporter_stub.dart'
    if (dart.library.io) 'csv_exporter_io.dart'
    if (dart.library.js_interop) 'csv_exporter_web.dart' as impl;

/// Outcome of saving or sharing a generated CSV reading export.
class CsvExportResult {
  /// Creates a [CsvExportResult].
  const CsvExportResult({
    required this.success,
    required this.message,
    this.filePath,
  });

  /// Whether saving/sharing completed cleanly.
  final bool success;

  /// User-facing status description.
  final String message;

  /// Written local CSV path when saved on IO platforms.
  final String? filePath;
}

/// Saves and shares MicroGlu reading exports across Android, Desktop, and Web.
class CsvExporter {
  CsvExporter._();

  /// Saves [csvContent] to a `.csv` file (using [fileName]) and opens the
  /// native Android share sheet or triggers browser download where supported.
  static Future<CsvExportResult> exportAndShareCsv({
    required String csvContent,
    required String fileName,
  }) {
    return impl.exportAndShareCsvImpl(
      csvContent: csvContent,
      fileName: fileName,
    );
  }
}

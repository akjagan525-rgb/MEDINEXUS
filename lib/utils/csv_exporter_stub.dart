import 'csv_exporter.dart';

/// Fallback stub CSV exporter when neither `dart:io` nor web is active.
Future<CsvExportResult> exportAndShareCsvImpl({
  required String csvContent,
  required String fileName,
}) async {
  return const CsvExportResult(
    success: false,
    message: 'Direct file export is unavailable on this runtime; copy CSV instead.',
  );
}

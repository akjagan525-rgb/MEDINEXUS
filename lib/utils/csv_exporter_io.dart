import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'csv_exporter.dart';

const MethodChannel _csvShareChannel =
    MethodChannel('com.microglu.microglu_app/csv_export');

/// IO (Android / Desktop) CSV exporter saving into app documents/exports and
/// invoking Android `FileProvider` share chooser on Android devices.
Future<CsvExportResult> exportAndShareCsvImpl({
  required String csvContent,
  required String fileName,
}) async {
  try {
    final docsDir = await getApplicationDocumentsDirectory();
    final exportDir = Directory(p.join(docsDir.path, 'exports'));
    if (!exportDir.existsSync()) {
      await exportDir.create(recursive: true);
    }

    final filePath = p.join(exportDir.path, fileName);
    final file = File(filePath);
    await file.writeAsString(csvContent, flush: true);

    if (defaultTargetPlatform == TargetPlatform.android) {
      await _csvShareChannel.invokeMethod<void>('shareCsvFile', <String, Object>{
        'filePath': filePath,
        'subject': 'MEDINEXUS Sweat Biosensor Readings',
      });
      return CsvExportResult(
        success: true,
        filePath: filePath,
        message: 'Saved CSV and opened Android Share Sheet ($fileName).',
      );
    }

    return CsvExportResult(
      success: true,
      filePath: filePath,
      message: 'CSV saved locally to $filePath',
    );
  } catch (e) {
    return CsvExportResult(
      success: false,
      message: 'Failed to export CSV file cleanly: $e',
    );
  }
}

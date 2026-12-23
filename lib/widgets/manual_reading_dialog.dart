import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../config/app_config.dart';
import '../providers/sensor_provider.dart';

/// Opens a validated manual reading entry dialog and saves the record as `MANUAL`.
Future<void> showAddManualReadingDialog(BuildContext context) async {
  final sensor = context.read<SensorProvider>();
  final messenger = ScaffoldMessenger.of(context);
  final result = await showDialog<_ManualReadingInput>(
    context: context,
    builder: (_) => _AddManualReadingDialog(unit: sensor.activeDisplayUnit),
  );
  if (result == null) return;

  final reading = await sensor.addManualReading(
    value: result.value,
    timestamp: result.timestamp,
  );
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        'Saved manual reading: ${reading.sensorValue.toStringAsFixed(2)} ${reading.unit} (MANUAL).',
      ),
    ),
  );
}

class _ManualReadingInput {
  const _ManualReadingInput({
    required this.value,
    required this.timestamp,
  });

  final double value;
  final DateTime timestamp;
}

class _AddManualReadingDialog extends StatefulWidget {
  const _AddManualReadingDialog({required this.unit});

  final String unit;

  @override
  State<_AddManualReadingDialog> createState() =>
      _AddManualReadingDialogState();
}

class _AddManualReadingDialogState extends State<_AddManualReadingDialog> {
  final TextEditingController _valueController = TextEditingController();
  late DateTime _selectedDate;
  late TimeOfDay _selectedTime;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedDate = DateTime(now.year, now.month, now.day);
    _selectedTime = TimeOfDay.fromDateTime(now);
  }

  @override
  void dispose() {
    _valueController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2024),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null) {
      setState(() => _selectedDate = picked);
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _selectedTime,
    );
    if (picked != null) {
      setState(() => _selectedTime = picked);
    }
  }

  void _submit() {
    final raw = _valueController.text.trim();
    if (raw.isEmpty) {
      setState(() => _validationError = 'Please enter a reading value.');
      return;
    }
    final parsed = double.tryParse(raw);
    if (parsed == null || !parsed.isFinite) {
      setState(
        () => _validationError = 'Reading must be a valid numeric value.',
      );
      return;
    }
    if (parsed < 0) {
      setState(() => _validationError = 'Negative values are not allowed.');
      return;
    }

    final combined = DateTime(
      _selectedDate.year,
      _selectedDate.month,
      _selectedDate.day,
      _selectedTime.hour,
      _selectedTime.minute,
    );
    Navigator.of(context).pop(
      _ManualReadingInput(value: parsed, timestamp: combined),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dateText = DateFormat('dd MMM yyyy').format(_selectedDate);
    final timeText = _selectedTime.format(context);

    return AlertDialog(
      title: const Text('Add Manual Reading'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _valueController,
                autofocus: true,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Reading Value (${widget.unit})',
                  hintText: 'e.g. 125.0',
                  errorText: _validationError,
                  prefixIcon: const Icon(Icons.edit_note),
                ),
                onChanged: (_) {
                  if (_validationError != null) {
                    setState(() => _validationError = null);
                  }
                },
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickDate,
                      icon: const Icon(Icons.calendar_today, size: 16),
                      label: Text('Date: $dateText'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickTime,
                      icon: const Icon(Icons.access_time, size: 16),
                      label: Text('Time: $timeText'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Text(
                'Saved with source MANUAL and checked immediately against configured lower and upper limits.',
                style: TextStyle(fontSize: 12, color: AppConfig.mutedText),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _submit,
          icon: const Icon(Icons.check, size: 18),
          label: const Text('Save'),
        ),
      ],
    );
  }
}

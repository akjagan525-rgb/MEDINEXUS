import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:microglu_app/main.dart';
import 'package:microglu_app/screens/dashboard_screen.dart';
import 'package:microglu_app/screens/history_screen.dart';
import 'package:microglu_app/screens/live_monitoring_screen.dart';
import 'package:microglu_app/screens/settings_screen.dart';
import 'package:microglu_app/services/ble_service.dart';
import 'package:microglu_app/services/classic_bluetooth_service.dart';
import 'package:microglu_app/services/database_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  Future<void> pumpMicroGluAtWidth(
    WidgetTester tester,
    double width, {
    double height = 900,
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final db = DatabaseService(
      databasePathOverride: inMemoryDatabasePath,
      databaseFactoryOverride: databaseFactoryFfiNoIsolate,
    );
    final ble = BleService(enablePlatformStreams: false);
    final classic = ClassicBluetoothService(enablePlatformEvents: false);

    await tester.pumpWidget(
      MicroGluApp(
        databaseService: db,
        bleService: ble,
        classicBluetoothService: classic,
        splashDuration: const Duration(milliseconds: 100),
      ),
    );

    expect(find.text('MEDINEXUS'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 250));
  }

  testWidgets('Desktop 1440px renders fixed navy sidebar and all 5 views',
      (WidgetTester tester) async {
    await pumpMicroGluAtWidth(tester, 1440);

    // Fixed sidebar items visible simultaneously on Desktop 1440px.
    expect(find.text('PLATFORM'), findsOneWidget);
    expect(find.text('MEDINEXUS Dashboard'), findsOneWidget);
    expect(find.text('Welcome to MEDINEXUS'), findsOneWidget);
    expect(
      find.text('MEDINEXUS – Smart Sweat-Based Glucose Monitoring System'),
      findsWidgets,
    );
    expect(find.textContaining('Submodule 3'), findsNothing);
    expect(find.textContaining('DEMO DATA'), findsNothing);
    expect(find.text('Add Manual Reading'), findsOneWidget);
    expect(find.text('Latest Reading'), findsOneWidget);
    expect(find.text('Highest / Lowest'), findsOneWidget);
    expect(find.text('Average Reading'), findsWidgets);
    expect(find.text('Lower / Upper Limits'), findsOneWidget);
    expect(find.text('READING WITHIN CONFIGURED RANGE'), findsOneWidget);
    // Removed from Dashboard UI cleanly while keeping background scheduling active.
    expect(
      find.textContaining('Automatic Hourly Collection'),
      findsNothing,
    );
    expect(
      find.textContaining('Scheduled BLE Collection'),
      findsNothing,
    );
    expect(find.text('Next Reading Countdown'), findsNothing);

    // Pause Old Data playback, then test Add Manual Reading validation + High Reading Alert.
    await tester.tap(find.text('Pause'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add Manual Reading'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.text('Please enter a reading value.'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, '-5');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.text('Negative values are not allowed.'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, '175');
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.text('HIGH READING DETECTED'), findsOneWidget);
    expect(find.text('Acknowledge'), findsWidgets);

    await tester.tap(find.text('Acknowledge').first);
    await tester.pumpAndSettle();

    final dashScroll = find
        .descendant(
          of: find.byType(DashboardScreen),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.textContaining('experimental sweat-sensing research prototype'),
      300,
      scrollable: dashScroll,
    );
    expect(find.text('Live Monitoring'), findsWidgets);
    expect(find.text('History Storage Interval'), findsOneWidget);
    expect(find.text('Current Period Buffer'), findsOneWidget);
    expect(find.text('Latest OLD DATA'), findsOneWidget);
    expect(find.text('Latest BLE HARDWARE'), findsOneWidget);
    expect(find.textContaining('Next '), findsWidgets);
    expect(
      find.textContaining('experimental sweat-sensing research prototype'),
      findsOneWidget,
    );

    // Navigate via Sidebar: Live Monitoring -> resume & test Start/Stop Monitoring.
    await tester.tap(find.text('Live Monitoring').first);
    await tester.pumpAndSettle();
    expect(find.text('Start Monitoring'), findsOneWidget);
    expect(find.text('Measurement Interval'), findsOneWidget);
    await tester.tap(find.text('Start Monitoring'));
    await tester.pump();
    expect(find.text('Stop Monitoring'), findsOneWidget);
    await tester.tap(find.text('Stop Monitoring'));
    await tester.pump();
    expect(find.text('Start Monitoring'), findsOneWidget);

    // Device Connection (single unified BLE connection section).
    await tester.tap(find.text('Device Connection').first);
    await tester.pumpAndSettle();
    expect(find.text('MEDINEXUS Bluetooth Connection'), findsOneWidget);
    expect(find.text('Scan BLE Devices'), findsOneWidget);
    expect(find.text('Device & GATT Contract Inspector'), findsOneWidget);
    expect(find.text('Bluetooth Environment Diagnostics'), findsOneWidget);
    expect(find.text('Live BLE Communication Logs'), findsOneWidget);
    expect(find.text('Not Subscribed'), findsOneWidget);
    expect(find.text('Classic Bluetooth (APK Only)'), findsNothing);

    // History -> renders DataTable, 4 source filters, and Alert History on 1440px desktop.
    await tester.tap(find.text('History').first);
    await tester.pumpAndSettle();
    expect(find.text('All readings'), findsWidgets);
    expect(find.text('Old data'), findsWidgets);
    expect(find.text('Manual readings'), findsWidgets);
    expect(find.text('BLE hardware readings'), findsWidgets);
    expect(find.text('Export CSV'), findsOneWidget);

    final historyScroll = find
        .descendant(
          of: find.byType(HistoryScreen),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.byType(DataTable),
      300,
      scrollable: historyScroll,
    );
    expect(find.byType(DataTable), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('Alert History ('),
      300,
      scrollable: historyScroll,
    );
    expect(find.textContaining('Alert History ('), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('Missed Hourly Intervals'),
      300,
      scrollable: historyScroll,
    );
    expect(find.textContaining('Missed Hourly Intervals'), findsOneWidget);

    // Settings (no submodule/team internal credits; Sensor Reading Interval present).
    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();
    expect(find.text('PROVISIONAL'), findsOneWidget);
    expect(find.text('Reading Range & Alerts'), findsOneWidget);
    expect(find.text('Database Storage Interval'), findsNothing);
    expect(find.text('History Storage Interval'), findsOneWidget);
    expect(
      find.text('Live Sensor Monitoring: Fixed 3 Minutes (180s)'),
      findsOneWidget,
    );
    expect(find.textContaining('Stale Data Timeout'), findsNothing);
    expect(find.text('30 min (1800s)'), findsOneWidget);
    expect(find.text('1 hr (3600s)'), findsOneWidget);
    expect(find.text('1 hr 30 min (5400s)'), findsOneWidget);
    expect(find.text('2 hrs (7200s)'), findsOneWidget);
    expect(find.text('About MEDINEXUS'), findsOneWidget);
    expect(find.text('Complete Team Project'), findsWidgets);
    expect(find.textContaining('Submodule 3'), findsNothing);
    expect(find.text('Jagan Kishor A K & Mithish S'), findsNothing);

    expect(tester.takeException(), isNull);
  });

  testWidgets('Laptop 1366px renders clean SaaS layout with zero overflows',
      (WidgetTester tester) async {
    await pumpMicroGluAtWidth(tester, 1366, height: 768);

    expect(find.text('PLATFORM'), findsOneWidget);
    expect(find.text('MEDINEXUS Dashboard'), findsOneWidget);

    for (final label in <String>[
      'Live Monitoring',
      'Device Connection',
      'History',
      'Settings',
    ]) {
      await tester.tap(find.text(label).first);
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tablet 768px converts sidebar to drawer cleanly',
      (WidgetTester tester) async {
    await pumpMicroGluAtWidth(tester, 768, height: 1024);

    // Fixed sidebar is hidden on 768px; menu icon opens Drawer.
    expect(find.text('PLATFORM'), findsNothing);
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    expect(find.text('PLATFORM'), findsOneWidget);

    await tester.tap(find.text('Live Monitoring').last);
    await tester.pumpAndSettle();
    expect(
      find.text('Scheduled Storage Summary (1 Hour)'),
      findsOneWidget,
    );
    final tabletMonitorScroll = find
        .descendant(
          of: find.byType(LiveMonitoringScreen),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Live 3-Minute Biosensor Waveform'),
      300,
      scrollable: tabletMonitorScroll,
    );
    expect(find.text('Live 3-Minute Biosensor Waveform'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Mobile 390px renders bottom navigation and cards cleanly',
      (WidgetTester tester) async {
    await pumpMicroGluAtWidth(tester, 390, height: 844);

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('MEDINEXUS Dashboard'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Monitor'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final monitorScroll = find
        .descendant(
          of: find.byType(LiveMonitoringScreen),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Stream & Framing Diagnostics'),
      300,
      scrollable: monitorScroll,
    );
    expect(find.text('Parsing Errors'), findsOneWidget);
    expect(find.text('Storage Errors'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Devices'));
    await tester.pumpAndSettle();
    expect(find.text('MEDINEXUS Bluetooth Connection'), findsOneWidget);
    expect(find.text('Scan BLE Devices'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.byType(DataTable), findsNothing);
    expect(find.text('Reading History & Audit Log'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    final settingsScroll = find
        .descendant(
          of: find.byType(SettingsScreen),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Bluetooth Setup & Troubleshooting'),
      300,
      scrollable: settingsScroll,
    );
    expect(find.text('Bluetooth Setup & Troubleshooting'), findsOneWidget);
    expect(find.textContaining('Submodule'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

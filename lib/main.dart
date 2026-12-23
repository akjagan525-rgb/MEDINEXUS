import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'config/app_config.dart';
import 'providers/ble_provider.dart';
import 'providers/classic_bluetooth_provider.dart';
import 'providers/sensor_provider.dart';
import 'screens/dashboard_screen.dart';
import 'screens/device_connection_screen.dart';
import 'screens/history_screen.dart';
import 'screens/live_monitoring_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/splash_screen.dart';
import 'services/ble_service.dart';
import 'services/classic_bluetooth_service.dart';
import 'services/database_service.dart';
import 'services/sensor_data_service.dart';
import 'widgets/microglu_brand_logo.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MicroGluApp());
}

/// Root MicroGlu Flutter application widget wiring services and providers.
class MicroGluApp extends StatefulWidget {
  /// Creates a [MicroGluApp].
  ///
  /// Optional service overrides allow clean widget testing without physical
  /// BLE hardware.
  const MicroGluApp({
    super.key,
    this.databaseService,
    this.bleService,
    this.classicBluetoothService,
    this.splashDuration = const Duration(milliseconds: 1400),
  });

  /// Optional custom [DatabaseService] (for testing with in-memory FFI DB).
  final DatabaseService? databaseService;

  /// Optional custom [BleService].
  final BleService? bleService;

  /// Optional custom [ClassicBluetoothService].
  final ClassicBluetoothService? classicBluetoothService;

  /// Splash display duration before showing the main navigation shell.
  final Duration splashDuration;

  @override
  State<MicroGluApp> createState() => _MicroGluAppState();
}

class _MicroGluAppState extends State<MicroGluApp> with WidgetsBindingObserver {
  late final DatabaseService _databaseService;
  late final BleService _bleService;
  late final ClassicBluetoothService _classicService;
  late final SensorDataService _sensorDataService;
  late final BleProvider _bleProvider;
  late final ClassicBluetoothProvider _classicProvider;
  late final SensorProvider _sensorProvider;

  bool _showSplash = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _databaseService = widget.databaseService ?? DatabaseService();
    _bleService = widget.bleService ?? BleService();
    _classicService =
        widget.classicBluetoothService ?? ClassicBluetoothService();
    _sensorDataService = SensorDataService(databaseService: _databaseService);
    _bleProvider = BleProvider(bleService: _bleService);
    _classicProvider = ClassicBluetoothProvider(service: _classicService);
    _sensorProvider = SensorProvider(
      sensorDataService: _sensorDataService,
      databaseService: _databaseService,
      bleProvider: _bleProvider,
    );
    unawaited(_sensorProvider.initialize());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_sensorProvider.onAppResumed());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (_bleProvider.isScanning) {
        unawaited(_bleProvider.stopScan());
      }
      if (_classicProvider.isDiscovering) {
        unawaited(_classicProvider.stopDiscovery());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sensorProvider.dispose();
    _bleProvider.dispose();
    _classicProvider.dispose();
    unawaited(_sensorDataService.dispose());
    unawaited(_bleService.dispose());
    unawaited(_classicService.dispose());
    unawaited(_databaseService.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<BleProvider>.value(value: _bleProvider),
        ChangeNotifierProvider<ClassicBluetoothProvider>.value(
          value: _classicProvider,
        ),
        ChangeNotifierProvider<SensorProvider>.value(value: _sensorProvider),
      ],
      child: Consumer<SensorProvider>(
        builder: (context, sensor, _) {
          return MaterialApp(
            title: AppConfig.appIdentity,
            debugShowCheckedModeBanner: false,
            theme: AppConfig.buildTheme(sensor.themeStyle),
            home: _showSplash
                ? SplashScreen(
                    minimumDisplayDuration: widget.splashDuration,
                    onFinished: () {
                      if (mounted) {
                        setState(() => _showSplash = false);
                      }
                    },
                  )
                : const MicroGluShell(),
          );
        },
      ),
    );
  }
}

class _NavDestinationSpec {
  const _NavDestinationSpec({
    required this.sidebarLabel,
    required this.mobileLabel,
    required this.pageTitle,
    required this.pageSubtitle,
    required this.icon,
    required this.selectedIcon,
  });

  final String sidebarLabel;
  final String mobileLabel;
  final String pageTitle;
  final String pageSubtitle;
  final IconData icon;
  final IconData selectedIcon;
}

/// Adaptive healthcare SaaS layout featuring a fixed deep-navy (`#142238`)
/// sidebar on desktop/laptop (`>= 1024px`), a responsive drawer on tablet
/// (`640–1023px`), and drawer + bottom navigation on mobile (`< 640px`).
class MicroGluShell extends StatefulWidget {
  /// Creates a [MicroGluShell].
  const MicroGluShell({super.key});

  @override
  State<MicroGluShell> createState() => _MicroGluShellState();
}

class _MicroGluShellState extends State<MicroGluShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();
  int _selectedIndex = 0;
  int _lastHandledBleAlertId = 0;
  int _lastHandledThresholdAlertId = 0;

  static const List<_NavDestinationSpec> _destinations = <_NavDestinationSpec>[
    _NavDestinationSpec(
      sidebarLabel: 'Dashboard',
      mobileLabel: 'Dashboard',
      pageTitle: 'MEDINEXUS Dashboard',
      pageSubtitle: 'Wearable Sweat Biosensor Overview',
      icon: Icons.dashboard_outlined,
      selectedIcon: Icons.dashboard,
    ),
    _NavDestinationSpec(
      sidebarLabel: 'Live Monitoring',
      mobileLabel: 'Monitor',
      pageTitle: 'Live Monitoring',
      pageSubtitle: 'Real-Time Electrochemical Signal Telemetry',
      icon: Icons.monitor_heart_outlined,
      selectedIcon: Icons.monitor_heart,
    ),
    _NavDestinationSpec(
      sidebarLabel: 'Device Connection',
      mobileLabel: 'Devices',
      pageTitle: 'Device Connection',
      pageSubtitle: 'Bluetooth Low Energy Setup & Connection Status',
      icon: Icons.bluetooth_searching,
      selectedIcon: Icons.bluetooth_connected,
    ),
    _NavDestinationSpec(
      sidebarLabel: 'History',
      mobileLabel: 'History',
      pageTitle: 'Reading History',
      pageSubtitle: 'Readings, Alert History, Filters & CSV Export',
      icon: Icons.history_outlined,
      selectedIcon: Icons.history,
    ),
    _NavDestinationSpec(
      sidebarLabel: 'Settings',
      mobileLabel: 'Settings',
      pageTitle: 'Settings',
      pageSubtitle: 'Reading Range & Alerts, Bluetooth & Preferences',
      icon: Icons.settings_outlined,
      selectedIcon: Icons.settings,
    ),
  ];

  // Consistent tab indices shared across screens:
  // 0: Dashboard, 1: Live Monitoring, 2: Device Connection, 3: History, 4: Settings
  void _selectTab(int index) {
    if (index < 0 || index >= _destinations.length) return;
    setState(() => _selectedIndex = index);
  }

  void _syncAlertNotifications(BleProvider ble, SensorProvider sensor) {
    final bleEventId = ble.connectionAlertEventId;
    if (bleEventId != _lastHandledBleAlertId) {
      _lastHandledBleAlertId = bleEventId;
      final alertType = ble.lastConnectionAlert;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final messenger = _messengerKey.currentState ??
            ScaffoldMessenger.maybeOf(context);
        if (messenger == null) return;
        if (alertType == BleAlertType.unexpectedDisconnect) {
          messenger.hideCurrentSnackBar();
          messenger.showSnackBar(
            const SnackBar(
              backgroundColor: AppConfig.errorRed,
              duration: Duration(seconds: 5),
              content: Text(
                'Device Disconnected! Please check your Bluetooth connection.',
              ),
            ),
          );
        } else if (alertType == BleAlertType.reconnected) {
          messenger.hideCurrentSnackBar();
          messenger.showSnackBar(
            const SnackBar(
              backgroundColor: AppConfig.liveGreen,
              duration: Duration(seconds: 4),
              content: Text(
                'Bluetooth Reconnected! MEDINEXUS connection restored.',
              ),
            ),
          );
        }
      });
    }

    final thresholdEventId = sensor.thresholdAlertEventId;
    if (thresholdEventId != _lastHandledThresholdAlertId) {
      _lastHandledThresholdAlertId = thresholdEventId;
      final message = sensor.lastTriggeredThresholdAlertMessage;
      if (message != null && message.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final messenger = _messengerKey.currentState ??
              ScaffoldMessenger.maybeOf(context);
          if (messenger == null) return;
          messenger.hideCurrentSnackBar();
          messenger.showSnackBar(
            SnackBar(
              backgroundColor: AppConfig.errorRed,
              duration: const Duration(seconds: 5),
              content: Text(message),
            ),
          );
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ble = context.watch<BleProvider>();
    final sensor = context.watch<SensorProvider>();
    _syncAlertNotifications(ble, sensor);

    final screens = <Widget>[
      DashboardScreen(onNavigateToTab: _selectTab),
      LiveMonitoringScreen(onOpenDevicesTab: () => _selectTab(2)),
      const DeviceConnectionScreen(),
      const HistoryScreen(),
      const SettingsScreen(),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 1024;
        final isMobile = constraints.maxWidth < 640;
        final currentSpec = _destinations[_selectedIndex];

        final sidebar = _NavySidebar(
          selectedIndex: _selectedIndex,
          isConnected: ble.isConnected,
          isDemoMode: sensor.isDemoMode,
          isMonitoringPaused: sensor.isMonitoringPaused,
          activeDeviceName: ble.activeDevice?.displayName,
          onSelect: (idx) {
            _selectTab(idx);
            if (!isDesktop && (_scaffoldKey.currentState?.isDrawerOpen ?? false)) {
              Navigator.of(context).pop();
            }
          },
        );

        final mainContent = Column(
          children: [
            _TopHeaderBar(
              title: currentSpec.pageTitle,
              subtitle: currentSpec.pageSubtitle,
              showMenuButton: !isDesktop,
              isCompact: isMobile,
              userName: sensor.userName,
              isConnected: ble.isConnected,
              isDemoMode: sensor.isDemoMode,
              isDataStale: sensor.isDataStale,
              onMenuPressed: () => _scaffoldKey.currentState?.openDrawer(),
              onStatusPressed: () => _selectTab(2),
              onProfilePressed: () => _selectTab(4),
            ),
            const Divider(height: 1),
            if (ble.isUnexpectedlyDisconnected)
              _GlobalAlertBanner(
                backgroundColor: AppConfig.errorRedBg,
                borderColor: AppConfig.errorRed.withValues(alpha: 0.35),
                foregroundColor: AppConfig.errorRed,
                icon: Icons.bluetooth_disabled,
                message:
                    'Device Disconnected! Please check your Bluetooth connection.',
                actionLabel: 'Check Devices',
                onAction: () => _selectTab(2),
                onDismiss: ble.dismissUnexpectedDisconnectAlert,
              ),
            if (sensor.thresholdAlertLevel != ThresholdAlertLevel.normal &&
                sensor.activeThresholdAlertMessage != null)
              _GlobalAlertBanner(
                backgroundColor:
                    sensor.thresholdAlertLevel == ThresholdAlertLevel.high
                        ? AppConfig.demoAmberBg
                        : AppConfig.errorRedBg,
                borderColor:
                    (sensor.thresholdAlertLevel == ThresholdAlertLevel.high
                            ? AppConfig.demoAmber
                            : AppConfig.errorRed)
                        .withValues(alpha: 0.35),
                foregroundColor:
                    sensor.thresholdAlertLevel == ThresholdAlertLevel.high
                        ? AppConfig.demoAmber
                        : AppConfig.errorRed,
                icon: Icons.warning_amber_rounded,
                message: sensor.activeThresholdAlertMessage!,
                actionLabel: sensor.isAlarmPlaying ? 'Stop Alarm' : 'Thresholds',
                onAction: sensor.isAlarmPlaying
                    ? sensor.stopAlarm
                    : () => _selectTab(4),
                secondaryActionLabel:
                    sensor.isAlertAcknowledged ? null : 'Acknowledge',
                onSecondaryAction:
                    sensor.isAlertAcknowledged ? null : sensor.acknowledgeAlert,
              ),
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1280),
                  child: TweenAnimationBuilder<double>(
                    key: ValueKey<int>(_selectedIndex),
                    tween: Tween<double>(begin: 0.92, end: 1.0),
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOut,
                    builder: (context, opacity, child) {
                      return Opacity(opacity: opacity, child: child);
                    },
                    child: IndexedStack(
                      index: _selectedIndex,
                      children: screens,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );

        return ScaffoldMessenger(
          key: _messengerKey,
          child: Scaffold(
            key: _scaffoldKey,
          drawer: isDesktop
              ? null
              : Drawer(
                  width: 264,
                  backgroundColor: AppConfig.sidebarNavy,
                  child: SafeArea(child: sidebar),
                ),
          body: Row(
            children: [
              if (isDesktop)
                SizedBox(
                  width: 256,
                  child: Material(
                    color: AppConfig.sidebarNavy,
                    child: SafeArea(child: sidebar),
                  ),
                ),
              Expanded(child: SafeArea(child: mainContent)),
            ],
          ),
          bottomNavigationBar: isMobile
              ? Container(
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: AppConfig.borderTint)),
                  ),
                  child: NavigationBar(
                    selectedIndex: _selectedIndex,
                    onDestinationSelected: _selectTab,
                    destinations: _destinations
                        .map(
                          (d) => NavigationDestination(
                            icon: Icon(d.icon),
                            selectedIcon: Icon(d.selectedIcon),
                            label: d.mobileLabel,
                          ),
                        )
                        .toList(),
                  ),
                )
              : null,
          ),
        );
      },
    );
  }
}

class _GlobalAlertBanner extends StatelessWidget {
  const _GlobalAlertBanner({
    required this.backgroundColor,
    required this.borderColor,
    required this.foregroundColor,
    required this.icon,
    required this.message,
    this.actionLabel,
    this.onAction,
    this.secondaryActionLabel,
    this.onSecondaryAction,
    this.onDismiss,
  });

  final Color backgroundColor;
  final Color borderColor;
  final Color foregroundColor;
  final IconData icon;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? secondaryActionLabel;
  final VoidCallback? onSecondaryAction;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: backgroundColor,
        border: Border(bottom: BorderSide(color: borderColor)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(icon, size: 18, color: foregroundColor),
              Text(
                message,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: foregroundColor,
                ),
              ),
              if (actionLabel != null && onAction != null)
                TextButton(
                  onPressed: onAction,
                  style: TextButton.styleFrom(
                    foregroundColor: foregroundColor,
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(actionLabel!),
                ),
              if (secondaryActionLabel != null && onSecondaryAction != null)
                OutlinedButton(
                  onPressed: onSecondaryAction,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: foregroundColor,
                    side: BorderSide(color: borderColor),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(secondaryActionLabel!),
                ),
              if (onDismiss != null)
                IconButton(
                  tooltip: 'Dismiss alert',
                  onPressed: onDismiss,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.close, size: 16, color: foregroundColor),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavySidebar extends StatelessWidget {
  const _NavySidebar({
    required this.selectedIndex,
    required this.isConnected,
    required this.isDemoMode,
    required this.isMonitoringPaused,
    required this.onSelect,
    this.activeDeviceName,
  });

  final int selectedIndex;
  final bool isConnected;
  final bool isDemoMode;
  final bool isMonitoringPaused;
  final String? activeDeviceName;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final statusLabel = isConnected
        ? 'BLE HARDWARE Connected'
        : (isDemoMode ? 'OLD DATA Active' : 'Disconnected');
    final statusColor = isConnected
        ? AppConfig.primaryTeal
        : (isDemoMode ? const Color(0xFFF59E0B) : const Color(0xFF94A3B8));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 22, 20, 18),
          child: Row(
            children: [
              MicroGluBrandLogo(size: 40, borderRadius: 11),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppConfig.appName,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                    Text(
                      'Smart Sweat Monitoring',
                      style: TextStyle(
                        color: Color(0xFF94A3B8),
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(color: Color(0xFF243856), height: 1),
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Text(
            'PLATFORM',
            style: TextStyle(
              color: Color(0xFF7B90AC),
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.0,
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: _MicroGluShellState._destinations.length,
            itemBuilder: (context, index) {
              final item = _MicroGluShellState._destinations[index];
              final selected = index == selectedIndex;
              return _SidebarNavItem(
                label: item.sidebarLabel,
                icon: selected ? item.selectedIcon : item.icon,
                selected: selected,
                onTap: () => onSelect(index),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(14),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF1B2D47),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF284063)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        statusLabel,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  isConnected
                      ? (activeDeviceName ?? 'MICROGLU_ESP32')
                      : 'Smart Sweat Biosensor',
                  style: const TextStyle(
                    color: Color(0xFF94A3B8),
                    fontSize: 11,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SidebarNavItem extends StatefulWidget {
  const _SidebarNavItem({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_SidebarNavItem> createState() => _SidebarNavItemState();
}

class _SidebarNavItemState extends State<_SidebarNavItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bgColor = widget.selected
        ? AppConfig.sidebarNavyActive
        : (_hovered ? AppConfig.sidebarNavyHover : Colors.transparent);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Material(
          color: bgColor,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: widget.onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: widget.selected
                    ? Border.all(
                        color: AppConfig.primaryTeal.withValues(alpha: 0.45),
                      )
                    : null,
              ),
              child: Row(
                children: [
                  Icon(
                    widget.icon,
                    size: 19,
                    color: widget.selected
                        ? AppConfig.primaryTeal
                        : const Color(0xFFB6C5D8),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      widget.label,
                      style: TextStyle(
                        color: widget.selected
                            ? Colors.white
                            : const Color(0xFFD5E0EE),
                        fontSize: 13.5,
                        fontWeight:
                            widget.selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (widget.selected)
                    Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                        color: AppConfig.primaryTeal,
                        shape: BoxShape.circle,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopHeaderBar extends StatelessWidget {
  const _TopHeaderBar({
    required this.title,
    required this.subtitle,
    required this.showMenuButton,
    required this.isCompact,
    required this.userName,
    required this.isConnected,
    required this.isDemoMode,
    required this.isDataStale,
    required this.onMenuPressed,
    required this.onStatusPressed,
    required this.onProfilePressed,
  });

  final String title;
  final String subtitle;
  final bool showMenuButton;
  final bool isCompact;
  final String userName;
  final bool isConnected;
  final bool isDemoMode;
  final bool isDataStale;
  final VoidCallback onMenuPressed;
  final VoidCallback onStatusPressed;
  final VoidCallback onProfilePressed;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 68,
      color: AppConfig.primaryBackground,
      padding: EdgeInsets.symmetric(horizontal: isCompact ? 12 : 24),
      child: Row(
        children: [
          if (showMenuButton) ...[
            IconButton(
              tooltip: 'Open navigation menu',
              onPressed: onMenuPressed,
              icon: const Icon(Icons.menu, color: AppConfig.darkNavyText),
            ),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: isCompact ? 16.5 : 19,
                    fontWeight: FontWeight.w800,
                    color: AppConfig.darkNavyText,
                    letterSpacing: -0.3,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (!isCompact)
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppConfig.mutedText,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          if (isDataStale && !isCompact) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppConfig.errorRedBg,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: AppConfig.errorRed.withValues(alpha: 0.3),
                ),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 14,
                    color: AppConfig.errorRed,
                  ),
                  SizedBox(width: 5),
                  Text(
                    'STALE',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppConfig.errorRed,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
          ],
          _HeaderStatusPill(
            isConnected: isConnected,
            isDemoMode: isDemoMode,
            onTap: onStatusPressed,
          ),
          const SizedBox(width: 10),
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: onProfilePressed,
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: isCompact ? 8 : 12,
                vertical: 6,
              ),
              decoration: BoxDecoration(
                color: AppConfig.subtleCardBg,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppConfig.borderTint),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircleAvatar(
                    radius: 12,
                    backgroundColor: AppConfig.sidebarNavy,
                    child: Icon(
                      Icons.person,
                      size: 14,
                      color: Colors.white,
                    ),
                  ),
                  if (!isCompact) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 130),
                      child: Text(
                        userName,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppConfig.darkNavyText,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeaderStatusPill extends StatelessWidget {
  const _HeaderStatusPill({
    required this.isConnected,
    required this.isDemoMode,
    required this.onTap,
  });

  final bool isConnected;
  final bool isDemoMode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color fg;
    final Color bg;
    final IconData icon;
    final String label;

    if (isConnected) {
      fg = AppConfig.primaryTeal;
      bg = AppConfig.liveGreenBg;
      icon = Icons.bluetooth_connected;
      label = 'BLE HARDWARE';
    } else if (isDemoMode) {
      fg = AppConfig.demoAmber;
      bg = AppConfig.demoAmberBg;
      icon = Icons.history_toggle_off;
      label = 'OLD DATA';
    } else {
      fg = AppConfig.mutedText;
      bg = AppConfig.subtleCardBg;
      icon = Icons.bluetooth_disabled;
      label = 'OFFLINE';
    }

    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: fg.withValues(alpha: 0.30)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: fg),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

/// Supported light medical-tech interface presets configurable in Settings.
enum MicroGluThemeStyle {
  clinicalWhite('Clinical White', 'Crisp white canvas with subtle #F7FAFC cards'),
  softSlate('Soft Clinical Slate', 'Soft slate workspace with elevated white cards');

  const MicroGluThemeStyle(this.label, this.description);

  /// User-facing label shown in Settings.
  final String label;

  /// Brief visual description.
  final String description;
}

/// Configurable ESP32 sensor measurement intervals selectable in Settings.
enum SensorReadingInterval {
  thirtyMinutes(
    seconds: 1800,
    shortLabel: '30 min',
    label: '30 Minutes',
  ),
  oneHour(
    seconds: 3600,
    shortLabel: '1 hr',
    label: '1 Hour',
  ),
  oneHourThirtyMinutes(
    seconds: 5400,
    shortLabel: '1 hr 30 min',
    label: '1 Hour 30 Minutes',
  ),
  twoHours(
    seconds: 7200,
    shortLabel: '2 hrs',
    label: '2 Hours',
  );

  const SensorReadingInterval({
    required this.seconds,
    required this.shortLabel,
    required this.label,
  });

  /// Interval duration in seconds (`1800`, `3600`, `5400`, or `7200`).
  final int seconds;

  /// Compact button label shown in Settings (`30 min`, `1 hr`, `1 hr 30 min`, `2 hrs`).
  final String shortLabel;

  /// Full human-readable label.
  final String label;

  /// Interval as a Dart [Duration].
  Duration get duration => Duration(seconds: seconds);

  /// Resolves an interval from persisted or firmware-reported [seconds],
  /// defaulting to [SensorReadingInterval.oneHour].
  static SensorReadingInterval fromSeconds(int? seconds) {
    for (final value in SensorReadingInterval.values) {
      if (value.seconds == seconds) return value;
    }
    return SensorReadingInterval.oneHour;
  }
}

/// Application-wide constants, limits, and medical IoT SaaS Material 3 styling.
class AppConfig {
  AppConfig._();

  /// Display name of the application.
  static const String appName = 'MEDINEXUS';

  /// Full system identity shown across splash, dashboard, and about views.
  static const String appIdentity =
      'MEDINEXUS – Smart Sweat-Based Glucose Monitoring System';

  /// Short subtitle displayed on the splash screen and sidebar branding.
  static const String appTagline = 'Smart Sweat-Based Glucose Monitoring System';

  /// Complete team project attribution shown in About views.
  static const String projectAttribution = 'Complete Team Project';

  /// Semantic application version displayed in Settings.
  static const String appVersion = '1.2.0';

  /// Default sampling profile label in user settings.
  static const String defaultStudyProfileId = 'Personal Sweat Profile';

  /// Initial example lower reading limit (not medically validated).
  static const double defaultLowerThreshold = 100.0;

  /// Initial example upper reading limit (not medically validated).
  static const double defaultUpperThreshold = 150.0;

  /// Minimum configurable reading limit bound.
  static const double minConfigurableThreshold = 0.0;

  /// Maximum configurable reading limit bound.
  static const double maxConfigurableThreshold = 1000.0;

  /// SQLite database file name inside the app databases directory.
  static const String databaseName = 'microglu_readings.db';

  /// SQLite schema version (`5` adds `window_start_ms` & `window_start_iso` for start/end summary bounds).
  static const int databaseVersion = 5;

  /// Fixed 3-minute (`180 s`) sensor measurement interval for ESP32 and OLD DATA
  /// live telemetry. Independent of the History storage interval.
  static const Duration fixedSensorMeasurementInterval = Duration(minutes: 3);

  /// Default official database storage interval (`1 Hour` / `3600 s`).
  static const SensorReadingInterval defaultSensorReadingInterval =
      SensorReadingInterval.oneHour;

  /// Legacy alias kept for compatibility (`1 Hour` default).
  static const Duration hourlyCollectionInterval = Duration(hours: 1);

  /// Communication delay grace (seconds) allowed after a scheduled 3-minute
  /// measurement time before flagging missing/overdue data.
  static const int scheduledCommunicationGraceSeconds = 30;

  /// Maximum number of points retained in the live in-memory chart window.
  static const int maxLiveChartPoints = 80;

  /// Fixed `OLD DATA` live sample generation interval (`3 Minutes` / `180 s`).
  /// Live UI updates every 3 minutes while SQLite saves only 1 summary per
  /// configured History storage interval (`30m`, `1h`, `1h30m`, or `2h`).
  static const Duration oldDataSamplingInterval = Duration(minutes: 3);

  /// Kept as alias for any existing caller referencing demo interval.
  static const Duration demoSamplingInterval = oldDataSamplingInterval;

  /// Default timeout (seconds) after which live data is flagged stale if no
  /// new packet arrives.
  static const int defaultStaleDataTimeoutSeconds = 10;

  /// Minimum configurable stale-data timeout (seconds).
  static const int minStaleDataTimeoutSeconds = 4;

  /// Maximum configurable stale-data timeout (seconds).
  static const int maxStaleDataTimeoutSeconds = 120;

  /// Default unit label when hardware reports uncalibrated raw sensor output.
  static const String defaultRawUnit = 'sensor units';

  /// Default user profile name before customization.
  static const String defaultUserName = 'User';

  /// Mandatory non-clinical safety notice for experimental biosensor output.
  static const String nonClinicalNotice =
      'MEDINEXUS is an experimental sweat-sensing research prototype. Sensor '
      'readings are not clinically validated blood glucose measurements and '
      'must not be used for medical diagnosis or treatment decisions.';

  // Medical IoT SaaS Design System Palette
  static const Color primaryBackground = Color(0xFFFFFFFF);
  static const Color sidebarNavy = Color(0xFF142238);
  static const Color sidebarNavyHover = Color(0xFF1C2F4C);
  static const Color sidebarNavyActive = Color(0xFF21385A);
  static const Color primaryTeal = Color(0xFF0DAB96);
  static const Color secondaryBlue = Color(0xFF4779B8);
  static const Color subtleCardBg = Color(0xFFF7FAFC);
  static const Color darkNavyText = Color(0xFF142238);
  static const Color mutedText = Color(0xFF5D6F85);
  static const Color borderTint = Color(0xFFE2E8F0);

  // Semantic aliases preserved for existing widget compatibility
  static const Color primaryBlue = secondaryBlue;
  static const Color deepBlue = sidebarNavy;
  static const Color accentCyan = secondaryBlue;
  static const Color accentTeal = primaryTeal;
  static const Color surfaceBackground = primaryBackground;
  static const Color cardSurface = subtleCardBg;

  // Semantic Status Tokens
  static const Color demoAmber = Color(0xFFB45309);
  static const Color demoAmberBg = Color(0xFFFFFBEB);
  static const Color liveGreen = Color(0xFF0A8F7E);
  static const Color liveGreenBg = Color(0xFFEAFBF8);
  static const Color errorRed = Color(0xFFB91C1C);
  static const Color errorRedBg = Color(0xFFFEF2F2);

  /// Standard card border radius across the dashboard (`14–18px`).
  static const double cardRadius = 16;

  /// Preferred modern typography family stack (`Inter` primary).
  static const String fontFamily = 'Inter';
  static const List<String> fontFallback = <String>[
    'Inter',
    'Segoe UI',
    'Roboto',
    'sans-serif',
  ];

  /// Builds the Material 3 healthcare SaaS theme for MicroGlu.
  static ThemeData buildTheme([
    MicroGluThemeStyle style = MicroGluThemeStyle.clinicalWhite,
  ]) {
    final isClinicalWhite = style == MicroGluThemeStyle.clinicalWhite;
    final scaffoldBg = isClinicalWhite ? primaryBackground : subtleCardBg;
    final cardColor = isClinicalWhite ? subtleCardBg : primaryBackground;

    final colorScheme = ColorScheme.fromSeed(
      seedColor: primaryTeal,
      brightness: Brightness.light,
      primary: primaryTeal,
      secondary: secondaryBlue,
      tertiary: sidebarNavy,
      surface: cardColor,
      onSurface: darkNavyText,
    );

    const baseTextTheme = TextTheme(
      headlineLarge: TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFallback,
        fontWeight: FontWeight.w800,
        color: darkNavyText,
        letterSpacing: -0.6,
      ),
      headlineMedium: TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFallback,
        fontWeight: FontWeight.w800,
        color: darkNavyText,
        letterSpacing: -0.4,
      ),
      titleLarge: TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFallback,
        fontWeight: FontWeight.w700,
        color: darkNavyText,
      ),
      titleMedium: TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFallback,
        fontWeight: FontWeight.w700,
        color: darkNavyText,
      ),
      bodyLarge: TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFallback,
        color: darkNavyText,
      ),
      bodyMedium: TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFallback,
        color: darkNavyText,
      ),
      bodySmall: TextStyle(
        fontFamily: fontFamily,
        fontFamilyFallback: fontFallback,
        color: mutedText,
      ),
    );

    return ThemeData(
      useMaterial3: true,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFallback,
      textTheme: baseTextTheme,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: scaffoldBg,
      dividerTheme: const DividerThemeData(
        color: borderTint,
        thickness: 1,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: primaryBackground,
        foregroundColor: darkNavyText,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: cardColor,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(cardRadius),
          side: const BorderSide(color: borderTint),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primaryTeal,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: darkNavyText,
          side: const BorderSide(color: borderTint),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
          ),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: primaryBackground,
        indicatorColor: primaryTeal.withValues(alpha: 0.14),
        elevation: 0,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const IconThemeData(color: primaryTeal);
          }
          return const IconThemeData(color: mutedText);
        }),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: primaryBackground,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: borderTint),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: borderTint),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: primaryTeal, width: 1.6),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: sidebarNavy,
        contentTextStyle: const TextStyle(color: Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }
}

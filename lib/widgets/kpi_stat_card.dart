import 'package:flutter/material.dart';

import '../config/app_config.dart';
import 'app_surface_card.dart';

/// Consistent KPI summary card used on Dashboard and Overview grids.
class KpiStatCard extends StatelessWidget {
  /// Creates a [KpiStatCard].
  const KpiStatCard({
    super.key,
    required this.label,
    required this.value,
    required this.subtitle,
    required this.icon,
    this.accentColor = AppConfig.primaryTeal,
    this.badgeText,
    this.badgeColor,
    this.badgeBgColor,
    this.onTap,
  });

  /// Short uppercase/slate metric label.
  final String label;

  /// Primary KPI value readout.
  final String value;

  /// Secondary contextual caption below [value].
  final String subtitle;

  /// Leading icon inside tinted pill.
  final IconData icon;

  /// Icon tint color.
  final Color accentColor;

  /// Optional top-right status chip text.
  final String? badgeText;

  /// Optional chip foreground color.
  final Color? badgeColor;

  /// Optional chip background color.
  final Color? badgeBgColor;

  /// Optional click navigation callback.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return AppSurfaceCard(
      onTap: onTap,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: accentColor),
              ),
              const Spacer(),
              if (badgeText != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: badgeBgColor ?? accentColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    badgeText!,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: badgeColor ?? accentColor,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppConfig.mutedText,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppConfig.darkNavyText,
                  letterSpacing: -0.3,
                ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: const TextStyle(
              fontSize: 11.5,
              color: AppConfig.mutedText,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

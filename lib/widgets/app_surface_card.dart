import 'package:flutter/material.dart';

import '../config/app_config.dart';

/// Reusable healthcare SaaS container with rounded corners (`16px`), thin
/// subtle border, gentle shadow, and optional desktop hover feedback.
class AppSurfaceCard extends StatefulWidget {
  /// Creates an [AppSurfaceCard].
  const AppSurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.margin = EdgeInsets.zero,
    this.backgroundColor,
    this.borderColor,
    this.radius = AppConfig.cardRadius,
    this.onTap,
  });

  /// Inner card content.
  final Widget child;

  /// Inner padding around [child].
  final EdgeInsetsGeometry padding;

  /// Outer margin around the card.
  final EdgeInsetsGeometry margin;

  /// Optional custom card fill color (defaults to current theme card color).
  final Color? backgroundColor;

  /// Optional custom border color (defaults to [AppConfig.borderTint]).
  final Color? borderColor;

  /// Corner radius (`14–18px` design system standard).
  final double radius;

  /// Optional tap handler enabling hover elevation & ripple feedback.
  final VoidCallback? onTap;

  @override
  State<AppSurfaceCard> createState() => _AppSurfaceCardState();
}

class _AppSurfaceCardState extends State<AppSurfaceCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final interactive = widget.onTap != null;
    final defaultBg = Theme.of(context).cardTheme.color ?? AppConfig.subtleCardBg;
    final resolvedBg = widget.backgroundColor ?? defaultBg;
    final resolvedBorder = _hovered && interactive
        ? AppConfig.secondaryBlue.withValues(alpha: 0.45)
        : (widget.borderColor ?? AppConfig.borderTint);

    final decoration = BoxDecoration(
      color: resolvedBg,
      borderRadius: BorderRadius.circular(widget.radius),
      border: Border.all(color: resolvedBorder),
      boxShadow: <BoxShadow>[
        BoxShadow(
          color: AppConfig.sidebarNavy.withValues(alpha: _hovered ? 0.07 : 0.035),
          blurRadius: _hovered ? 16 : 10,
          offset: const Offset(0, 3),
        ),
      ],
    );

    final inner = Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(widget.radius),
      clipBehavior: Clip.antiAlias,
      child: interactive
          ? InkWell(
              onTap: widget.onTap,
              hoverColor: AppConfig.primaryTeal.withValues(alpha: 0.04),
              child: Padding(padding: widget.padding, child: widget.child),
            )
          : Padding(padding: widget.padding, child: widget.child),
    );

    final card = AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      margin: widget.margin,
      decoration: decoration,
      child: inner,
    );

    if (!interactive) return card;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: card,
    );
  }
}

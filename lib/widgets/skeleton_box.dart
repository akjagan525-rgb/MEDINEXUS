import 'package:flutter/material.dart';

import '../config/app_config.dart';

/// Subtle pulsing skeleton placeholder shown while history or preferences load.
class SkeletonBox extends StatefulWidget {
  /// Creates a [SkeletonBox].
  const SkeletonBox({
    super.key,
    this.width = double.infinity,
    this.height = 16,
    this.borderRadius = 10,
  });

  /// Box width.
  final double width;

  /// Box height.
  final double height;

  /// Corner radius.
  final double borderRadius;

  @override
  State<SkeletonBox> createState() => _SkeletonBoxState();
}

class _SkeletonBoxState extends State<SkeletonBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.45, end: 0.90).animate(_controller),
      child: Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: AppConfig.borderTint,
          borderRadius: BorderRadius.circular(widget.borderRadius),
        ),
      ),
    );
  }
}

/// Multi-row skeleton placeholder list rendered while reading history loads.
class HistorySkeletonView extends StatelessWidget {
  /// Creates a [HistorySkeletonView].
  const HistorySkeletonView({super.key, this.itemCount = 4});

  /// Number of placeholder rows to display.
  final int itemCount;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: List<Widget>.generate(itemCount, (index) {
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppConfig.primaryBackground,
            borderRadius: BorderRadius.circular(AppConfig.cardRadius),
            border: Border.all(color: AppConfig.borderTint),
          ),
          child: const Row(
            children: <Widget>[
              SkeletonBox(width: 40, height: 40, borderRadius: 10),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    SkeletonBox(width: 140, height: 14),
                    SizedBox(height: 8),
                    SkeletonBox(width: 220, height: 11),
                  ],
                ),
              ),
              SizedBox(width: 12),
              SkeletonBox(width: 60, height: 22, borderRadius: 12),
            ],
          ),
        );
      }),
    );
  }
}

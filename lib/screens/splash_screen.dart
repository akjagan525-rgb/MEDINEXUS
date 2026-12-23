import 'dart:async';

import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../widgets/microglu_brand_logo.dart';

/// Startup splash screen displaying the MicroGlu molecular emblem, branding,
/// and tagline before entering the main dashboard shell.
class SplashScreen extends StatefulWidget {
  /// Creates a [SplashScreen].
  const SplashScreen({
    super.key,
    required this.onFinished,
    this.minimumDisplayDuration = const Duration(milliseconds: 1400),
  });

  /// Callback invoked once startup animation and initialization complete.
  final VoidCallback onFinished;

  /// Minimum duration to present the splash branding before transitioning.
  final Duration minimumDisplayDuration;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _fadeAnimation;
  late final Animation<double> _scaleAnimation;
  Timer? _navigationTimer;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 750),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOut,
    );
    _scaleAnimation = Tween<double>(begin: 0.90, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic),
    );
    _controller.forward();

    _navigationTimer = Timer(widget.minimumDisplayDuration, () {
      if (mounted) {
        widget.onFinished();
      }
    });
  }

  @override
  void dispose() {
    _navigationTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppConfig.primaryBackground,
      body: SafeArea(
        child: Center(
          child: FadeTransition(
            opacity: _fadeAnimation,
            child: ScaleTransition(
              scale: _scaleAnimation,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const MicroGluBrandLogo(
                      size: 108,
                      borderRadius: 28,
                      showShadow: true,
                    ),
                    const SizedBox(height: 24),
                    Text(
                      AppConfig.appName,
                      style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: AppConfig.darkNavyText,
                          ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      AppConfig.appTagline,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                        color: AppConfig.primaryTeal,
                        letterSpacing: 0.2,
                      ),
                    ),
                    const SizedBox(height: 24),
                    SizedBox(
                      width: 148,
                      child: LinearProgressIndicator(
                        borderRadius: BorderRadius.circular(8),
                        backgroundColor: AppConfig.borderTint,
                        color: AppConfig.primaryTeal,
                        minHeight: 4,
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      AppConfig.projectAttribution,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppConfig.mutedText,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

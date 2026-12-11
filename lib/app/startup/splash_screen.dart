import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';

/// Startup screen shown while the previous session is being restored: the
/// WorkAxis mark above the wordmark, on the white of the launch image.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  /// Brand colors of the logo, used only here and by the launch assets.
  static const Color background = Colors.white;
  static const Color _wordmarkDark = Color(0xFF061D30);
  static const Color _brandRed = Color(0xFFFF6454);
  static const Color _brandOrange = Color(0xFFFF8055);
  static const Color _brandBlue = Color(0xFF5A83FF);

  static const String logoAsset = 'assets/images/logo_mark.png';

  @override
  Widget build(BuildContext context) {
    final wordmark = AppTypography.headlineLarge.copyWith(
      color: _wordmarkDark,
      fontSize: 40,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.5,
    );
    return Scaffold(
      backgroundColor: background,
      body: Center(
        child: Semantics(
          liveRegion: true,
          label: 'Loading WorkAxis',
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: Image.asset(logoAsset, width: 192, height: 192),
              ),
              const SizedBox(height: AppSpacing.sm),
              ExcludeSemantics(
                child: Text.rich(
                  TextSpan(
                    style: wordmark,
                    children: const [
                      TextSpan(text: 'worka'),
                      TextSpan(
                        text: 'x',
                        style: TextStyle(color: _brandRed),
                      ),
                      TextSpan(
                        text: 'i',
                        style: TextStyle(color: _brandOrange),
                      ),
                      TextSpan(
                        text: 's',
                        style: TextStyle(color: _brandBlue),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: _wordmarkDark,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

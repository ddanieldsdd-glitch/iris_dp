import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';

/// Una pantalla del primer día de quien viene invitado (B.6).
class GuestStepPage extends StatelessWidget {
  const GuestStepPage({
    super.key,
    required this.step,
    required this.title,
    required this.children,
    this.totalSteps,
  });

  final int step;

  /// Nulo mientras no se sabe: depende del puesto.
  final int? totalSteps;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Scaffold(
      backgroundColor: palette.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: AppSpacing.md,
                children: [
                  Text(
                    totalSteps == null
                        ? 'Paso $step'
                        : 'Paso $step de $totalSteps',
                    style: AppTypography.caption(palette),
                  ),
                  Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: AppTypography.titleLarge(palette),
                    ),
                  ),
                  ...children,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Algo que ha fallado, dicho donde se está mirando.
class GuestStepError extends StatelessWidget {
  const GuestStepError(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      liveRegion: true,
      child: Text(
        text,
        style: AppTypography.bodyMedium(palette).copyWith(color: palette.error),
      ),
    );
  }
}

/// Una línea con icono: qué se puede hacer o cómo se hace.
class GuestStepPoint extends StatelessWidget {
  const GuestStepPoint(this.icon, this.text, {super.key, this.good = false});

  final IconData icon;
  final String text;

  /// Algo que sí puede hacer.
  final bool good;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          icon,
          size: 20,
          color: good ? palette.success : palette.textSecondary,
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(child: Text(text, style: AppTypography.bodyMedium(palette))),
      ],
    );
  }
}

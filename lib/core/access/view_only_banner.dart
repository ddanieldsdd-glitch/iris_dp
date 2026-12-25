import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import 'access_words.dart';
import 'app_access_service.dart';
import 'shared_edit_pause.dart';

/// Aviso mientras la cuenta está en «solo consulta»: por qué y hasta cuándo.
/// Sin pausa no ocupa nada.
class ViewOnlyBanner extends ConsumerWidget {
  const ViewOnlyBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(sharedEditPauseProvider)) return const SizedBox.shrink();
    final check = ref.watch(accessCheckProvider);
    final palette = context.palette;
    final at = check?.reopenAt;
    return Material(
      color: palette.warning.withValues(alpha: 0.15),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        child: Row(
          children: [
            Icon(Icons.visibility_outlined, color: palette.warning, size: 18),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                [
                  'Ahora solo puedes consultar los proyectos del equipo.',
                  if (check?.message case final m?) '«$m»',
                  if (at != null)
                    'Vuelve a abrir ${reopenText(at, now: DateTime.now())}.',
                ].join(' '),
                style: AppTypography.caption(palette),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

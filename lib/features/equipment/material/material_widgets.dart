import 'package:flutter/material.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/material_queries.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import 'material_gear.dart';

/// Suma una unidad de algo del catálogo a la lista del proyecto.
Future<void> addMaterialEntry(AppDatabase db, int projectId, MaterialEntry e) =>
    db.addCatalogMaterial(
      projectId,
      uid: e.uid,
      block: e.block.code,
      catalogRef: e.ref,
      name: e.name,
      kind: e.kind,
      specsJson: e.snapshot,
    );

/// 0 en la lista = falta decidir cuántos.
String quantityLabel(int quantity) => quantity == 0 ? '?' : '$quantity';

/// «− 4 +». Lo que no está en la lista solo enseña el +; lo que está sin
/// cantidad, «?».
class QuantityStepper extends StatelessWidget {
  final String name;
  final int quantity;
  final VoidCallback onAdd;
  final VoidCallback? onRemove;
  final bool listed;

  /// Restar de 1 quita la línea.
  final bool removes;

  const QuantityStepper({
    super.key,
    required this.name,
    required this.quantity,
    required this.onAdd,
    required this.onRemove,
    this.listed = false,
    this.removes = true,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (listed || quantity > 0) ...[
          IconButton(
            tooltip: removes && quantity <= 1
                ? 'Quitar $name'
                : 'Una menos de $name',
            icon: Icon(
              removes && quantity <= 1 ? Icons.delete_outline : Icons.remove,
              size: 20,
            ),
            onPressed: onRemove,
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 28),
            child: Text(
              quantityLabel(quantity),
              textAlign: TextAlign.center,
              style: AppTypography.titleMedium(palette),
            ),
          ),
        ],
        IconButton(
          tooltip: !listed && quantity == 0
              ? 'Añadir $name'
              : 'Una más de $name',
          icon: Icon(Icons.add_circle_outline, size: 22, color: palette.accent),
          onPressed: onAdd,
        ),
      ],
    );
  }
}

/// Distintivo de las luces con modelo propio en ARRI LUKA.
class LukaTag extends StatelessWidget {
  const LukaTag({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: palette.accent.withValues(alpha: 0.6)),
      ),
      child: Text(
        'LUKA',
        style: AppTypography.caption(
          palette,
        ).copyWith(color: palette.accent, fontSize: 10),
      ),
    );
  }
}

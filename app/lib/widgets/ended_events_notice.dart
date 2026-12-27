import 'package:flutter/material.dart';

import '../data/models.dart';
import '../theme/app_theme.dart';

/// Aviso al administrador: eventos cuya hora de fin ya pasó y siguen abiertos. No se
/// cierran solos porque cerrar es definitivo y un evento puede alargarse.
class EndedEventsNotice extends StatelessWidget {
  const EndedEventsNotice({super.key, required this.events, this.now, this.onReview});

  final List<EventItem> events;

  /// Para pruebas.
  final DateTime? now;

  /// Si se indica, muestra el botón «Ver eventos».
  final VoidCallback? onReview;

  @override
  Widget build(BuildContext context) {
    final ended = events.where((e) => e.hasEnded(now)).toList();
    if (ended.isEmpty) return const SizedBox.shrink();
    final names = ended.take(3).map((e) => e.name).join(', ');
    final more = ended.length > 3 ? ' y ${ended.length - 3} más' : '';
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: AppSpacing.s4),
      padding: const EdgeInsets.all(AppSpacing.s4),
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        border: Border.all(color: AppColors.bgBorder),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            ended.length == 1 ? 'Un evento ya terminó y sigue abierto' : '${ended.length} eventos ya terminaron y siguen abiertos',
            style: const TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppSpacing.s2),
          Text('$names$more', style: const TextStyle(color: AppColors.textPrimary, fontSize: AppTextSize.body)),
          const SizedBox(height: AppSpacing.s2),
          const Text(
            'Ya no se venden, pero sus QR sin usar todavía permiten ingresar. Revisa los pagos pendientes y ciérralos desde su detalle.',
            style: TextStyle(color: AppColors.textSecondary, fontSize: AppTextSize.caption),
          ),
          if (onReview != null) TextButton(onPressed: onReview, child: const Text('Ver eventos')),
        ],
      ),
    );
  }
}

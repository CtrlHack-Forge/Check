import 'package:flutter/material.dart';

import '../staff/data/door_sales.dart';
import '../staff/screens/door_sales_screen.dart' show CloseCashDialog;
import '../theme/app_theme.dart';
import '../utils/format.dart';

/// Cajas de venta en puerta del evento, para el administrador. Es un complemento: sin
/// cajas, o si no se pueden leer, no aparece.
class CashReport extends StatefulWidget {
  const CashReport({super.key, required this.eventId, this.sales});

  final String eventId;
  final DoorSales? sales;

  @override
  State<CashReport> createState() => _CashReportState();
}

class _CashReportState extends State<CashReport> {
  late final DoorSales _sales = widget.sales ?? DoorSales.instance;
  List<CashSession> _sessions = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await _sales.report(widget.eventId);
      if (mounted) setState(() => _sessions = list);
    } catch (e) {
      debugPrint('Cajas del evento: $e');
    }
  }

  Future<void> _close(CashSession s) async {
    final closed = await showDialog<CashSession>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CloseCashDialog(session: s, sales: _sales),
    );
    if (closed != null) await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_sessions.isEmpty) return const SizedBox.shrink();
    const muted = TextStyle(color: AppColors.textSecondary, fontSize: AppTextSize.body);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: AppSpacing.s5),
      padding: const EdgeInsets.all(AppSpacing.s6),
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        border: Border.all(color: AppColors.bgBorder),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Cajas de venta en puerta',
            style: TextStyle(color: AppColors.textPrimary, fontSize: AppTextSize.h3, fontWeight: FontWeight.w600),
          ),
          for (final s in _sessions) ...[
            const SizedBox(height: AppSpacing.s4),
            Text(
              '${s.seller ?? 'Staff'} · ${Fmt.date(s.openedAt)} ${Fmt.time(s.openedAt)}'
              '${s.closedAt == null ? ' · Abierta' : ' a ${Fmt.time(s.closedAt!)}'}',
              style: const TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.w600),
            ),
            Text(
              '${s.tickets} entradas · Efectivo ${Fmt.money(s.cash)} · QR o transferencia ${Fmt.money(s.transfer)} · '
              'Inicial ${Fmt.money(s.opening)}',
              style: muted,
            ),
            if (s.isOpen)
              TextButton(onPressed: () => _close(s), child: const Text('Cerrar esta caja'))
            else
              Text(
                s.difference == 0
                    ? 'Cuadra: ${Fmt.money(s.counted!)} en efectivo'
                    : '${s.difference < 0 ? 'Faltaron' : 'Sobraron'} ${Fmt.money(s.difference.abs())} '
                        '(esperado ${Fmt.money(s.expected)}, contado ${Fmt.money(s.counted!)}). Motivo: ${s.reason}',
                style: s.difference == 0 ? muted : const TextStyle(color: AppColors.error, fontSize: AppTextSize.body),
              ),
          ],
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../proto/data/proto_store.dart' show StaffPermission;
import '../../services/errors.dart';
import '../../theme/app_theme.dart';
import '../../utils/format.dart';
import '../data/door_sales.dart';
import '../data/staff_models.dart';
import '../staff_scope.dart';
import '../widgets/staff_button.dart';

/// «120», «120,5» o «120.50» → bolivianos; `null` si no es un monto válido.
double? parseMoney(String text) {
  final t = text.trim().replaceAll(',', '.');
  return RegExp(r'^\d{1,8}(\.\d{1,2})?$').hasMatch(t) ? double.parse(t) : null;
}

String _explain(Object e) => e is PostgrestException && e.code == 'PGRST202'
    ? 'Las ventas en puerta todavía no están habilitadas en el sistema.'
    : friendlyError(e);

TextStyle _style(double size, Color color, [FontWeight weight = FontWeight.w400]) =>
    GoogleFonts.inter(fontSize: size, color: color, fontWeight: weight, height: 1.4);

/// Venta en puerta: abrir caja, vender y cerrar contando el efectivo.
class DoorSalesScreen extends StatefulWidget {
  const DoorSalesScreen({super.key, required this.event, this.sales});

  final StaffEvent event;

  /// Inyectable para pruebas.
  final DoorSales? sales;

  @override
  State<DoorSalesScreen> createState() => _DoorSalesScreenState();
}

class _DoorSalesScreenState extends State<DoorSalesScreen> {
  late final DoorSales _sales = widget.sales ?? DoorSales.instance;
  final _opening = TextEditingController(text: '0');
  final _name = TextEditingController();
  final _phone = TextEditingController();

  DoorSaleStatus? _status;
  String? _typeId;
  PayMethod _method = PayMethod.cash;
  bool _admit = false;
  bool _busy = false;
  String? _error;

  /// Venta enviada sin respuesta: puede estar hecha. Solo se puede repetir la misma.
  DoorSale? _uncertain;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _opening.dispose();
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _load() => _run(() async {});

  /// Ejecuta [action], vuelve a leer la caja y muestra el error si lo hay.
  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      final status = await _sales.status(widget.event.id);
      if (!mounted) return;
      setState(() {
        _status = status;
        if (!status.types.any((t) => t.id == _typeId && t.available > 0)) {
          final free = status.types.where((t) => t.available > 0);
          _typeId = free.isEmpty ? null : free.first.id;
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = _explain(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _open() async {
    final amount = parseMoney(_opening.text);
    if (amount == null) return setState(() => _error = 'Escribe el efectivo inicial, por ejemplo 100 o 100,50.');
    await _run(() => _sales.openCash(widget.event.id, amount));
  }

  Future<void> _sell() async {
    final name = _name.text.trim();
    final type = _status!.types.where((t) => t.id == _typeId).firstOrNull;
    if (_uncertain == null) {
      if (type == null) return setState(() => _error = 'No quedan cupos para vender.');
      if (name.isEmpty || name.length > 120) return setState(() => _error = 'Escribe el nombre de la persona.');
    }
    final sale = _uncertain ??
        DoorSale(
          eventId: widget.event.id,
          type: type!,
          guestName: name,
          guestPhone: _phone.text.trim().isEmpty ? null : _phone.text.trim(),
          method: _method,
          admit: _admit,
        );
    await _run(() async {
      final String? qr;
      try {
        qr = await _sales.sell(sale);
      } on PostgrestException {
        _uncertain = null; // la base la rechazó: no hay venta
        rethrow;
      } catch (_) {
        _uncertain = sale;
        rethrow;
      }
      _uncertain = null;
      _name.clear();
      _phone.clear();
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _SoldScreen(sale: sale, qr: qr)));
    });
  }

  Future<void> _close(CashSession session) async {
    final closed = await showDialog<CashSession>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CloseCashDialog(session: session, sales: _sales),
    );
    if (closed == null || !mounted) return;
    final d = closed.difference;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(d == 0
          ? 'Caja cerrada: el efectivo cuadra.'
          : 'Caja cerrada con ${d < 0 ? 'un faltante' : 'un sobrante'} de ${Fmt.money(d.abs())}.'),
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final session = status?.session;
    return Scaffold(
      backgroundColor: AppColors.bgPrimary,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(AppSpacing.s6, AppSpacing.s2, AppSpacing.s6, AppSpacing.s6),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                tooltip: 'Volver',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.arrow_back, color: AppColors.textPrimary),
              ),
            ),
            Text('Venta en puerta', style: _style(AppTextSize.h2, AppColors.textPrimary, FontWeight.w700)),
            Text(widget.event.name, style: _style(AppTextSize.body, AppColors.textSecondary)),
            const SizedBox(height: AppSpacing.s4),
            if (status == null && _busy)
              const Center(child: CircularProgressIndicator(color: AppColors.accentPrimary))
            else if (status == null)
              StaffButton(label: 'Reintentar', variant: StaffButtonVariant.outline, onPressed: _load)
            else if (session == null)
              ..._openForm(status)
            else ...[
              _Totals(session: session),
              const SizedBox(height: AppSpacing.s4),
              if (status.canSell) ..._saleForm(status) else _hint('El evento terminó o ya no puedes vender. Cierra tu caja.'),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.s3),
                child: Semantics(liveRegion: true, child: Text(_error!, style: _style(AppTextSize.body, AppColors.error))),
              ),
            if (_uncertain != null)
              _hint('No sabemos si la venta a ${_uncertain!.guestName} se registró. Reinténtala: no se cobrará ni emitirá dos veces.'),
            if (session != null) ...[
              const SizedBox(height: AppSpacing.s6),
              StaffButton(
                label: 'Cerrar caja',
                variant: StaffButtonVariant.outline,
                onPressed: _busy || _uncertain != null ? null : () => _close(session),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _hint(String text) => Padding(
        padding: const EdgeInsets.only(top: AppSpacing.s2),
        child: Text(text, style: _style(AppTextSize.body, AppColors.textSecondary)),
      );

  List<Widget> _openForm(DoorSaleStatus status) => [
        if (!status.canSell)
          _hint('Este evento ya terminó: no se pueden vender más entradas.')
        else ...[
          _hint('Abre tu caja para empezar. Cuenta el efectivo que tienes para dar cambio.'),
          const SizedBox(height: AppSpacing.s4),
          _MoneyField(controller: _opening, label: 'Efectivo inicial (Bs.)', enabled: !_busy),
          const SizedBox(height: AppSpacing.s4),
          StaffButton(label: 'Abrir caja', height: 56, loading: _busy, onPressed: _open),
        ],
      ];

  List<Widget> _saleForm(DoorSaleStatus status) {
    final locked = _busy || _uncertain != null;
    final type = status.types.where((t) => t.id == _typeId).firstOrNull;
    final price = (_uncertain?.type ?? type)?.price ?? 0;
    return [
      RadioGroup<String>(
        groupValue: _typeId,
        onChanged: (v) => setState(() => _typeId = v),
        child: Column(children: [
          for (final t in status.types)
            RadioListTile<String>(
              value: t.id,
              enabled: !locked && t.available > 0,
              contentPadding: EdgeInsets.zero,
              title: Text('${t.name} · ${t.price == 0 ? 'Gratis' : Fmt.money(t.price)}',
                  style: _style(AppTextSize.bodyLg, AppColors.textPrimary, FontWeight.w600)),
              subtitle: Text(t.available > 0 ? 'Quedan ${t.available}' : 'Agotada',
                  style: _style(AppTextSize.caption, AppColors.textSecondary)),
            ),
        ]),
      ),
      const SizedBox(height: AppSpacing.s3),
      TextField(
        controller: _name,
        enabled: !locked,
        textCapitalization: TextCapitalization.words,
        style: const TextStyle(color: AppColors.textPrimary),
        decoration: const InputDecoration(labelText: 'Nombre'),
      ),
      const SizedBox(height: AppSpacing.s3),
      TextField(
        controller: _phone,
        enabled: !locked,
        keyboardType: TextInputType.phone,
        inputFormatters: [LengthLimitingTextInputFormatter(30)],
        style: const TextStyle(color: AppColors.textPrimary),
        decoration: const InputDecoration(labelText: 'Teléfono (opcional)'),
      ),
      const SizedBox(height: AppSpacing.s4),
      SegmentedButton<PayMethod>(
        segments: [for (final m in PayMethod.values) ButtonSegment(value: m, label: Text(m.label))],
        selected: {_method},
        onSelectionChanged: locked ? null : (v) => setState(() => _method = v.first),
      ),
      if (StaffScope.accessOf(context).can(StaffPermission.scanQr))
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _admit,
          onChanged: locked ? null : (v) => setState(() => _admit = v),
          title: Text('Entra ahora', style: _style(AppTextSize.body, AppColors.textPrimary)),
          subtitle: Text('Registra también el ingreso, sin QR', style: _style(AppTextSize.caption, AppColors.textSecondary)),
        ),
      const SizedBox(height: AppSpacing.s3),
      StaffButton(
        label: _uncertain != null ? 'Reintentar la venta' : (price == 0 ? 'Emitir entrada' : 'Ya cobré ${Fmt.money(price)}'),
        height: 56,
        loading: _busy,
        onPressed: type == null && _uncertain == null ? null : _sell,
      ),
    ];
  }
}

class _MoneyField extends StatelessWidget {
  const _MoneyField({required this.controller, required this.label, this.enabled = true});

  final TextEditingController controller;
  final String label;
  final bool enabled;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        enabled: enabled,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d.,]')), LengthLimitingTextInputFormatter(11)],
        style: const TextStyle(color: AppColors.textPrimary),
        decoration: InputDecoration(labelText: label),
      );
}

class _Totals extends StatelessWidget {
  const _Totals({required this.session});

  final CashSession session;

  @override
  Widget build(BuildContext context) {
    Widget row(String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Expanded(child: Text(label, style: _style(AppTextSize.body, AppColors.textSecondary))),
            Text(value, style: _style(AppTextSize.body, AppColors.textPrimary, FontWeight.w600)),
          ]),
        );
    return Container(
      padding: const EdgeInsets.all(AppSpacing.s4),
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.bgBorder),
      ),
      child: Column(children: [
        row('Caja abierta', Fmt.time(session.openedAt)),
        row('Entradas cobradas', '${session.tickets}'),
        row('Efectivo', Fmt.money(session.cash)),
        row('QR o transferencia', Fmt.money(session.transfer)),
      ]),
    );
  }
}

/// Cuenta el efectivo sin mostrar antes cuánto debería haber; si no coincide, dice la
/// diferencia y pide el motivo. También la usa el administrador con una caja olvidada.
class CloseCashDialog extends StatefulWidget {
  const CloseCashDialog({super.key, required this.session, required this.sales});

  final CashSession session;
  final DoorSales sales;

  @override
  State<CloseCashDialog> createState() => _CloseCashDialogState();
}

class _CloseCashDialogState extends State<CloseCashDialog> {
  final _counted = TextEditingController();
  final _reason = TextEditingController();
  double? _difference;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _counted.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final amount = parseMoney(_counted.text);
    if (amount == null) return setState(() => _error = 'Escribe el efectivo contado, por ejemplo 350.');
    final reason = _reason.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final closed = await widget.sales.closeCash(widget.session.id, amount, reason: reason.isEmpty ? null : reason);
      if (mounted) Navigator.of(context).pop(closed);
      return;
    } on CashDifference catch (d) {
      if (mounted) {
        setState(() {
          if (_difference == d.amount) _error = 'Explica la diferencia.';
          _difference = d.amount;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = _explain(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final d = _difference;
    return AlertDialog(
      backgroundColor: AppColors.bgSurface,
      title: const Text('Cerrar caja', style: TextStyle(color: AppColors.textPrimary)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Cuenta todo el efectivo, incluido el monto inicial. Al cerrar ya no se puede cambiar.',
              style: TextStyle(color: AppColors.textSecondary),
            ),
            const SizedBox(height: AppSpacing.s3),
            _MoneyField(controller: _counted, label: 'Efectivo contado (Bs.)', enabled: !_busy),
            if (d != null) ...[
              const SizedBox(height: AppSpacing.s3),
              Text(
                '${d < 0 ? 'Faltan' : 'Sobran'} ${Fmt.money(d.abs())}. Vuelve a contar o explica la diferencia.',
                style: const TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.w600),
              ),
              TextField(
                controller: _reason,
                enabled: !_busy,
                maxLength: 300,
                style: const TextStyle(color: AppColors.textPrimary),
                decoration: const InputDecoration(labelText: 'Motivo de la diferencia'),
              ),
            ],
            if (_error != null) Text(_error!, style: const TextStyle(color: AppColors.error)),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('Cancelar')),
        TextButton(onPressed: _busy ? null : _submit, child: Text(d == null ? 'Cerrar caja' : 'Cerrar con diferencia')),
      ],
    );
  }
}

class _SoldScreen extends StatelessWidget {
  const _SoldScreen({required this.sale, required this.qr});

  final DoorSale sale;
  final String? qr;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgPrimary,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.s6),
            child: Column(
              children: [
                const Icon(Icons.check_circle, size: 56, color: AppColors.accentPrimary),
                const SizedBox(height: AppSpacing.s3),
                Text(sale.admit ? 'Vendida e ingresada' : 'Entrada vendida',
                    style: _style(AppTextSize.h2, AppColors.textPrimary, FontWeight.w700)),
                Text('${sale.guestName} · ${sale.type.name} · ${Fmt.money(sale.type.price)}',
                    textAlign: TextAlign.center, style: _style(AppTextSize.body, AppColors.textSecondary)),
                const SizedBox(height: AppSpacing.s5),
                if (qr != null) ...[
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.s3),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.md)),
                    child: QrImageView(data: qr!, size: 240, backgroundColor: Colors.white, semanticsLabel: 'QR de la entrada'),
                  ),
                  const SizedBox(height: AppSpacing.s4),
                  Text('Pide que le saquen una foto ahora: este QR no se puede volver a mostrar.',
                      textAlign: TextAlign.center, style: _style(AppTextSize.body, AppColors.textPrimary)),
                  const SizedBox(height: AppSpacing.s5),
                ],
                StaffButton(
                  label: qr == null ? 'Listo' : 'Ya tiene su QR',
                  height: 56,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

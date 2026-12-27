import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../data/admin_repository.dart';
import '../data/models.dart';
import '../services/errors.dart';
import '../theme/app_theme.dart';
import '../utils/guest_csv.dart';
import '../utils/local_files.dart';
import '../utils/qr_png.dart';
import '../utils/qr_sheet.dart';

typedef IssueTicket = Future<CreatedTicket> Function(GuestRow row);
typedef PickFile = Future<({String name, Uint8List bytes})?> Function({required String accept});
typedef SaveFile = bool Function(Uint8List bytes, String fileName, String mime);

/// Carga masiva: elige un CSV, revisa y emite una entrada por fila con
/// `create_ticket`, la misma función que la emisión de a una.
///
/// El QR solo existe en la respuesta de cada emisión (la base guarda su huella):
/// por eso se detiene en el primer error, descarga lo emitido aunque el lote quede
/// a medias y no deja cerrar sin avisar mientras haya QR sin guardar.
class CsvImportForm extends StatefulWidget {
  const CsvImportForm({
    super.key,
    required this.event,
    required this.categories,
    required this.categoriesRequired,
    required this.onBusy,
    required this.onIssued,
    required this.onClose,
    this.issue,
    this.existing,
    this.pick = pickLocalFile,
    this.save = saveLocalFile,
    this.qrImage = qrPng,
    this.filesAvailable = canUseLocalFiles,
  });

  final EventItem event;

  /// Categorías activas.
  final List<TicketCategory> categories;

  /// `false` solo en la demo, que no maneja categorías.
  final bool categoriesRequired;

  /// `true` mientras no convenga salir de esta vista (emitiendo o con QR sin guardar).
  final ValueChanged<bool> onBusy;
  final VoidCallback onIssued;
  final VoidCallback onClose;

  // Reemplazables en las pruebas.
  final IssueTicket? issue;
  final Future<List<GuestItem>> Function()? existing;
  final PickFile pick;
  final SaveFile save;
  final Future<Uint8List> Function(String data) qrImage;
  final bool filesAvailable;

  @override
  State<CsvImportForm> createState() => _CsvImportFormState();
}

class _CsvImportFormState extends State<CsvImportForm> {
  String? _fileName;
  GuestCsv? _csv;
  List<String> _warnings = const [];
  String? _error;

  bool _reading = false;
  bool _running = false;
  bool _stop = false;
  bool _unsaved = false;
  final List<QrSheetItem> _issued = [];

  List<GuestRow> get _rows => _csv?.rows ?? const [];
  int get _left => _rows.length - _issued.length;
  bool get _started => _issued.isNotEmpty;
  bool get _noCategories => widget.categoriesRequired && widget.categories.isEmpty;

  void _update(VoidCallback change) {
    if (!mounted) return;
    setState(change);
    widget.onBusy(_running || _unsaved);
  }

  void _template() =>
      widget.save(guestCsvTemplate(widget.event, widget.categories), 'plantilla-invitados.csv', 'text/csv;charset=utf-8');

  Future<void> _choose() async {
    try {
      final file = await widget.pick(accept: '.csv,text/csv');
      if (file == null || !mounted) return;
      _update(() {
        _reading = true;
        _fileName = file.name;
        _csv = null;
        _warnings = const [];
        _error = null;
      });
      final csv = parseGuestCsv(file.bytes, event: widget.event, categories: widget.categories);
      final warnings = [...csv.warnings, ...await _alreadyIssued(csv.rows)];
      _update(() {
        _csv = csv;
        _warnings = warnings;
        _reading = false;
      });
    } catch (e) {
      _update(() {
        _reading = false;
        _error = switch (e) {
          GuestCsvException() => e.message,
          LocalFileTooBig() => 'El archivo es demasiado grande para ser una lista de invitados.',
          _ => 'No se pudo leer el archivo. Vuelve a elegirlo.',
        };
      });
    }
  }

  /// Avisa si se está cargando otra vez a gente que ya tiene entrada.
  Future<List<String>> _alreadyIssued(List<GuestRow> rows) async {
    try {
      final load = widget.existing ?? () => AdminRepository.instance.listTickets(eventId: widget.event.id, limit: 1000);
      final names = {for (final t in await load()) if (t.ticketStatus != 'cancelled') guestKey(t.name)};
      final n = rows.where((r) => names.contains(guestKey(r.name))).length;
      return [
        if (n == 1) '1 invitado del archivo ya tiene entrada en este evento: recibirá otra.',
        if (n > 1) '$n invitados del archivo ya tienen entrada en este evento: recibirán otra.',
      ];
    } catch (_) {
      return const ['No se pudo comprobar si alguno ya tiene entrada en este evento.'];
    }
  }

  Future<CreatedTicket> _issue(GuestRow r) =>
      widget.issue?.call(r) ??
      AdminRepository.instance.createTicket(
        eventId: widget.event.id,
        guestName: r.name,
        guestPhone: r.phone,
        paid: r.paid,
        ticketTypeId: r.category?.id,
      );

  Future<void> _run() async {
    _stop = false;
    _update(() {
      _running = true;
      _error = null;
    });
    String? error;
    while (_left > 0 && !_stop && mounted) {
      final r = _rows[_issued.length];
      try {
        final ticket = await _issue(r).timeout(const Duration(seconds: 30));
        final png = await widget.qrImage(ticket.qrToken);
        final detail = [
          if (r.category != null) r.category!.name,
          if (widget.event.isPaid) ticket.paymentStatus == 'paid' ? 'Pagado' : 'Por cobrar en puerta',
          ?r.phone,
        ].join(' · ');
        widget.onIssued();
        _update(() {
          _issued.add(QrSheetItem(name: r.name, detail: detail, png: png));
          _unsaved = true;
        });
      } catch (e) {
        // Si la base respondió, la entrada no existe. Si no hubo respuesta, pudo quedar emitida.
        error = 'Se detuvo en la línea ${r.line} (${r.name}). ${e is PostgrestException ? friendlyError(e) : 'No hubo respuesta del servidor: '
                'esa entrada pudo quedar emitida sin que tengas su QR. Si continúas, se emitirá otra para esa persona.'}';
        break;
      }
    }
    _update(() {
      _running = false;
      _error = error;
    });
    if (_unsaved && mounted) _download();
  }

  void _download() {
    final slug = guestKey(widget.event.name).replaceAll(RegExp('[^a-z0-9]+'), '-');
    final saved = widget.save(
      qrSheetHtml(eventName: widget.event.name, items: _issued),
      'qr-$slug-${_issued.length}.html',
      'text/html;charset=utf-8',
    );
    _update(() {
      if (saved) {
        _unsaved = false;
      } else {
        _error = 'No se pudo descargar el archivo de QR. Inténtalo otra vez antes de cerrar.';
      }
    });
  }

  Future<void> _confirmLeave() async {
    if (_running) return; // para salir, primero se detiene
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.bgSurface,
        title: const Text('¿Cerrar sin guardar los QR?'),
        content: const Text('Las entradas ya están emitidas, pero sus QR no se podrán volver a mostrar.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Cerrar sin guardar')),
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Volver')),
        ],
      ),
    );
    if (leave == true && mounted) widget.onClose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_running && !_unsaved,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _confirmLeave();
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: widget.filesAvailable && !_noCategories ? _content() : [_unavailable()],
        ),
      );

  Widget _unavailable() => _text(
        _noCategories
            ? 'Este evento no tiene categorías activas. Crea una en el detalle del evento.'
            : 'La carga por CSV está disponible en la versión web del panel.',
      );

  Widget _text(String s, {Color color = AppColors.textSecondary, double size = AppTextSize.body}) => Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.s3),
        child: Text(s, style: TextStyle(color: color, fontSize: size)),
      );

  List<Widget> _content() {
    final errors = _csv?.errors ?? const <String>[];
    final ready = _csv != null && errors.isEmpty;
    return [
      if (!_started && !_running) ...[
        _text('Una fila por invitado, con los títulos en la primera: nombre, telefono'
            '${widget.categories.isEmpty ? '' : ', categoria'}${widget.event.isPaid ? ', pagado (si o no)' : ''}. '
            'Hasta $kCsvMaxGuests por archivo.'),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(onPressed: _template, child: const Text('Descargar plantilla')),
        ),
        const SizedBox(height: AppSpacing.s2),
        OutlinedButton.icon(
          onPressed: _reading ? null : _choose,
          icon: const Icon(Icons.upload_outlined, size: 18),
          label: Text(_fileName == null ? 'Elegir archivo CSV' : 'Elegir otro archivo', overflow: TextOverflow.ellipsis),
        ),
        const SizedBox(height: AppSpacing.s4),
        if (_fileName != null) _text(_fileName!, size: AppTextSize.caption),
        if (_reading) const LinearProgressIndicator(),
        if (errors.isNotEmpty) ...[
          _text('Corrige el archivo y vuelve a elegirlo. No se emitió ninguna entrada.', color: AppColors.error),
          for (final e in errors.take(8)) _text(e, color: AppColors.error, size: AppTextSize.caption),
          if (errors.length > 8) _text('Y ${errors.length - 8} problemas más.', color: AppColors.error, size: AppTextSize.caption),
        ],
        if (ready) ...[
          _text(_summary(), color: AppColors.textPrimary),
          for (final w in _warnings) _text('Atención: $w', color: AppColors.textPrimary, size: AppTextSize.caption),
        ],
      ],
      if (_started || _running) ...[
        Semantics(
          liveRegion: true,
          child: _text('${_issued.length} de ${_rows.length} entradas emitidas', color: AppColors.textPrimary),
        ),
        LinearProgressIndicator(value: _rows.isEmpty ? 0 : _issued.length / _rows.length),
        const SizedBox(height: AppSpacing.s4),
        if (_running) _text('No cierres esta página hasta que termine: los QR se guardan al final.'),
        if (!_running && !_unsaved)
          _text('Se descargó un archivo con los QR: ábrelo para imprimirlos o enviarlos. Comprueba que lo tienes: por '
              'seguridad no se pueden volver a mostrar.'),
      ],
      if (_error != null) _text(_error!, color: AppColors.error),
      const SizedBox(height: AppSpacing.s3),
      if (_running)
        OutlinedButton(onPressed: _stop ? null : () => setState(() => _stop = true), child: Text(_stop ? 'Deteniendo…' : 'Detener'))
      else if (_started) ...[
        if (_left > 0) ...[
          ElevatedButton(onPressed: _run, child: Text('Continuar con ${_left == 1 ? 'la que falta' : 'las $_left que faltan'}')),
          const SizedBox(height: AppSpacing.s3),
        ],
        OutlinedButton(onPressed: _download, child: Text(_unsaved ? 'Descargar los QR' : 'Descargar los QR otra vez')),
        const SizedBox(height: AppSpacing.s3),
        TextButton(onPressed: _unsaved ? _confirmLeave : widget.onClose, child: const Text('Listo')),
      ] else ...[
        ElevatedButton(
          onPressed: ready && !_reading ? _run : null,
          child: Text(!ready ? 'Generar tickets' : _rows.length == 1 ? 'Generar 1 ticket' : 'Generar ${_rows.length} tickets'),
        ),
        const SizedBox(height: AppSpacing.s3),
        TextButton(onPressed: widget.onClose, child: const Text('Cancelar')),
      ],
    ];
  }

  String _summary() {
    final n = _rows.length;
    final byCategory = <String, int>{};
    for (final r in _rows) {
      if (r.category != null) byCategory[r.category!.name] = (byCategory[r.category!.name] ?? 0) + 1;
    }
    final paid = _rows.where((r) => r.paid).length;
    return [
      n == 1 ? '1 invitado listo.' : '$n invitados listos.',
      if (byCategory.length > 1) '${byCategory.entries.map((e) => '${e.key}: ${e.value}').join(', ')}.',
      if (widget.event.isPaid) 'Ya pagaron: $paid. Por cobrar en puerta: ${n - paid}.',
    ].join(' ');
  }
}

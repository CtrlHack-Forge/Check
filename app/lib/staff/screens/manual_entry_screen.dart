import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../theme/app_theme.dart';
import '../data/staff_models.dart';
import '../data/supabase_staff_repository.dart' show StaffForbidden;
import '../staff_scope.dart';
import '../theme/staff_tokens.dart';
import 'scan_result_screen.dart';

/// Ingreso sin QR: busca la entrada por nombre y la registra. La base decide si
/// procede y deja constancia de quién lo hizo.
class ManualEntryScreen extends StatefulWidget {
  const ManualEntryScreen({super.key, required this.event});

  final StaffEvent event;

  /// Lo que pide la base para buscar.
  static const minQuery = 2;

  @override
  State<ManualEntryScreen> createState() => _ManualEntryScreenState();
}

class _ManualEntryScreenState extends State<ManualEntryScreen> {
  final _query = TextEditingController();
  Timer? _debounce;
  int _search = 0;
  List<StaffTicket>? _tickets;
  bool _loading = false;
  bool _registering = false;
  String? _error;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _changed(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _load);
  }

  String _explain(Object e) => e is StaffForbidden
      ? 'No puedes registrar ingresos en este evento: no está activo o tu cuenta no tiene permiso.'
      : 'No pudimos conectar. Revisa tu conexión e intenta de nuevo.';

  Future<void> _load() async {
    final id = ++_search; // solo cuenta la última búsqueda
    final text = _query.text.trim();
    if (text.length < ManualEntryScreen.minQuery) {
      setState(() {
        _tickets = null;
        _error = null;
        _loading = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final found = await StaffScope.of(context).searchTickets(eventId: widget.event.id, query: text);
      if (!mounted || id != _search) return;
      setState(() {
        _tickets = found;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || id != _search) return;
      setState(() {
        _tickets = null;
        _error = _explain(e);
        _loading = false;
      });
    }
  }

  Future<void> _register(StaffTicket t) async {
    if (_registering) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.bgSurface,
        title: Text(t.paid ? '¿Registrar ingreso?' : 'Entrada sin pagar', style: const TextStyle(color: AppColors.textPrimary)),
        content: Text(
          t.paid
              ? '${t.guestName}${t.phoneHint}. Comprueba su identidad: quedará como ingresado y su QR ya no servirá.'
              : '${t.guestName}${t.phoneHint}. Cobra la entrada antes de continuar: quedará pagada y con el ingreso registrado a tu nombre.',
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(t.paid ? 'Registrar ingreso' : 'Ya cobré, registrar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _registering = true);
    try {
      final outcome = await StaffScope.of(context).checkInManually(eventId: widget.event.id, ticketId: t.id);
      if (!mounted) return;
      await Navigator.of(context).push(ScanResultScreen.route(outcome));
      if (mounted) _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_explain(e))));
    } finally {
      if (mounted) setState(() => _registering = false);
    }
  }

  TextStyle _style(double size, Color color, [FontWeight weight = FontWeight.w400]) =>
      GoogleFonts.inter(fontSize: size, color: color, fontWeight: weight, height: 1.4);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgPrimary,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.s6, AppSpacing.s2, AppSpacing.s6, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: IconButton(
                  tooltip: 'Volver',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.arrow_back, color: AppColors.textPrimary),
                ),
              ),
              Text('Ingreso manual', style: _style(AppTextSize.h2, AppColors.textPrimary, FontWeight.w700)),
              Text(widget.event.name, style: _style(AppTextSize.body, AppColors.textSecondary)),
              const SizedBox(height: AppSpacing.s4),
              TextField(
                controller: _query,
                autofocus: true,
                enabled: !_registering,
                textInputAction: TextInputAction.search,
                style: const TextStyle(color: AppColors.textPrimary),
                decoration: const InputDecoration(labelText: 'Nombre del invitado', prefixIcon: Icon(Icons.search)),
                onChanged: _changed,
                onSubmitted: (_) => _load(),
              ),
              const SizedBox(height: AppSpacing.s4),
              Expanded(child: _results()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _results() {
    if (_error != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(liveRegion: true, child: Text(_error!, style: _style(AppTextSize.body, AppColors.error))),
          TextButton(onPressed: _load, child: const Text('Reintentar')),
        ],
      );
    }
    final tickets = _tickets;
    if (_loading && tickets == null) {
      return const Align(alignment: Alignment.topCenter, child: CircularProgressIndicator(color: AppColors.accentPrimary));
    }
    if (tickets == null || tickets.isEmpty) {
      return Text(
        tickets == null
            ? 'Úsalo cuando alguien no puede mostrar su QR. Escribe al menos ${ManualEntryScreen.minQuery} letras del nombre.'
            : 'No hay entradas con ese nombre en este evento.',
        style: _style(AppTextSize.body, AppColors.textSecondary),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: AppSpacing.s6),
      itemCount: tickets.length,
      separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.s2),
      itemBuilder: (_, i) {
        final t = tickets[i];
        final (label, color) = t.used
            ? ('Ya ingresó', AppColors.textSecondary)
            : t.cancelled
                ? ('Cancelada', AppColors.error)
                : t.paid
                    ? ('Pagada', AppColors.accentPrimary)
                    : ('Sin pagar', StaffColors.warning);
        final available = !t.used && !t.cancelled && !_registering;
        return Material(
          color: AppColors.bgSurface,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: ListTile(
            enabled: available,
            onTap: available ? () => _register(t) : null,
            title: Text(t.guestName, style: _style(AppTextSize.bodyLg, AppColors.textPrimary, FontWeight.w600)),
            subtitle: t.phoneLast4 == null
                ? null
                : Text('Teléfono terminado en ${t.phoneLast4}', style: _style(AppTextSize.caption, AppColors.textSecondary)),
            trailing: Text(label, style: _style(AppTextSize.caption, color, FontWeight.w600)),
          ),
        );
      },
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../config/demo_mode.dart';
import '../../theme/app_theme.dart';
import '../data/mock_staff_repository.dart';
import '../data/qr_camera.dart';
import '../data/staff_models.dart';
import '../data/staff_repository.dart';
import '../data/supabase_staff_repository.dart' show StaffForbidden;
import '../staff_scope.dart';
import '../theme/staff_tokens.dart';
import '../widgets/staff_button.dart';
import '../widgets/staff_icon.dart';
import 'manual_entry_screen.dart';
import 'scan_result_screen.dart';

/// Figma → 📱 App Móvil → "Scanner activo" (31:5) y "Sin conexión" (32:62).
///
/// Con datos reales lee con la cámara ([QrCamera]) y valida en línea. En la demo no
/// hay cámara: una simulación muestra un QR en el visor, la línea lo recorre y sale
/// el resultado. Con [simulation] la simulación se agrega también a los datos
/// reales: la resuelve un repositorio en memoria, se marca y no registra ingresos.
class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key, required this.event, this.createCamera = MobileQrCamera.new, this.simulation = kScanSimulation});

  final StaffEvent event;
  final QrCamera Function() createCamera;
  final bool simulation;

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> with SingleTickerProviderStateMixin {
  late StaffEvent _event = widget.event;
  bool _busy = false;
  bool _offline = false;
  bool _retrying = false;

  /// Token del QR de ejemplo que se está "leyendo" en la simulación.
  String? _reading;
  late final AnimationController _sweep =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  /// Resuelve las simulaciones cuando los datos son reales.
  MockStaffRepository? _simulator;

  /// `null` en la demo.
  QrCamera? _camera;
  StreamSubscription<String>? _codes;

  /// Último código leído y cuándo se vio por última vez. Mientras siga frente a la
  /// cámara no se valida de nuevo: saldría «YA REGISTRADO» a quien acaba de entrar.
  String? _lastCode;
  final _sinceLast = Stopwatch();
  static const _sameCodePause = Duration(seconds: 2);

  @override
  void initState() {
    super.initState();
    if (StaffScope.of(context) is MockStaffRepository) return;
    final camera = _camera = widget.createCamera();
    _codes = camera.codes.listen(_onCode, onError: (_) {});
  }

  void _onCode(String code) {
    final repeated = code == _lastCode && _sinceLast.elapsed < _sameCodePause;
    if (repeated) {
      _sinceLast.reset();
      return;
    }
    if (_busy || _offline || _manual || _reading != null) return;
    _lastCode = code;
    _sinceLast
      ..reset()
      ..start();
    _onToken(code);
  }

  @override
  void dispose() {
    _codes?.cancel();
    _camera?.dispose();
    _sweep.dispose();
    super.dispose();
  }

  Future<void> _simulate(String token) async {
    if (_reading != null || _busy || _offline) return;
    setState(() => _reading = token);
    await _sweep.forward(from: 0);
    if (!mounted) return;
    // Una simulación nunca llega al repositorio real.
    final repo = StaffScope.of(context);
    await _onToken(token, simulator: repo is MockStaffRepository ? repo : _simulator ??= MockStaffRepository.forEvent(_event));
    if (mounted) setState(() => _reading = null);
  }

  Future<void> _onToken(String token, {StaffRepository? simulator}) async {
    if (_busy || _offline) return;
    final real = StaffScope.of(context);
    final repo = simulator ?? real;
    final markAsSimulation = simulator != null && real is! MockStaffRepository;
    setState(() => _busy = true);
    try {
      var outcome = await repo.scanQr(eventId: _event.id, token: token);
      if (!mounted) return;
      if (outcome.kind == ScanResultKind.success) {
        _event = _event.copyWith(checkins: outcome.checkins ?? _event.checkins + 1);
        outcome = ScanOutcome.success(
          guestName: outcome.guestName!,
          checkedInAt: outcome.checkedInAt!,
          checkins: _event.checkins,
          capacity: _event.capacity,
        );
      }
      await Navigator.of(context).push(ScanResultScreen.route(outcome, simulated: markAsSimulation));
    } on StaffForbidden {
      // La base rechazó el escaneo: sin permiso o cuenta desactivada.
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tu cuenta ya no tiene permiso para escanear. Contacta al administrador.')),
      );
      Navigator.of(context).pop();
    } catch (_) {
      // Sin red / backend caído: la validación es en línea, no hay modo offline.
      // Al volver se puede leer otra vez el mismo código.
      _lastCode = null;
      if (mounted) setState(() => _offline = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Mientras se busca a mano no se valida lo que vea la cámara.
  bool _manual = false;

  Future<void> _openManual() async {
    if (_busy || _manual || _reading != null) return;
    _manual = true;
    // No opaca, para que la cámara siga activa debajo (ver [ScanResultScreen.route]).
    await Navigator.of(context).push(PageRouteBuilder<void>(
      opaque: false,
      pageBuilder: (_, _, _) => ManualEntryScreen(event: _event),
    ));
    _manual = false;
  }

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    final online = await StaffScope.of(context).isOnline();
    if (!mounted) return;
    setState(() {
      _retrying = false;
      if (online) _offline = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final demoData = StaffScope.of(context) is MockStaffRepository;

    return Scaffold(
      backgroundColor: StaffColors.black,
      body: Stack(
        children: [
          // ── Escáner (31:5) ─────────────────────────────────────────────
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.only(top: AppSpacing.s2),
              child: Column(
                children: [
                  const SizedBox(height: 44), // reserva de la cabecera (se dibuja arriba)
                  const SizedBox(height: AppSpacing.s4),
                  Expanded(
                    child: _Viewfinder(
                      camera: _camera,
                      onSimulate: demoData || widget.simulation ? _simulate : null,
                      realData: !demoData,
                      reading: _reading,
                      sweep: _sweep,
                      busy: _busy,
                    ),
                  ),
                  const SizedBox(height: 46),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.s6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            liveRegion: true,
                            child: Container(
                              height: 52,
                              padding: const EdgeInsets.all(AppSpacing.s4),
                              decoration: BoxDecoration(
                                color: AppColors.bgInput,
                                borderRadius: BorderRadius.circular(AppRadius.full),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 8,
                                    height: 8,
                                    decoration: const BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: AppColors.accentPrimary,
                                    ),
                                  ),
                                  const SizedBox(width: AppSpacing.s2),
                                  Expanded(
                                    child: Text(
                                      '${_event.checkins} / ${_event.capacity} ingresados',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(
                                        fontSize: AppTextSize.body,
                                        fontWeight: FontWeight.w500,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (_camera != null) _TorchButton(camera: _camera!),
                      ],
                    ),
                  ),
                  SizedBox(height: mq.padding.bottom > 0 ? AppSpacing.s8 : 56),
                ],
              ),
            ),
          ),

          // ── Sin conexión (32:62): overlay negro al 86 % ────────────────
          if (_offline)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {}, // absorbe toques: no se puede escanear sin red
                child: ColoredBox(color: StaffColors.black.withValues(alpha: 0.86)),
              ),
            ),
          if (_offline)
            Positioned(
              left: AppSpacing.s6,
              right: AppSpacing.s6,
              top: mq.size.height * 250 / 844,
              child: Semantics(
                liveRegion: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const StaffIcon(StaffIcons.wifiOff, size: 64, color: AppColors.textPrimary),
                    const SizedBox(height: AppSpacing.s6),
                    Text(
                      'Sin conexión a internet',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: AppTextSize.h2,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s6),
                    Text(
                      'El scanner necesita conexión para validar tickets',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: AppTextSize.bodyLg,
                        color: AppColors.textSecondary,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s6),
                    // Botón "Reintentar conexión": outline blanco, 52px.
                    Semantics(
                      button: true,
                      label: 'Reintentar',
                      excludeSemantics: true,
                      child: Material(
                        color: Colors.transparent,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          side: const BorderSide(color: AppColors.textPrimary),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          onTap: _retry,
                          child: SizedBox(
                            height: 52,
                            width: double.infinity,
                            child: Center(
                              child: _retrying
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.textPrimary),
                                    )
                                  : Text(
                                      'Reintentar',
                                      style: GoogleFonts.inter(
                                        fontSize: AppTextSize.body,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // ── Cabecera del scanner: encima del overlay (en el Figma queda
          //    atenuada al 14 % cuando no hay conexión) y siempre tocable. ──
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.only(top: AppSpacing.s2, left: AppSpacing.s6, right: AppSpacing.s6),
              child: Opacity(
                opacity: _offline ? 0.14 : 1,
                child: Row(
                  children: [
                    SizedBox(
                      width: 44,
                      height: 44,
                      child: IconButton(
                        padding: const EdgeInsets.all(10),
                        onPressed: () => Navigator.of(context).pop(),
                        tooltip: 'Cerrar scanner',
                        icon: const StaffIcon(StaffIcons.x, color: AppColors.textPrimary),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.s3),
                    Expanded(
                      child: Text(
                        'ESCANEANDO · ${_event.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: AppTextSize.caption,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    if (!_offline) TextButton(onPressed: _openManual, child: const Text('Sin QR')),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Linterna. Solo aparece si el equipo permite manejarla (los navegadores no).
class _TorchButton extends StatelessWidget {
  const _TorchButton({required this.camera});

  final QrCamera camera;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: camera.state,
        builder: (context, state, _) {
          final on = state.torch;
          if (on == null || state.status != QrCameraStatus.running) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(left: AppSpacing.s5),
            child: Semantics(
              button: true,
              toggled: on,
              label: 'Linterna',
              excludeSemantics: true,
              child: Material(
                color: AppColors.bgInput,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: camera.toggleTorch,
                  child: SizedBox(
                    width: 56,
                    height: 56,
                    child: Center(
                      child: StaffIcon(
                        on ? StaffIcons.flashlight : StaffIcons.flashlightOff,
                        color: on ? AppColors.accentPrimary : AppColors.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
}

/// Por qué no hay imagen y qué hacer.
class _CameraProblem extends StatelessWidget {
  const _CameraProblem({required this.status, required this.onRetry});

  final QrCameraStatus status;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final (title, text) = switch (status) {
      QrCameraStatus.denied => (
          'Sin permiso para usar la cámara',
          'Permite la cámara para CHECK en los ajustes del navegador o del teléfono y vuelve a intentarlo.',
        ),
      QrCameraStatus.unsupported => (
          'No se encontró una cámara',
          'Usa un teléfono con cámara y un navegador actualizado.',
        ),
      _ => ('No se pudo abrir la cámara', 'Cierra otras aplicaciones que la estén usando y vuelve a intentarlo.'),
    };
    TextStyle style(double size, FontWeight weight, Color color) =>
        GoogleFonts.inter(fontSize: size, fontWeight: weight, color: color, height: 1.4);
    return Semantics(
      liveRegion: true,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.s6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, textAlign: TextAlign.center, style: style(AppTextSize.h3, FontWeight.w700, AppColors.textPrimary)),
              const SizedBox(height: AppSpacing.s3),
              Text(text, textAlign: TextAlign.center, style: style(AppTextSize.body, FontWeight.w400, AppColors.textSecondary)),
              const SizedBox(height: AppSpacing.s5),
              StaffButton(label: 'Reintentar cámara', variant: StaffButtonVariant.outline, onPressed: onRetry),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Visor de cámara" (520px, `bg-primary`): esquinas de 278px, línea de
/// escaneo de 2px y guía en pastilla. Todo centrado horizontalmente.
class _Viewfinder extends StatelessWidget {
  const _Viewfinder({
    required this.camera,
    required this.onSimulate,
    required this.realData,
    required this.reading,
    required this.sweep,
    required this.busy,
  });

  /// `null` en la demo.
  final QrCamera? camera;

  /// `null` si no se ofrece simulación.
  final Future<void> Function(String token)? onSimulate;
  final bool realData;
  final String? reading;
  final Animation<double> sweep;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final camera = this.camera;
    if (camera == null) return _frame(null);
    return ValueListenableBuilder(
      valueListenable: camera.state,
      builder: (context, state, _) => _frame(state.status),
    );
  }

  Widget _frame(QrCameraStatus? status) {
    final problem = switch (status) {
      QrCameraStatus.denied || QrCameraStatus.unsupported || QrCameraStatus.failed => true,
      _ => false,
    };
    return Container(
      width: double.infinity,
      color: AppColors.bgPrimary,
      child: LayoutBuilder(
        builder: (context, c) {
          // El Figma usa 520px de alto; en pantallas bajas se comprime el margen superior.
          final top = (c.maxHeight - 520).clamp(-70.0, 0.0) + 70;
          return Stack(
            children: [
              // Siempre en el árbol: al quitarla se apagaría la cámara.
              if (camera != null) Positioned.fill(key: const ValueKey('camara'), child: camera!.buildView()),
              if (problem) Positioned.fill(child: _CameraProblem(status: status!, onRetry: camera!.retry)),
              if (!problem) ...[
                Positioned(
                  top: top,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Semantics(
                      label: 'Visor de cámara',
                      child: SizedBox(
                        width: 278,
                        height: 278,
                        child: CustomPaint(painter: const _CornersPainter()),
                      ),
                    ),
                  ),
                ),
                if (reading != null)
                  Positioned(
                    top: top + 34, // QR de 210 centrado en el visor de 278
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Semantics(
                        label: 'Código QR de ejemplo',
                        child: QrImageView(
                          data: 'CHECK-SIMULACION-$reading',
                          size: 210,
                          padding: const EdgeInsets.all(AppSpacing.s4),
                          backgroundColor: Colors.white,
                        ),
                      ),
                    ),
                  ),
                AnimatedBuilder(
                  animation: sweep,
                  builder: (context, line) {
                    // En reposo, donde la dibuja el Figma (190 − 70); leyendo,
                    // baja y vuelve a subir sobre el QR.
                    final v = sweep.value;
                    final y = reading == null ? 120.0 : 40 + 198 * (v < 0.5 ? v * 2 : 2 - v * 2);
                    return Positioned(top: top + y, left: 0, right: 0, child: line!);
                  },
                  child: Center(
                    child: Container(
                      width: 252,
                      height: 2,
                      decoration: BoxDecoration(
                        color: AppColors.accentPrimary,
                        borderRadius: BorderRadius.circular(AppRadius.full),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  bottom: 68,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.all(AppSpacing.s3),
                      decoration: BoxDecoration(
                        color: AppColors.bgInput,
                        borderRadius: BorderRadius.circular(AppRadius.full),
                      ),
                      child: Text(
                        busy
                            ? 'Validando…'
                            : reading != null
                                ? 'Leyendo código…'
                                : status == QrCameraStatus.starting
                                    ? 'Abriendo la cámara…'
                                    : 'Apunta al código QR del ticket',
                        style: GoogleFonts.inter(fontSize: AppTextSize.body, color: AppColors.textPrimary, height: 1.4),
                      ),
                    ),
                  ),
                ),
              ],
              if (onSimulate != null && realData)
                const Positioned(top: 8, left: 0, right: 0, child: Center(child: SimulationNotice())),
              if (onSimulate != null)
                Positioned(
                  bottom: 8,
                  left: AppSpacing.s3,
                  right: AppSpacing.s3,
                  child: _SimulationBar(onToken: onSimulate!, enabled: !busy && reading == null),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Resultados de ejemplo, sin cámara.
class _SimulationBar extends StatelessWidget {
  const _SimulationBar({required this.onToken, required this.enabled});

  final Future<void> Function(String token) onToken;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    Widget chip(String label, String token) => TextButton(
          onPressed: enabled ? () => onToken(token) : null,
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            foregroundColor: AppColors.textPrimary,
          ),
          child: Text(label, style: GoogleFonts.inter(fontSize: AppTextSize.caption, fontWeight: FontWeight.w600)),
        );

    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('SIMULAR', style: GoogleFonts.inter(fontSize: 11, color: StaffColors.muted, letterSpacing: 0.6)),
        chip('Válido', 'VALID'),
        chip('Ya usado', 'USED'),
        chip('Inválido', 'NOPE'),
        chip('Sin red', 'OFFLINE'),
      ],
    );
  }
}

/// "Esquinas QR" (31:13): vector de 278px, trazo 4px `accent-primary`,
/// brazos de ~54px y radio ~20px, inset de 2px.
class _CornersPainter extends CustomPainter {
  const _CornersPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppColors.accentPrimary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    const inset = 2.0;
    const len = 54.0;
    const r = 20.0;
    final l = inset, t = inset, rt = size.width - inset, b = size.height - inset;

    canvas.drawPath(
      Path()
        ..moveTo(l, t + len)
        ..lineTo(l, t + r)
        ..quadraticBezierTo(l, t, l + r, t)
        ..lineTo(l + len, t),
      paint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(rt - len, t)
        ..lineTo(rt - r, t)
        ..quadraticBezierTo(rt, t, rt, t + r)
        ..lineTo(rt, t + len),
      paint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(l, b - len)
        ..lineTo(l, b - r)
        ..quadraticBezierTo(l, b, l + r, b)
        ..lineTo(l + len, b),
      paint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(rt - len, b)
        ..lineTo(rt - r, b)
        ..quadraticBezierTo(rt, b, rt, b - r)
        ..lineTo(rt, b - len),
      paint,
    );
  }

  @override
  bool shouldRepaint(_CornersPainter old) => false;
}

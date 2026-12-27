import 'dart:async';

import 'package:check/staff/data/qr_camera.dart';
import 'package:check/staff/data/staff_models.dart';
import 'package:check/staff/data/staff_repository.dart';
import 'package:check/staff/screens/scanner_screen.dart';
import 'package:check/staff/staff_scope.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeCamera implements QrCamera {
  FakeCamera([QrCameraState initial = const QrCameraState(QrCameraStatus.running)]) : _state = ValueNotifier(initial);

  final ValueNotifier<QrCameraState> _state;
  final _codes = StreamController<String>.broadcast(sync: true);
  int retries = 0;
  bool disposed = false;

  void read(String code) => _codes.add(code);
  void set(QrCameraState s) => _state.value = s;

  @override
  ValueListenable<QrCameraState> get state => _state;
  @override
  Stream<String> get codes => _codes.stream;
  @override
  Widget buildView() => const Text('imagen de la cámara');
  @override
  Future<void> retry() async => retries++;
  @override
  Future<void> toggleTorch() async => set(QrCameraState(_state.value.status, torch: !_state.value.torch!));
  @override
  void dispose() => disposed = true;
}

/// Puerta con una sola entrada por código, como la base.
class DoorRepo implements StaffRepository {
  final scanned = <String>[];
  final used = <String, DateTime>{};
  bool offline = false;

  @override
  Future<void> signOut() async {}
  @override
  Future<bool> isOnline() async => !offline;
  @override
  Future<List<StaffEvent>> assignedEvents() async => [];

  @override
  Future<ScanOutcome> scanQr({required String eventId, required String token}) async {
    scanned.add(token);
    if (offline) throw Exception('sin red');
    if (token == 'pendiente') return const ScanOutcome.denied(reason: 'Esta entrada está pendiente de pago.');
    final before = used[token];
    if (before != null) return ScanOutcome.alreadyRegistered(guestName: 'Ana', checkedInAt: before);
    used[token] = DateTime(2026, 12, 5, 21, 40);
    return ScanOutcome.success(guestName: 'Ana', checkedInAt: used[token]!);
  }

  final manual = <String>[];

  @override
  Future<List<StaffTicket>> searchTickets({required String eventId, required String query}) async => [
        for (final t in const [
          StaffTicket(id: 't1', guestName: 'Ana Paz', phoneLast4: '0412', paid: true),
          StaffTicket(id: 't2', guestName: 'Ana Ríos', paid: false),
          StaffTicket(id: 't3', guestName: 'Ana Usada', paid: true, used: true),
        ])
          if (t.guestName.contains(query)) t,
      ];

  @override
  Future<ScanOutcome> checkInManually({required String eventId, required String ticketId}) async {
    manual.add(ticketId);
    return ScanOutcome.success(guestName: 'Ana', checkedInAt: DateTime(2026, 12, 5, 22));
  }
}

void main() {
  final event =
      StaffEvent(id: 'real-1', name: 'Evento real', startsAt: DateTime(2026, 12, 5, 18), capacity: 50, checkins: 7);

  Future<void> open(WidgetTester tester, DoorRepo repo, FakeCamera camera, {bool simulation = false}) async {
    tester.view.physicalSize = const Size(400, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(StaffScope(
      repository: repo,
      child: MaterialApp(home: ScannerScreen(event: event, createCamera: () => camera, simulation: simulation)),
    ));
  }

  Future<void> result(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> back(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();
  }

  testWidgets('lee con la cámara, registra el ingreso y suma el contador', (tester) async {
    final repo = DoorRepo();
    final camera = FakeCamera();
    await open(tester, repo, camera);
    expect(find.text('imagen de la cámara'), findsOneWidget);
    expect(find.text('SIMULAR'), findsNothing);
    expect(find.text('7 / 50 ingresados'), findsOneWidget);

    camera.read('a');
    await result(tester);
    expect(find.text('ACCESO PERMITIDO'), findsOneWidget);
    expect(find.text('SIMULACIÓN · No registra ingresos'), findsNothing);
    await back(tester);
    expect(find.text('8 / 50 ingresados'), findsOneWidget);
    expect(repo.scanned, ['a']);

    await tester.pumpWidget(const SizedBox());
    expect(camera.disposed, isTrue);
  });

  testWidgets('el mismo QR quieto frente a la cámara se valida una sola vez', (tester) async {
    final repo = DoorRepo();
    final camera = FakeCamera();
    await open(tester, repo, camera);
    camera.read('a');
    for (var i = 0; i < 5; i++) {
      camera.read('a');
      await tester.pump(const Duration(milliseconds: 250));
    }
    await back(tester);
    camera.read('a');
    await result(tester);
    expect(repo.scanned, ['a']);

    // La siguiente persona entra sin esperar.
    camera.read('b');
    await result(tester);
    expect(find.text('ACCESO PERMITIDO'), findsOneWidget);
    expect(repo.scanned, ['a', 'b']);
    await back(tester);
  });

  testWidgets('un segundo ingreso con el mismo QR se rechaza', (tester) async {
    final repo = DoorRepo();
    final camera = FakeCamera();
    await open(tester, repo, camera);
    for (final (code, title) in [
      ('a', 'ACCESO PERMITIDO'),
      ('b', 'ACCESO PERMITIDO'),
      ('a', 'YA REGISTRADO'),
    ]) {
      camera.read(code);
      await result(tester);
      expect(find.text(title), findsOneWidget);
      await back(tester);
    }
    expect(find.text('9 / 50 ingresados'), findsOneWidget);
  });

  testWidgets('una entrada rechazada dice el motivo', (tester) async {
    final camera = FakeCamera();
    await open(tester, DoorRepo(), camera);
    camera.read('pendiente');
    await result(tester);
    expect(find.text('ACCESO DENEGADO'), findsOneWidget);
    expect(find.text('Esta entrada está pendiente de pago.'), findsOneWidget);
    await back(tester);
  });

  testWidgets('sin red no valida; al volver acepta el mismo código', (tester) async {
    final repo = DoorRepo()..offline = true;
    final camera = FakeCamera();
    await open(tester, repo, camera);
    camera.read('a');
    await result(tester);
    expect(find.text('Sin conexión a internet'), findsOneWidget);
    camera.read('a');
    await tester.pump();
    expect(repo.scanned, ['a']);

    repo.offline = false;
    await tester.tap(find.text('Reintentar'));
    await tester.pumpAndSettle();
    camera.read('a');
    await result(tester);
    expect(find.text('ACCESO PERMITIDO'), findsOneWidget);
    await back(tester);
  });

  testWidgets('explica por qué no hay cámara y permite reintentar', (tester) async {
    final camera = FakeCamera(const QrCameraState(QrCameraStatus.starting));
    await open(tester, DoorRepo(), camera);
    expect(find.text('Abriendo la cámara…'), findsOneWidget);

    for (final (status, title) in [
      (QrCameraStatus.denied, 'Sin permiso para usar la cámara'),
      (QrCameraStatus.unsupported, 'No se encontró una cámara'),
      (QrCameraStatus.failed, 'No se pudo abrir la cámara'),
    ]) {
      camera.set(QrCameraState(status));
      await tester.pump();
      expect(find.text(title), findsOneWidget);
    }
    await tester.tap(find.text('Reintentar cámara'));
    expect(camera.retries, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('la linterna solo aparece si el equipo la permite', (tester) async {
    final camera = FakeCamera();
    await open(tester, DoorRepo(), camera);
    expect(find.bySemanticsLabel('Linterna'), findsNothing);
    camera.set(const QrCameraState(QrCameraStatus.running, torch: false));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Linterna'));
    expect(camera.state.value.torch, isTrue);
  });

  testWidgets('ingreso manual: busca, pide confirmar y registra', (tester) async {
    final repo = DoorRepo();
    final camera = FakeCamera();
    await open(tester, repo, camera);
    await tester.tap(find.text('Sin QR'));
    await tester.pumpAndSettle();

    // Lo que vea la cámara mientras tanto no se valida.
    camera.read('x');
    await tester.pump();
    expect(repo.scanned, isEmpty);

    await tester.enterText(find.byType(TextField), 'Ana');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Teléfono terminado en 0412'), findsOneWidget);

    await tester.tap(find.text('Ana Usada')); // ya ingresó: no hace nada
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);

    await tester.tap(find.text('Ana Paz'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(repo.manual, isEmpty);

    await tester.tap(find.text('Ana Paz'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Registrar ingreso'));
    await result(tester);
    expect(find.text('ACCESO PERMITIDO'), findsOneWidget);
    await back(tester);

    await tester.tap(find.text('Ana Ríos')); // sin pagar: pide cobrar
    await tester.pumpAndSettle();
    expect(find.textContaining('Cobra la entrada antes'), findsOneWidget);
    await tester.tap(find.text('Ya cobré, registrar'));
    await result(tester);
    await back(tester);
    expect(repo.manual, ['t1', 't2']);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('Volver'));
    await tester.pumpAndSettle();
    camera.read('x');
    await result(tester);
    expect(repo.scanned, ['x']);
    await back(tester);
  });

  testWidgets('la simulación sobre datos reales no toca el repositorio', (tester) async {
    final repo = DoorRepo();
    await open(tester, repo, FakeCamera(), simulation: true);
    for (final (button, title) in [
      ('Válido', 'ACCESO PERMITIDO'),
      ('Ya usado', 'YA REGISTRADO'),
      ('Inválido', 'ACCESO DENEGADO'),
    ]) {
      await tester.tap(find.text(button));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text(title), findsOneWidget);
      expect(find.text('SIMULACIÓN · No registra ingresos'), findsWidgets);
      await back(tester);
    }
    expect(repo.scanned, isEmpty);
  });
}

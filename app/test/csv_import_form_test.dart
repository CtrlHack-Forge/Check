import 'dart:async';
import 'dart:convert';

import 'package:check/data/models.dart';
import 'package:check/utils/guest_csv.dart';
import 'package:check/widgets/csv_import_form.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'guest_csv_test.dart' show category, event;

class _Harness {
  final issued = <GuestRow>[];
  final saved = <String>[];
  bool saveWorks = true;
  bool closed = false;
  List<GuestItem> existing = const [];
  Future<void> Function(GuestRow row)? before;

  Future<void> open(WidgetTester tester, String csv) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (context) => Dialog(
              child: SingleChildScrollView(
                child: CsvImportForm(
                  event: event(),
                  categories: [category('g', 'General')],
                  categoriesRequired: true,
                  onBusy: (_) {},
                  onIssued: () {},
                  onClose: () {
                    closed = true;
                    Navigator.of(context).pop();
                  },
                  filesAvailable: true,
                  pick: ({required accept}) async => (name: 'lista.csv', bytes: utf8.encode(csv)),
                  save: (bytes, name, mime) {
                    if (saveWorks) saved.add(utf8.decode(bytes));
                    return saveWorks;
                  },
                  qrImage: (data) async => utf8.encode(data),
                  existing: () async => existing,
                  issue: (row) async {
                    await before?.call(row);
                    issued.add(row);
                    return CreatedTicket(ticketId: row.name, qrToken: 'qr-${row.name}', paymentStatus: row.paid ? 'paid' : 'pending');
                  },
                ),
              ),
            ),
          ),
          child: const Text('abrir'),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Elegir archivo CSV'));
    await tester.pumpAndSettle();
  }

  bool lastHas(String name) => saved.last.contains(base64Encode(utf8.encode('qr-$name')));
}

const three = 'nombre;pagado\nAna;si\nLuis;no\nEva;si\n';

void main() {
  testWidgets('revisa, emite a todos y descarga sus QR', (tester) async {
    final h = _Harness();
    await h.open(tester, three);
    expect(h.issued, isEmpty); // elegir el archivo no emite nada
    expect(find.textContaining('3 invitados listos'), findsOneWidget);
    expect(find.textContaining('Ya pagaron: 2. Por cobrar en puerta: 1.'), findsOneWidget);

    await tester.tap(find.text('Generar 3 tickets'));
    await tester.pumpAndSettle();
    expect(h.issued.map((r) => (r.name, r.paid, r.category!.id)), [('Ana', true, 'g'), ('Luis', false, 'g'), ('Eva', true, 'g')]);
    expect(h.saved, hasLength(1));
    expect(['Ana', 'Luis', 'Eva'].every(h.lastHas), isTrue);

    await tester.tap(find.text('Listo'));
    await tester.pumpAndSettle();
    expect(h.closed, isTrue);
  });

  testWidgets('con errores en el archivo no se puede emitir', (tester) async {
    final h = _Harness();
    await h.open(tester, 'nombre\nAna\n""\n"  ";x\n');
    expect(find.textContaining('Corrige el archivo'), findsOneWidget);
    await tester.tap(find.text('Generar tickets'));
    await tester.pumpAndSettle();
    expect(h.issued, isEmpty);
  });

  testWidgets('avisa si alguien ya tiene entrada, sin contar las canceladas', (tester) async {
    GuestItem guest(String name, String status) => GuestItem(
        id: name, eventId: 'e1', name: name, phone: null, paymentStatus: 'paid', ticketStatus: status, checkedInAt: null, eventName: '');
    final h = _Harness()..existing = [guest('ANA', 'issued'), guest('Luis', 'cancelled')];
    await h.open(tester, three);
    expect(find.textContaining('1 invitado del archivo ya tiene entrada'), findsOneWidget);
  });

  testWidgets('si falla a mitad, guarda lo emitido y continúa sin repetir', (tester) async {
    var fail = true;
    final h = _Harness();
    h.before = (row) async {
      if (row.name == 'Luis' && fail) throw const PostgrestException(message: 'plan_limit_tickets');
    };
    await h.open(tester, three);
    await tester.tap(find.text('Generar 3 tickets'));
    await tester.pumpAndSettle();
    expect(find.text('1 de 3 entradas emitidas'), findsOneWidget);
    expect(find.textContaining('línea 3 (Luis). Alcanzaste el límite'), findsOneWidget);
    expect(h.lastHas('Ana'), isTrue);

    fail = false;
    await tester.tap(find.text('Continuar con las 2 que faltan'));
    await tester.pumpAndSettle();
    expect(h.issued.map((r) => r.name), ['Ana', 'Luis', 'Eva']);
    expect(['Ana', 'Luis', 'Eva'].every(h.lastHas), isTrue); // el último archivo los trae todos
  });

  testWidgets('sin respuesta del servidor avisa de que pudo emitirse', (tester) async {
    final h = _Harness()..before = (_) => Completer<void>().future;
    await h.open(tester, three);
    await tester.tap(find.text('Generar 3 tickets'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.textContaining('pudo quedar emitida'), findsOneWidget);
    expect(h.saved, isEmpty);
  });

  testWidgets('se puede detener, y no se cierra mientras emite', (tester) async {
    final gate = Completer<void>();
    final h = _Harness()..before = (row) => row.name == 'Ana' ? gate.future : Future.value();
    await h.open(tester, three);
    await tester.tap(find.text('Generar 3 tickets'));
    await tester.pump();
    await tester.tapAt(const Offset(2, 2)); // fuera del diálogo
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(CsvImportForm), findsOneWidget);

    await tester.tap(find.text('Detener'));
    gate.complete();
    await tester.pumpAndSettle();
    expect(h.issued.map((r) => r.name), ['Ana']);
    expect(h.lastHas('Ana'), isTrue);
  });

  testWidgets('si la descarga falla, no deja cerrar sin confirmar', (tester) async {
    final h = _Harness()..saveWorks = false;
    await h.open(tester, three);
    await tester.tap(find.text('Generar 3 tickets'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(find.text('¿Cerrar sin guardar los QR?'), findsOneWidget);
    await tester.tap(find.text('Volver'));
    await tester.pumpAndSettle();

    h.saveWorks = true;
    await tester.tap(find.text('Descargar los QR'));
    await tester.pumpAndSettle();
    expect(h.lastHas('Eva'), isTrue);
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(find.byType(CsvImportForm), findsNothing);
  });
}

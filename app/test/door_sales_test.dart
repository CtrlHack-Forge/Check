import 'dart:convert';

import 'package:check/proto/data/proto_store.dart' show StaffPermission;
import 'package:check/staff/data/door_sales.dart';
import 'package:check/staff/data/mock_staff_repository.dart';
import 'package:check/staff/data/staff_access.dart';
import 'package:check/staff/data/staff_models.dart';
import 'package:check/staff/screens/door_sales_screen.dart';
import 'package:check/staff/screens/staff_events_screen.dart';
import 'package:check/staff/staff_scope.dart';
import 'package:check/theme/app_theme.dart';
import 'package:check/widgets/cash_report.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException, SupabaseClient;

/// Las reglas de la demo, con fallos a pedido.
class _Sales extends DemoDoorSales {
  final sent = <DoorSale>[];
  Object? failAfterSelling;
  Object? reject;
  List<CashSession> sessions = const [];

  @override
  Future<String?> sell(DoorSale s) async {
    sent.add(s);
    if (reject case final e?) throw e;
    final qr = await super.sell(s);
    if (failAfterSelling case final e?) {
      failAfterSelling = null;
      throw e;
    }
    return qr;
  }

  @override
  Future<List<CashSession>> report(String eventId) async => sessions;
}

final _event = StaffEvent(id: 'e', name: 'Fiesta', startsAt: DateTime(2026), capacity: 10, checkins: 0);

Future<void> _pump(WidgetTester t, Widget home, {Set<StaffPermission> permissions = const {...StaffPermission.values}}) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  t.view.physicalSize = const Size(390, 1100);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: AppTheme.dark,
    builder: (_, child) => StaffScope(
      repository: MockStaffRepository(),
      access: StaffAccess(permissions: permissions, active: true),
      child: child!,
    ),
    home: Scaffold(body: home),
  ));
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String text) async {
  await t.ensureVisible(find.text(text).last);
  await t.tap(find.text(text).last);
  await t.pumpAndSettle();
}

Finder _field(String label) => find.widgetWithText(TextField, label);

void main() {
  test('lee montos con coma o punto', () {
    expect([for (final s in ['100', ' 100,5 ', '0.50', '', '1.234', '-5', 'abc']) parseMoney(s)],
        [100, 100.5, 0.5, null, null, null, null]);
  });

  testWidgets('abre caja, vende con QR, vende con ingreso y cierra con diferencia', (t) async {
    final sales = _Sales();
    await _pump(t, DoorSalesScreen(event: _event, sales: sales));
    await t.enterText(_field('Efectivo inicial (Bs.)'), '100');
    await _tap(t, 'Abrir caja');

    await _tap(t, 'Ya cobré Bs. 50');
    expect(find.text('Escribe el nombre de la persona.'), findsOneWidget);
    await t.enterText(_field('Nombre'), ' Ana Paz ');
    await _tap(t, 'Ya cobré Bs. 50');
    expect(find.byType(QrImageView), findsOneWidget);
    await _tap(t, 'Ya tiene su QR');
    expect(sales.sent.single.guestName, 'Ana Paz');

    await _tap(t, 'VIP · Bs. 120');
    await _tap(t, 'QR o transferencia');
    await _tap(t, 'Entra ahora');
    await t.enterText(_field('Nombre'), 'Luis');
    await _tap(t, 'Ya cobré Bs. 120');
    expect(find.text('Vendida e ingresada'), findsOneWidget);
    expect(find.byType(QrImageView), findsNothing);
    await _tap(t, 'Listo');
    expect(sales.sent.last.method, PayMethod.transfer);
    expect(sales.sent.last.admit, isTrue);

    await _tap(t, 'Cerrar caja');
    await t.enterText(_field('Efectivo contado (Bs.)'), '140');
    await _tap(t, 'Cerrar caja');
    expect(find.textContaining('Faltan Bs. 10.'), findsOneWidget);
    await _tap(t, 'Cerrar con diferencia');
    expect(find.text('Explica la diferencia.'), findsOneWidget);
    await t.enterText(_field('Motivo de la diferencia'), 'Cambio mal dado');
    await _tap(t, 'Cerrar con diferencia');
    expect(find.textContaining('un faltante de Bs. 10'), findsOneWidget);
    expect(find.text('Abrir caja'), findsOneWidget);
  });

  testWidgets('si se corta la conexión solo deja repetir la misma venta', (t) async {
    final sales = _Sales()..failAfterSelling = Exception('corte');
    await sales.openCash('e', 0);
    await _pump(t, DoorSalesScreen(event: _event, sales: sales));
    await t.enterText(_field('Nombre'), 'Ana');
    await _tap(t, 'Ya cobré Bs. 50');
    expect(find.textContaining('No sabemos si la venta a Ana'), findsOneWidget);
    expect(t.widget<TextField>(_field('Nombre')).enabled, isFalse);
    await _tap(t, 'Reintentar la venta');
    await _tap(t, 'Ya tiene su QR');
    expect(sales.sent.map((s) => s.ticketId).toSet(), hasLength(1));
    expect((await sales.status('e')).session!.tickets, 1);
  });

  testWidgets('un rechazo de la base permite corregir', (t) async {
    final sales = _Sales()..reject = const PostgrestException(message: 'price_changed', code: 'P0001');
    await sales.openCash('e', 0);
    await _pump(t, DoorSalesScreen(event: _event, sales: sales));
    await t.enterText(_field('Nombre'), 'Ana');
    await _tap(t, 'Ya cobré Bs. 50');
    expect(find.textContaining('El precio de esa entrada cambió'), findsOneWidget);
    expect(t.widget<TextField>(_field('Nombre')).enabled, isTrue);
  });

  testWidgets('«Venta en puerta» solo aparece con permiso', (t) async {
    await _pump(t, const StaffEventsScreen(), permissions: {StaffPermission.scanQr, StaffPermission.viewEvents});
    expect(find.text('Venta en puerta'), findsNothing);
    await _pump(t, StaffEventsScreen(key: UniqueKey()), permissions: {StaffPermission.createTickets, StaffPermission.viewEvents});
    expect(find.text('Venta en puerta'), findsOneWidget);
  });

  testWidgets('el administrador ve las cajas y sus diferencias', (t) async {
    final at = DateTime.utc(2026, 12, 27, 2);
    final sales = _Sales();
    await _pump(t, CashReport(eventId: 'e', sales: sales));
    expect(find.byType(Text), findsNothing);
    sales.sessions = [
      CashSession(id: '1', opening: 0, openedAt: at, expected: 50, cash: 50, tickets: 1, seller: 'Eva'),
      CashSession(id: '2', opening: 0, openedAt: at, expected: 50, counted: 40, closedAt: at, reason: 'Cambio', seller: 'Luis'),
    ];
    await _pump(t, CashReport(key: UniqueKey(), eventId: 'e', sales: sales));
    expect(find.textContaining('Eva · '), findsOneWidget);
    expect(find.text('Cerrar esta caja'), findsOneWidget);
    expect(find.textContaining('Faltaron Bs. 10'), findsOneWidget);
  });

  test('habla con la base como esperan sus funciones', () async {
    final calls = <http.Request>[];
    Object reply = {};
    var status = 200;
    final client = SupabaseClient('http://x.test', 'k', httpClient: MockClient((r) async {
      calls.add(r);
      return http.Response(jsonEncode(reply), status, headers: {'content-type': 'application/json'}, request: r);
    }));
    addTearDown(client.dispose);
    final sales = SupabaseDoorSales(client);

    reply = {
      'can_sell': true,
      'session': {'id': 's', 'opening_amount': 10, 'opened_at': '2026-12-27T02:00:00+00:00', 'tickets': 1, 'cash': 50.5, 'transfer': 0, 'expected_cash': 60.5, 'counted_cash': null, 'closed_at': null, 'difference_reason': null},
      'types': [{'id': 't', 'name': 'General', 'price': 50, 'available': 3}],
    };
    final s = await sales.status('e');
    expect((s.session!.expected, s.session!.isOpen, s.types.single.available), (60.5, true, 3));

    reply = {'qr_token': 'abc'};
    final sale = DoorSale(eventId: 'e', type: s.types.single, guestName: 'Ana', method: PayMethod.cash, admit: false);
    expect(await sales.sell(sale), 'abc');
    expect(calls.last.url.path, endsWith('/rpc/sell_ticket'));
    expect(jsonDecode(calls.last.body), {
      'p_ticket_id': sale.ticketId, 'p_event_id': 'e', 'p_ticket_type_id': 't', 'p_guest_name': 'Ana',
      'p_guest_phone': null, 'p_method': 'cash', 'p_amount': 50, 'p_admit': false,
    });
    expect(sale.ticketId, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));

    status = 400;
    reply = {'code': 'P0001', 'message': 'difference_reason_required', 'hint': '-10.00'};
    await expectLater(sales.closeCash('s', 50), throwsA(isA<CashDifference>().having((d) => d.amount, 'monto', -10)));
  });
}

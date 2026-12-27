import 'dart:convert';

import 'package:check/staff/data/staff_models.dart';
import 'package:check/staff/data/supabase_staff_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const at = '2026-12-05T21:40:00+00:00';
  late List<http.Request> calls;

  /// Repositorio contra respuestas simuladas de la base.
  SupabaseStaffRepository repo(http.Response Function(http.Request) answer) {
    calls = [];
    return SupabaseStaffRepository(SupabaseClient(
      'http://base.test',
      'clave',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        calls.add(request);
        final r = answer(request);
        return http.Response.bytes(r.bodyBytes, r.statusCode,
            headers: {'content-type': 'application/json; charset=utf-8'}, request: request);
      }),
    ));
  }

  http.Response json(Object? body, [int status = 200]) => http.Response.bytes(utf8.encode(jsonEncode(body)), status);

  SupabaseStaffRepository answering(Map<String, dynamic> result, {bool statsFail = false}) => repo((r) {
        if (r.url.path.endsWith('/rpc/validate_qr')) return json(result);
        return statsFail ? json({'message': 'caída', 'code': 'XX000'}, 500) : json([{'checked_in': 8}]);
      });

  Future<ScanOutcome> scan(SupabaseStaffRepository r) => r.scanQr(eventId: 'ev', token: ' abc ');

  test('válido: envía el código y el evento, y trae el contador', () async {
    final r = answering({'result': 'valid', 'guest_name': 'Ana', 'checked_in_at': at});
    final o = await scan(r);
    expect(o.kind, ScanResultKind.success);
    expect(o.guestName, 'Ana');
    expect(o.checkedInAt!.toUtc(), DateTime.parse(at));
    expect(o.checkins, 8);
    expect(jsonDecode(calls.first.body), {'p_token': 'abc', 'p_event_id': 'ev'});
  });

  test('si falla el contador, el ingreso registrado sigue siendo válido', () async {
    final o = await scan(answering({'result': 'valid', 'guest_name': 'Ana', 'checked_in_at': at}, statsFail: true));
    expect(o.kind, ScanResultKind.success);
    expect(o.checkins, isNull);
  });

  test('reingreso: ya registrado, con la hora del primer ingreso', () async {
    final o = await scan(answering({'result': 'already_used', 'guest_name': 'Ana', 'checked_in_at': at}));
    expect(o.kind, ScanResultKind.alreadyRegistered);
    expect(o.checkedInAt!.toUtc(), DateTime.parse(at));
  });

  for (final (result, reason) in [
    ('wrong_event', 'otro evento'),
    ('cancelled', 'cancelada'),
    ('pending_payment', 'pendiente de pago'),
    ('event_inactive', 'no está activo'),
  ]) {
    test('$result se rechaza con su motivo', () async {
      final o = await scan(answering({'result': result}));
      expect(o.kind, ScanResultKind.denied);
      expect(o.reason, contains(reason));
    });
  }

  test('un código que no existe usa el mensaje general', () async {
    final o = await scan(answering({'result': 'invalid'}));
    expect(o.kind, ScanResultKind.denied);
    expect(o.reason, isNull);
  });

  test('búsqueda manual: solo lo que entrega la base', () async {
    final r = repo((_) => json([
          {'ticket_id': 't1', 'guest_name': 'Ana', 'phone_last4': '0412', 'payment_status': 'pending', 'status': 'issued'},
          {'ticket_id': 't2', 'guest_name': 'Ana', 'phone_last4': '', 'payment_status': 'paid', 'status': 'used'},
        ]));
    final found = await r.searchTickets(eventId: 'ev', query: ' Ana ');
    expect(jsonDecode(calls.single.body), {'p_event_id': 'ev', 'p_query': 'Ana'});
    expect([for (final t in found) (t.id, t.phoneLast4, t.paid, t.used, t.cancelled)],
        [('t1', '0412', false, false, false), ('t2', null, true, true, false)]);
  });

  for (final (result, kind) in [
    ('manual_checkin', ScanResultKind.success),
    ('payment_collected', ScanResultKind.success),
    ('already_used', ScanResultKind.alreadyRegistered),
    ('cancelled', ScanResultKind.denied),
  ]) {
    test('ingreso manual: $result', () async {
      final r = repo((r) => r.url.path.endsWith('/rpc/confirm_checkin')
          ? json({'result': result, 'guest_name': 'Ana', 'checked_in_at': at})
          : json([{'checked_in': 8}]));
      expect((await r.checkInManually(eventId: 'ev', ticketId: 't1')).kind, kind);
      expect(jsonDecode(calls.first.body), {'p_ticket_id': 't1'});
    });
  }

  test('ingreso manual con el evento en borrador: explica que no está activo', () async {
    final r = repo((_) => json({'message': 'event_inactive', 'code': 'P0001'}, 400));
    final o = await r.checkInManually(eventId: 'ev', ticketId: 't1');
    expect(o.kind, ScanResultKind.denied);
    expect(o.reason, contains('no está activo'));
  });

  test('los eventos terminados hace más de medio día no se listan', () async {
    await repo((_) => json(<Object>[])).assignedEvents();
    final q = calls.single.url.queryParameters;
    expect(q['status'], 'in.("active","live")');
    final from = DateTime.parse(q['ends_at']!.replaceFirst('gt.', ''));
    expect(DateTime.now().difference(from).inHours, 12);
  });

  test('sin permiso avisa aparte; una caída no se confunde con un rechazo', () async {
    await expectLater(
        scan(repo((_) => json({'message': 'forbidden', 'code': '42501'}, 403))), throwsA(isA<StaffForbidden>()));
    await expectLater(
        scan(repo((_) => json({'message': 'caída', 'code': 'XX000'}, 500))), throwsA(isA<PostgrestException>()));
  });
}

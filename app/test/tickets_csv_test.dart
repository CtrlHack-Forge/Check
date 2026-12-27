import 'dart:convert';

import 'package:check/data/models.dart';
import 'package:check/utils/tickets_csv.dart';
import 'package:flutter_test/flutter_test.dart';

GuestItem _ticket(String name, {String? phone, String payment = 'paid', String status = 'issued', DateTime? at, String event = 'Fiesta'}) =>
    GuestItem(id: '1', eventId: 'e', name: name, phone: phone, paymentStatus: payment, ticketStatus: status, checkedInAt: at, eventName: event);

void main() {
  List<String> lines(List<GuestItem> t) => const LineSplitter().convert(utf8.decode(ticketsCsv(t)));

  test('escribe títulos, estados y la hora de Bolivia', () {
    expect(ticketsCsv(const []).take(3), [0xEF, 0xBB, 0xBF]);
    expect(
      lines([
        _ticket('Ana Peña', phone: '+591 70012345', status: 'used', at: DateTime.utc(2026, 12, 27, 2, 5)),
        _ticket('Luis', payment: 'pending'),
        _ticket('Eva', status: 'cancelled'),
      ]).skip(1),
      [
        'Ana Peña;+591 70012345;Fiesta;Ingresó;Pagado;26/12/2026 22:05',
        'Luis;;Fiesta;Sin ingresar;Pendiente;',
        'Eva;;Fiesta;Cancelado;Pagado;',
      ],
    );
  });

  test('protege separadores, comillas y fórmulas', () {
    expect(lines([_ticket('Paz; "Ana"', event: '=1+1')]).last, '"Paz; ""Ana""";;\'=1+1;Sin ingresar;Pagado;');
    expect(lines([_ticket('@SUM(A1)', phone: '-2+3')]).last, "'@SUM(A1);'-2+3;Fiesta;Sin ingresar;Pagado;");
    expect(lines([_ticket(' =1+1')]).last, startsWith("' =1+1;"));
  });
}

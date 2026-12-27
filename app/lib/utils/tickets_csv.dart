import 'dart:convert';
import 'dart:typed_data';

import '../data/models.dart';
import 'format.dart';

/// Tickets como CSV para Excel en español (`;`, BOM y saltos de Windows). Nunca lleva
/// el QR: la base solo guarda su huella.
Uint8List ticketsCsv(List<GuestItem> tickets) {
  final rows = [
    ['invitado', 'telefono', 'evento', 'estado', 'pago', 'ingreso'],
    for (final t in tickets)
      [
        t.name,
        t.phone ?? '',
        t.eventName,
        switch (t.ticketStatus) { 'used' => 'Ingresó', 'cancelled' => 'Cancelado', _ => 'Sin ingresar' },
        t.paymentStatus == 'paid' ? 'Pagado' : 'Pendiente',
        _date(t.checkedInAt),
      ],
  ];
  return Uint8List.fromList(utf8.encode('\uFEFF${rows.map((r) => r.map(_cell).join(';')).join('\r\n')}\r\n'));
}

String _date(DateTime? utc) => utc == null ? '' : '${Fmt.dmy(Fmt.toLaPaz(utc))} ${Fmt.time(utc)}';

String _cell(String value) {
  var v = value;
  // Los nombres los escriben los compradores: sin el apóstrofo, Excel ejecutaría como
  // fórmula lo que empiece así. Un teléfono con «+» es solo un número.
  if (RegExp(r'^\s*[=+\-@\t\r]').hasMatch(v) && !RegExp(r'^\+[\d\s()\-]+$').hasMatch(v)) v = "'$v";
  return v.contains(RegExp('[;"\n\r]')) ? '"${v.replaceAll('"', '""')}"' : v;
}

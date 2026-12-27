import 'dart:convert';
import 'dart:typed_data';

import 'package:check/data/admin_repository.dart' show TicketCategory;
import 'package:check/data/models.dart';
import 'package:check/utils/guest_csv.dart';
import 'package:check/utils/qr_sheet.dart';
import 'package:flutter_test/flutter_test.dart';

EventItem event({bool paid = true}) => EventItem(
      id: 'e1', name: 'Fiesta', description: null, startsAt: DateTime.utc(2027), endsAt: DateTime.utc(2027, 1, 2),
      capacity: 100, accessType: paid ? 'paid' : 'free', ticketPrice: 50, dbStatus: 'active', ticketsTotal: 0,
      ticketsPaid: 0, ticketsPendingPayment: 0, checkins: 0, ticketsCancelled: 0, checkinsLastHour: 0,
    );

TicketCategory category(String id, String name, {int available = 50}) => TicketCategory(
      id: id, name: name, description: '', price: 50, capacity: 50, maxPerOrder: 6, active: true, available: available);

final general = category('g', 'General');
final vip = category('v', 'Área VIP', available: 1);

GuestCsv parse(String text, {bool paid = true, List<TicketCategory>? categories}) =>
    parseGuestCsv(utf8.encode(text), event: event(paid: paid), categories: categories ?? [general, vip]);

Matcher failsWith(String text) =>
    throwsA(isA<GuestCsvException>().having((e) => e.message, 'message', contains(text)));

void main() {
  test('lee nombre, teléfono, categoría y pago', () {
    final csv = parse('Nombre;Teléfono;Categoría;Pagado\nAna  Rojas;70012345;area vip;Sí\nLuis;;General;\n');
    expect(csv.errors, isEmpty);
    expect(csv.warnings, isEmpty);
    expect(csv.rows.map((r) => (r.line, r.name, r.phone, r.category!.id, r.paid)), [
      (2, 'Ana Rojas', '70012345', 'v', true),
      (3, 'Luis', null, 'g', false),
    ]);
  });

  test('acepta coma, tabulador, sep=, comillas, saltos dentro de celda y filas vacías', () {
    for (final text in ['nombre,telefono\r\n"Rojas, Ana",70012345\r\n', 'nombre\ttelefono\nRojas, Ana\t70012345']) {
      expect(parse(text, categories: [general]).rows.single.name, 'Rojas, Ana');
    }
    final csv = parse('sep=;\r\nnombre;categoria\r\n"Ana ""Nita""\r\nRojas";General\r\n;;\r\n\r\nLuis;General\r\n');
    expect(csv.errors, isEmpty);
    expect(csv.rows.map((r) => (r.line, r.name)), [(3, 'Ana "Nita" Rojas'), (7, 'Luis')]);
  });

  test('respeta las tildes en UTF-8 con BOM, ANSI y UTF-16', () {
    const text = 'nombre;categoria\nMaría Ñuñez;General';
    final utf16 = BytesBuilder()..add([0xFF, 0xFE]);
    for (final u in text.codeUnits) {
      utf16.add([u & 0xFF, u >> 8]);
    }
    for (final bytes in [Uint8List.fromList(utf8.encode('\uFEFF$text')), latin1.encode(text), utf16.toBytes()]) {
      expect(parseGuestCsv(bytes, event: event(), categories: [general]).rows.single.name, 'María Ñuñez');
    }
  });

  test('señala cada problema con su línea', () {
    final csv = parse('nombre;telefono;categoria;pagado\n'
        ';70012345;General;si\n'
        'Ana;7,00E+07;General;si\n'
        'Luis;;Palco;si\n'
        'Eva;;;si\n'
        'Leo;;General;quizás\n'
        'Mía;;General;si;sobra\n'
        '${'x' * 121};;General;\n');
    expect(csv.errors, [
      'Línea 2: falta el nombre.',
      'Línea 3: el teléfono «7,00E+07» no es válido.',
      'Línea 4: la categoría «Palco» no existe o no está activa.',
      'Línea 5: falta la categoría.',
      'Línea 6: en «pagado» escribe si o no.',
      'Línea 7: tiene más columnas que los títulos.',
      'Línea 8: el nombre es muy largo (máx. 120).',
    ]);
  });

  test('no deja pedir más entradas que cupos', () {
    final csv = parse('nombre;categoria\nAna;Área VIP\nLuis;Área VIP');
    expect(csv.errors, ['«Área VIP»: el archivo pide 2 entradas y quedan 1.']);
  });

  test('con una sola categoría no hace falta la columna; en evento gratis se ignora el pago', () {
    final csv = parse('nombre;pagado\nAna;quizás', paid: false, categories: [general]);
    expect(csv.errors, isEmpty);
    expect(csv.rows.single.category!.id, 'g');
    expect(csv.rows.single.paid, isFalse);
  });

  test('avisa de repetidos y de columnas que no se usan', () {
    final csv = parse('nombre;apellido\nAna;Rojas\nANA;Paz', categories: [general]);
    expect(csv.errors, isEmpty);
    expect(csv.warnings, hasLength(2));
    expect(csv.warnings.first, contains('«apellido»'));
    expect(csv.warnings.last, contains('líneas 3'));
  });

  test('rechaza archivos que no sirven', () {
    expect(() => parse(''), failsWith('vacío'));
    expect(() => parse('nombre;telefono\n'), failsWith('no tiene invitados'));
    expect(() => parse('Ana;70012345\nLuis;'), failsWith('Falta la columna «nombre»'));
    expect(() => parse('nombre;invitado\nAna;Ana'), failsWith('repetida'));
    expect(() => parse('nombre\n"Ana'), failsWith('comillas'));
    expect(() => parse('PK\u0003\u0004'), failsWith('Excel'));
    expect(() => parse('nombre\n${'Ana\n' * (kCsvMaxGuests + 1)}'), failsWith('máximo'));
    expect(parse('nombre\n${'Ana\n' * kCsvMaxGuests}', categories: [category('g', 'G', available: 500)]).rows, hasLength(kCsvMaxGuests));
  });

  test('la plantilla se puede volver a cargar sin errores', () {
    for (final paid in [true, false]) {
      final odd = [category('x', 'Mesa; "A"'), general];
      final csv = parseGuestCsv(guestCsvTemplate(event(paid: paid), odd), event: event(paid: paid), categories: odd);
      expect(csv.errors, isEmpty);
      expect(csv.warnings, isEmpty);
      expect(csv.rows.single.category!.id, 'x');
    }
  });

  test('la hoja de QR incluye a todos y escapa los nombres', () {
    final html = utf8.decode(qrSheetHtml(eventName: 'A & B', items: [
      QrSheetItem(name: '<script>x</script>"', detail: 'General', png: Uint8List.fromList([1, 2, 3])),
      QrSheetItem(name: 'Luis', detail: 'General', png: Uint8List.fromList([4])),
    ]));
    expect(html, isNot(contains('<script>')));
    expect(html, contains('A &amp; B'));
    expect('<article>'.allMatches(html), hasLength(2));
    expect(html, contains('data:image/png;base64,AQID'));
  });
}

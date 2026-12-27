import 'dart:convert';
import 'dart:typed_data';

import '../data/models.dart';
import '../data/admin_repository.dart' show TicketCategory;

/// Máximo de invitados por archivo: cada entrada es una llamada a la base.
const int kCsvMaxGuests = 500;

/// Máximo de caracteres que admiten `tickets.guest_name` y `guest_phone`.
const int _maxName = 120;
const int _maxPhone = 30;

/// El archivo entero no sirve (formato, columnas o tamaño).
class GuestCsvException implements Exception {
  const GuestCsvException(this.message);
  final String message;
  @override
  String toString() => message;
}

class GuestRow {
  const GuestRow({required this.line, required this.name, this.phone, this.category, this.paid = false});

  /// Línea del archivo, para que la persona la encuentre en su hoja.
  final int line;
  final String name;
  final String? phone;
  final TicketCategory? category;
  final bool paid;
}

class GuestCsv {
  const GuestCsv({required this.rows, required this.errors, required this.warnings});
  final List<GuestRow> rows;

  /// Impiden emitir: se corrige el archivo y se vuelve a elegir.
  final List<String> errors;
  final List<String> warnings;
}

/// Plantilla con `;`, el separador que usa Excel en español. Lleva BOM para que
/// Excel respete las tildes.
Uint8List guestCsvTemplate(EventItem event, List<TicketCategory> categories) {
  String cell(String v) => v.contains(RegExp('[;"\n\r]')) ? '"${v.replaceAll('"', '""')}"' : v;
  final category = categories.isEmpty ? null : cell(categories.first.name);
  final header = ['nombre', 'telefono', if (category != null) 'categoria', if (event.isPaid) 'pagado'];
  final sample = ['Valentina Quispe', '70012345', ?category, if (event.isPaid) 'si'];
  return Uint8List.fromList(utf8.encode('\uFEFF${header.join(';')}\r\n${sample.join(';')}\r\n'));
}

/// Lee los invitados y valida todo lo que se puede saber antes de emitir.
GuestCsv parseGuestCsv(Uint8List bytes, {required EventItem event, List<TicketCategory> categories = const []}) {
  final records = _records(_decode(bytes));
  if (records.isEmpty) throw const GuestCsvException('El archivo está vacío.');

  const known = {
    'nombre': 'name', 'nombre completo': 'name', 'nombre del invitado': 'name', 'invitado': 'name',
    'telefono': 'phone', 'celular': 'phone', 'whatsapp': 'phone',
    'categoria': 'category',
    'pagado': 'paid', 'pago': 'paid', 'ya pago': 'paid',
  };
  final columns = <String, int>{};
  final ignored = <String>[];
  final header = records.first.cells;
  for (var i = 0; i < header.length; i++) {
    final title = header[i].trim();
    if (title.isEmpty) continue;
    final field = known[_key(title)];
    if (field == null) {
      ignored.add('«$title»');
    } else if (columns.containsKey(field)) {
      throw GuestCsvException('La columna «$title» está repetida.');
    } else {
      columns[field] = i;
    }
  }
  if (!columns.containsKey('name')) {
    throw const GuestCsvException('Falta la columna «nombre». La primera fila debe tener los títulos, como en la plantilla.');
  }
  final data = records.skip(1).toList();
  if (data.isEmpty) throw const GuestCsvException('El archivo no tiene invitados debajo de los títulos.');
  if (data.length > kCsvMaxGuests) {
    throw GuestCsvException('El archivo tiene ${data.length} invitados y el máximo es $kCsvMaxGuests. Divídelo en varios.');
  }

  final rows = <GuestRow>[];
  final errors = <String>[];
  final seen = <String, int>{};
  final repeated = <int>[];
  final wanted = <String, int>{};
  for (final r in data) {
    void error(String m) => errors.add('Línea ${r.line}: $m');
    String cell(String field) {
      final i = columns[field];
      return i == null || i >= r.cells.length ? '' : r.cells[i].trim();
    }

    // Más celdas que títulos: casi siempre es un separador suelto que corre los datos.
    if (r.cells.skip(header.length).any((c) => c.trim().isNotEmpty)) {
      error('tiene más columnas que los títulos.');
      continue;
    }
    final name = cell('name').replaceAll(RegExp(r'\s+'), ' ');
    final phone = cell('phone');
    if (name.isEmpty) error('falta el nombre.');
    if (name.runes.length > _maxName) error('el nombre es muy largo (máx. $_maxName).');
    if (phone.isNotEmpty && (phone.length > _maxPhone || !RegExp(r'^\+?[\d\s()\-]{6,}$').hasMatch(phone))) {
      error('el teléfono «$phone» no es válido.');
    }

    TicketCategory? category;
    if (categories.isNotEmpty) {
      final text = cell('category');
      if (text.isEmpty && categories.length == 1) {
        category = categories.single;
      } else if (text.isEmpty) {
        error('falta la categoría.');
      } else {
        final matches = categories.where((c) => c.name.trim() == text).toList();
        if (matches.isEmpty) matches.addAll(categories.where((c) => _key(c.name) == _key(text)));
        if (matches.length == 1) {
          category = matches.single;
        } else {
          error('la categoría «$text» no existe o no está activa.');
        }
      }
      if (category != null) wanted[category.id] = (wanted[category.id] ?? 0) + 1;
    }

    var paid = false;
    if (event.isPaid) {
      final text = _key(cell('paid'));
      if (const {'si', 's', 'x', '1', 'pagado', 'true', 'verdadero'}.contains(text)) {
        paid = true;
      } else if (!const {'', 'no', 'n', '0', 'pendiente', 'false', 'falso'}.contains(text)) {
        error('en «pagado» escribe si o no.');
      }
    }

    final id = '${_key(name)}|${phone.replaceAll(RegExp(r'\D'), '')}';
    if (name.isNotEmpty && seen.containsKey(id)) repeated.add(r.line);
    seen[id] = r.line;
    rows.add(GuestRow(line: r.line, name: name, phone: phone.isEmpty ? null : phone, category: category, paid: paid));
  }
  for (final c in categories) {
    final n = wanted[c.id] ?? 0;
    final free = c.available ?? c.capacity;
    if (n > free) errors.add('«${c.name}»: el archivo pide $n entradas y quedan $free.');
  }
  return GuestCsv(rows: rows, errors: errors, warnings: [
    if (ignored.isNotEmpty) 'No se usarán estas columnas: ${ignored.join(', ')}.',
    if (repeated.isNotEmpty) 'Invitados repetidos en el archivo (líneas ${repeated.join(', ')}): cada uno recibirá otra entrada.',
  ]);
}

/// Clave para comparar textos escritos a mano: sin tildes, mayúsculas ni espacios de más.
String _key(String s) {
  const from = 'áéíóúüñ';
  const to = 'aeiouun';
  final out = StringBuffer();
  for (final c in s.trim().toLowerCase().replaceAll(RegExp(r'[\s_]+'), ' ').split('')) {
    final i = from.indexOf(c);
    out.write(i < 0 ? c : to[i]);
  }
  return out.toString();
}

/// Compara nombres de invitados con el mismo criterio que el archivo.
String guestKey(String name) => _key(name);

String _decode(Uint8List b) {
  if (b.length >= 2 && b[0] == 0x50 && b[1] == 0x4B) {
    throw const GuestCsvException('Ese archivo es de Excel. Guárdalo como CSV y vuelve a elegirlo.');
  }
  if (b.length >= 2 && b[0] == 0xFF && b[1] == 0xFE) {
    final units = [for (var i = 2; i + 1 < b.length; i += 2) b[i] | (b[i + 1] << 8)];
    return String.fromCharCodes(units);
  }
  String text;
  try {
    text = utf8.decode(b);
  } on FormatException {
    text = latin1.decode(b); // «CSV» a secas de Excel en Windows
  }
  return text.startsWith('\uFEFF') ? text.substring(1) : text;
}

class _Record {
  const _Record(this.line, this.cells);
  final int line;
  final List<String> cells;
}

/// Separa filas y celdas (RFC 4180, con `;`, `,` o tabulador). Omite las filas vacías.
List<_Record> _records(String text) {
  var start = 0;
  var line = 1;
  String? sep;
  final hint = RegExp(r'^sep=(.)\r?\n').firstMatch(text); // línea que añade Excel
  if (hint != null) {
    sep = hint[1];
    start = hint.end;
    line = 2;
  }
  if (sep == null) {
    final header = text.split(RegExp(r'\r\n|\r|\n')).firstWhere((l) => l.trim().isNotEmpty, orElse: () => '');
    int count(String s) => s.allMatches(header).length;
    sep = ([';', ',', '\t']..sort((a, b) => count(b) - count(a))).first;
  }

  final out = <_Record>[];
  var cells = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  var rowLine = line;
  void endCell() {
    cells.add(cell.toString());
    cell.clear();
  }

  void endRow() {
    endCell();
    if (cells.any((c) => c.trim().isNotEmpty)) out.add(_Record(rowLine, cells));
    cells = [];
  }

  for (var i = start; i < text.length; i++) {
    final c = text[i];
    final newline = c == '\n' || c == '\r';
    if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
    if (newline) line++;
    if (quoted) {
      if (c != '"') {
        cell.write(newline ? '\n' : c);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (c == '"' && cell.toString().trim().isEmpty) {
      cell.clear();
      quoted = true;
    } else if (newline) {
      endRow();
      rowLine = line;
    } else if (c == sep) {
      endCell();
    } else {
      cell.write(c);
    }
  }
  if (quoted) throw GuestCsvException('Hay unas comillas sin cerrar desde la línea $rowLine.');
  endRow();
  return out;
}

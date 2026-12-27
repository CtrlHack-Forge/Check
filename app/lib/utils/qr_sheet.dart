import 'dart:convert';
import 'dart:typed_data';

/// Entrada ya emitida, con su QR en PNG.
class QrSheetItem {
  const QrSheetItem({required this.name, required this.detail, required this.png});
  final String name;
  final String detail;
  final Uint8List png;
}

/// Página HTML autónoma (sin internet) con un QR por invitado: se puede imprimir
/// y cada QR se descarga como imagen para enviarlo.
Uint8List qrSheetHtml({required String eventName, required List<QrSheetItem> items}) {
  final esc = const HtmlEscape().convert;
  final b = StringBuffer('''
<!DOCTYPE html>
<html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>QR · ${esc(eventName)}</title>
<style>
body{font:16px system-ui,sans-serif;margin:24px;color:#111;background:#fff}
main{display:grid;grid-template-columns:repeat(auto-fill,minmax(220px,1fr));gap:16px}
article{border:1px solid #bbb;border-radius:12px;padding:16px;text-align:center;break-inside:avoid;overflow-wrap:anywhere}
img{width:100%;max-width:220px;height:auto}h2{font-size:18px;margin:8px 0 4px}p{margin:4px 0}
@media print{.no-print{display:none}body{margin:0}}
</style></head><body>
<h1>${esc(eventName)}</h1>
<p class="no-print"><strong>Guarda este archivo en privado:</strong> quien tenga un QR puede entrar con él. CHECK no puede volver a mostrarlos.</p>
<main>
''');
  for (var i = 0; i < items.length; i++) {
    final it = items[i];
    final src = 'data:image/png;base64,${base64Encode(it.png)}';
    final safe = it.name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '');
    b.write('<article><img src="$src" alt="QR de ${esc(it.name)}"><h2>${esc(it.name)}</h2><p>${esc(it.detail)}</p>'
        '<p class="no-print"><a download="${esc('QR ${i + 1} $safe.png')}" href="$src">Descargar imagen</a></p></article>\n');
  }
  b.write('</main></body></html>\n');
  return Uint8List.fromList(utf8.encode(b.toString()));
}

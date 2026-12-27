import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'local_file_error.dart';

const bool canUseLocalFiles = true;

/// Abre el selector del navegador. `null` si la persona lo cancela.
Future<({String name, Uint8List bytes})?> pickLocalFile({required String accept}) async {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = accept;
  final chosen = Completer<web.File?>();
  void done(web.File? f) {
    if (!chosen.isCompleted) chosen.complete(f);
  }

  input.addEventListener('change', ((web.Event _) => done(input.files?.item(0))).toJS);
  input.addEventListener('cancel', ((web.Event _) => done(null)).toJS);
  input.click();
  final file = await chosen.future;
  if (file == null) return null;
  // Un CSV de 500 invitados pesa unos KB: algo mucho mayor no es una lista.
  if (file.size > 2 * 1024 * 1024) throw const LocalFileTooBig();
  final buffer = await file.arrayBuffer().toDart;
  return (name: file.name, bytes: buffer.toDart.asUint8List());
}

bool saveLocalFile(Uint8List bytes, String fileName, String mime) {
  final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mime));
  final url = web.URL.createObjectURL(blob);
  web.HTMLAnchorElement()
    ..href = url
    ..download = fileName
    ..click();
  // Se libera después: revocarla al instante puede cortar una descarga grande.
  Timer(const Duration(minutes: 1), () => web.URL.revokeObjectURL(url));
  return true;
}

// Elegir y guardar archivos en el equipo. Solo en web; en otras plataformas haría
// falta una dependencia nueva, así que [canUseLocalFiles] es `false`.
export 'local_file_error.dart';
export 'local_files_stub.dart' if (dart.library.js_interop) 'local_files_web.dart';

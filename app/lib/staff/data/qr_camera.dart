import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

enum QrCameraStatus {
  starting,
  running,

  /// La persona o el sistema negaron el permiso.
  denied,

  /// No hay cámara, o el navegador no la ofrece (p. ej. página sin https).
  unsupported,
  failed,
}

class QrCameraState {
  const QrCameraState(this.status, {this.torch});
  final QrCameraStatus status;

  /// `null` si el equipo no permite manejar la linterna.
  final bool? torch;
}

/// Cámara que lee QR. La pantalla solo conoce esta interfaz, así se puede probar
/// sin cámara.
abstract class QrCamera {
  ValueListenable<QrCameraState> get state;

  /// Texto de cada QR leído; el mismo código se repite mientras esté a la vista.
  Stream<String> get codes;
  Widget buildView();
  Future<void> retry();
  Future<void> toggleTorch();
  void dispose();
}

class MobileQrCamera implements QrCamera {
  MobileQrCamera() {
    if (kIsWeb) {
      // Copia propia del lector que se usa donde el navegador no trae uno.
      MobileScannerPlatform.instance.setBarcodeLibraryScriptUrl('scanner/zxing-reader.js');
    }
    _controller.addListener(_sync);
  }

  final _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  final _state = ValueNotifier(const QrCameraState(QrCameraStatus.starting));

  void _sync() {
    final v = _controller.value;
    final error = v.error;
    final status = error != null
        ? switch (error.errorCode) {
            MobileScannerErrorCode.permissionDenied => QrCameraStatus.denied,
            MobileScannerErrorCode.unsupported => QrCameraStatus.unsupported,
            _ => QrCameraStatus.failed,
          }
        : v.isRunning
            ? QrCameraStatus.running
            : QrCameraStatus.starting;
    _state.value = QrCameraState(status, torch: switch (v.torchState) {
      TorchState.unavailable => null,
      TorchState.on => true,
      _ => false,
    });
  }

  @override
  ValueListenable<QrCameraState> get state => _state;

  @override
  Stream<String> get codes => _controller.barcodes
      .map((c) => c.barcodes.map((b) => b.rawValue?.trim() ?? '').where((v) => v.isNotEmpty).firstOrNull)
      .where((v) => v != null)
      .cast<String>();

  @override
  Widget buildView() => MobileScanner(
        controller: _controller,
        errorBuilder: (_, _) => const SizedBox.expand(),
        placeholderBuilder: (_) => const SizedBox.expand(),
      );

  @override
  Future<void> retry() async {
    try {
      await _controller.start();
    } on MobileScannerException {
      // Ya queda reflejado en [state], o hay otro arranque en curso.
    }
  }

  @override
  Future<void> toggleTorch() => _controller.toggleTorch();

  @override
  void dispose() {
    _controller.removeListener(_sync);
    unawaited(_controller.dispose());
    _state.dispose();
  }
}

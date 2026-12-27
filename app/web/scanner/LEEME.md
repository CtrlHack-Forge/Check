# Lector de QR para navegadores sin `BarcodeDetector` (iPhone, Firefox)

Copia de `zxing-wasm` 3.1.8 (MIT, ver `LICENSE.txt`), servida desde la app para no depender de un
CDN en la puerta. Chrome y Edge en Android usan su lector propio y no descargan esto.

La versión debe ser la que usa `mobile_scanner` (`web_library_versions.dart`). Al actualizar ese
paquete: copiar `dist/iife/reader/index.js` y `dist/reader/zxing_reader.wasm`, y conservar el
bloque final de `zxing-reader.js` (`locateFile`).

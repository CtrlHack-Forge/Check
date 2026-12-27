import 'dart:typed_data';

const bool canUseLocalFiles = false;

Future<({String name, Uint8List bytes})?> pickLocalFile({required String accept}) async => null;

bool saveLocalFile(Uint8List bytes, String fileName, String mime) => false;

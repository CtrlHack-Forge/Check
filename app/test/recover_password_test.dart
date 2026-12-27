import 'package:check/screens/recover_password_screen.dart';
import 'package:check/services/errors.dart';
import 'package:check/services/mfa_service.dart';
import 'package:check/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException;

class _Mfa extends MfaService {
  _Mfa([this.factor]);
  final String? factor;
  final codes = <String>[];

  @override
  Future<String?> verifiedFactorId() async => factor;
  @override
  Future<void> verify(String factorId, String code) async {
    codes.add(code);
    if (code != '123456') throw AuthException('Invalid TOTP code entered', code: 'mfa_verification_failed');
  }
}

Future<void> _pump(WidgetTester t, Widget home) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  t.view.physicalSize = const Size(700, 1600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(theme: AppTheme.dark, home: home));
  await t.pump(const Duration(seconds: 2));
}

void main() {
  testWidgets('pide el enlace sin revelar si la cuenta existe y espera para reenviar', (t) async {
    final sent = <String>[];
    await _pump(t, RecoverPasswordScreen(email: 'ana@local', request: (e) async => sent.add(e)));
    await t.tap(find.text('Enviar enlace'));
    await t.pump();
    expect(find.text('Escribe un correo válido.'), findsOneWidget);
    expect(sent, isEmpty);

    await t.enterText(find.byType(TextField), ' ana@local.com ');
    await t.tap(find.text('Enviar enlace'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(sent, ['ana@local.com']);
    expect(find.textContaining('Si ana@local.com tiene una cuenta'), findsOneWidget);
    expect(find.textContaining('Enviar otra vez en'), findsOneWidget);

    await t.pump(const Duration(seconds: 61));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Enviar otra vez'), findsOneWidget);
  });

  testWidgets('valida y guarda la contraseña nueva', (t) async {
    final saved = <String>[];
    await _pump(t, NewPasswordScreen(mfa: _Mfa(), save: (p) async => saved.add(p)));
    expect(find.byType(TextFormField), findsNWidgets(2));
    await t.enterText(find.byType(TextFormField).at(0), 'corta');
    await t.enterText(find.byType(TextFormField).at(1), 'otra');
    await t.tap(find.text('Guardar contraseña'));
    await t.pump();
    expect(find.text('Las contraseñas no coinciden'), findsOneWidget);
    expect(find.textContaining('Mínimo 8'), findsOneWidget);
    expect(saved, isEmpty);

    await t.enterText(find.byType(TextFormField).at(0), 'frase de prueba');
    await t.enterText(find.byType(TextFormField).at(1), 'frase de prueba');
    await t.tap(find.text('Guardar contraseña'));
    await t.pump();
    expect(saved, ['frase de prueba']);
  });

  testWidgets('con segundo factor pide el código antes, y no lo repite si falla el guardado', (t) async {
    final mfa = _Mfa('f1');
    var attempts = 0;
    await _pump(
      t,
      NewPasswordScreen(
        mfa: mfa,
        save: (_) async {
          if (++attempts == 1) throw AuthException('x', code: 'same_password');
        },
      ),
    );
    await t.enterText(find.byType(TextFormField).at(0), 'frase de prueba');
    await t.enterText(find.byType(TextFormField).at(1), 'frase de prueba');
    await t.enterText(find.byType(TextFormField).at(2), '000000');
    await t.tap(find.text('Guardar contraseña'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(attempts, 0);
    expect(find.textContaining('autenticador no es correcto'), findsOneWidget);

    await t.enterText(find.byType(TextFormField).at(2), '123456');
    await t.tap(find.text('Guardar contraseña'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('distinta de la anterior'), findsOneWidget);
    await t.tap(find.text('Guardar contraseña'));
    await t.pump();
    expect(attempts, 2);
    expect(mfa.codes, ['000000', '123456']);
  });

  test('explica un enlace vencido o abierto en otro navegador', () {
    expect(friendlyError(AuthException('Email link is invalid or has expired')), contains('enlace no es válido'));
    expect(friendlyError(AuthException('Code verifier could not be found in local storage.')), contains('mismo navegador'));
    expect(friendlyError(AuthException('Token has expired or is invalid')), contains('código'));
  });
}

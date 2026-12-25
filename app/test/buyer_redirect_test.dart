import 'package:check/config/site_config.dart';
import 'package:check/main.dart';
import 'package:check/screens/buyer_redirect_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('la dirección del sitio conserva y codifica el evento', () {
    expect(buyerSiteUri().toString(), '$kSiteUrl/eventos.html');
    expect(buyerSiteUri('').toString(), '$kSiteUrl/eventos.html');
    expect(buyerSiteUri('abc-1').toString(), '$kSiteUrl/eventos.html?evento=abc-1');
    expect(buyerSiteUri('a&demo#x').queryParameters, {'evento': 'a&demo#x'});
  });

  test('solo /comprar se redirige al arrancar', () {
    expect(buyerRedirectFor('/comprar'), buyerSiteUri());
    expect(buyerRedirectFor('/comprar?evento=e1'), buyerSiteUri('e1'));
    for (final route in ['/', '/registro?origen=prueba', '/login', '/comprar/otro']) {
      expect(buyerRedirectFor(route), isNull, reason: route);
    }
  });

  testWidgets('abre el sitio una sola vez y muestra la dirección', (tester) async {
    final opened = <Uri>[];
    await tester.pumpWidget(MaterialApp(
      home: BuyerRedirectScreen(
        eventId: 'e1',
        open: (uri) {
          opened.add(uri);
          return true;
        },
      ),
    ));
    await tester.pump();
    expect(opened, [buyerSiteUri('e1')]);
    expect(find.text('$kSiteUrl/eventos.html?evento=e1'), findsOneWidget);
  });

  testWidgets('fuera de la demo, /comprar no vende: lleva al sitio', (tester) async {
    await tester.pumpWidget(MaterialApp(home: buyerEntry('e1', demo: false)));
    expect(find.byType(BuyerRedirectScreen), findsOneWidget);
  });
}

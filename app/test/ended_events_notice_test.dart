import 'package:check/data/models.dart';
import 'package:check/widgets/admin_scaffold.dart' show BadgeStatus;
import 'package:check/widgets/ended_events_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

EventItem _event(String name, String status, Duration endsIn) {
  final end = DateTime.now().toUtc().add(endsIn);
  return EventItem.fromMap({
    'id': name, 'name': name, 'description': null, 'status': status,
    'starts_at': end.subtract(const Duration(hours: 5)).toIso8601String(), 'ends_at': end.toIso8601String(),
    'capacity': 10, 'access_type': 'free', 'ticket_price': 0, 'tickets_total': 0, 'tickets_paid': 0,
    'tickets_pending_payment': 0, 'checkins': 0, 'tickets_cancelled': 0, 'checkins_last_hour': 0,
  });
}

void main() {
  const past = Duration(hours: -1), future = Duration(hours: 1);

  test('solo termina un evento abierto cuya hora de fin pasó', () {
    expect(_event('a', 'active', past).status, BadgeStatus.terminado);
    expect(_event('a', 'live', past).status, BadgeStatus.terminado);
    expect(_event('a', 'active', future).status, BadgeStatus.activo);
    expect(_event('a', 'finished', past).status, BadgeStatus.cerrado);
    expect(_event('a', 'draft', past).status, BadgeStatus.borrador);
    expect(_event('a', 'active', past).canClose, isTrue);
  });

  testWidgets('avisa cuáles son y lleva a los eventos', (t) async {
    var opened = 0;
    Future<void> pump(List<EventItem> events) => t.pumpWidget(
        MaterialApp(home: Scaffold(body: EndedEventsNotice(events: events, onReview: () => opened++))));

    await pump([_event('Vigente', 'active', future), _event('Cerrado', 'finished', past)]);
    expect(find.byType(Text), findsNothing);

    await pump([_event('Vigente', 'active', future), _event('Olvidado', 'active', past)]);
    expect(find.text('Un evento ya terminó y sigue abierto'), findsOneWidget);
    expect(find.text('Olvidado'), findsOneWidget);
    await t.tap(find.text('Ver eventos'));
    expect(opened, 1);

    await pump([for (var i = 1; i <= 5; i++) _event('E$i', 'live', past)]);
    expect(find.text('E1, E2, E3 y 2 más'), findsOneWidget);
  });
}

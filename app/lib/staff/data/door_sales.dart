import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../config/demo_mode.dart';

enum PayMethod {
  cash('Efectivo'),
  transfer('QR o transferencia');

  const PayMethod(this.label);
  final String label;
}

/// Caja de una persona en un evento: lo que cobró desde que la abrió.
class CashSession {
  const CashSession({
    required this.id,
    required this.opening,
    required this.openedAt,
    this.tickets = 0,
    this.cash = 0,
    this.transfer = 0,
    required this.expected,
    this.counted,
    this.closedAt,
    this.reason,
    this.seller,
  });

  factory CashSession.fromMap(Map<String, dynamic> m) => CashSession(
        id: m['id'] as String,
        opening: _num(m['opening_amount']),
        openedAt: DateTime.parse(m['opened_at'] as String).toUtc(),
        tickets: (m['tickets'] as num).toInt(),
        cash: _num(m['cash']),
        transfer: _num(m['transfer']),
        expected: _num(m['expected_cash']),
        counted: m['counted_cash'] == null ? null : _num(m['counted_cash']),
        closedAt: m['closed_at'] == null ? null : DateTime.parse(m['closed_at'] as String).toUtc(),
        reason: m['difference_reason'] as String?,
        seller: m['seller_name'] as String?,
      );

  static double _num(Object? v) => (v as num).toDouble();

  final String id;
  final double opening;
  final DateTime openedAt;
  final int tickets;
  final double cash;
  final double transfer;

  /// Efectivo que debería haber: monto inicial más cobros en efectivo.
  final double expected;
  final double? counted;
  final DateTime? closedAt;
  final String? reason;
  final String? seller;

  bool get isOpen => closedAt == null;
  double get difference => (counted ?? expected) - expected;
}

class SaleType {
  const SaleType({required this.id, required this.name, required this.price, required this.available});
  final String id;
  final String name;
  final double price;
  final int available;
}

class DoorSaleStatus {
  const DoorSaleStatus({required this.canSell, this.session, required this.types});
  final bool canSell;
  final CashSession? session;
  final List<SaleType> types;
}

/// Una venta. [ticketId] se genera una sola vez: repetir la misma venta tras un corte de
/// conexión no emite otra entrada.
class DoorSale {
  DoorSale({
    required this.eventId,
    required this.type,
    required this.guestName,
    this.guestPhone,
    required this.method,
    required this.admit,
  }) : ticketId = _uuid();

  final String ticketId;
  final String eventId;
  final SaleType type;
  final String guestName;
  final String? guestPhone;
  final PayMethod method;

  /// Registra también el ingreso: la persona entra ahora y no necesita QR.
  final bool admit;

  static String _uuid() {
    final r = Random.secure();
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }
}

/// Al cerrar, el efectivo contado no coincide y falta explicarlo.
class CashDifference implements Exception {
  const CashDifference(this.amount);

  /// Contado menos esperado: negativo si falta.
  final double amount;
}

/// Ventas presenciales y caja (migración 24).
abstract class DoorSales {
  static final DoorSales instance = kDemo ? DemoDoorSales() : SupabaseDoorSales();

  Future<DoorSaleStatus> status(String eventId);
  Future<void> openCash(String eventId, double opening);

  /// Devuelve el código del QR, o `null` si ya se registró el ingreso.
  Future<String?> sell(DoorSale sale);

  /// Lanza [CashDifference] si no cuadra y no hay [reason].
  Future<CashSession> closeCash(String sessionId, double counted, {String? reason});

  /// Todas las cajas del evento, para el administrador.
  Future<List<CashSession>> report(String eventId);
}

class SupabaseDoorSales implements DoorSales {
  SupabaseDoorSales([SupabaseClient? client]) : _client = client;

  final SupabaseClient? _client;

  Future<dynamic> _rpc(String name, Map<String, dynamic> params) =>
      (_client ?? Supabase.instance.client).rpc(name, params: params).timeout(const Duration(seconds: 12));

  Map<String, dynamic> _map(Object? v) => Map<String, dynamic>.from(v! as Map);

  @override
  Future<DoorSaleStatus> status(String eventId) async {
    final m = _map(await _rpc('door_sale_status', {'p_event_id': eventId}));
    return DoorSaleStatus(
      canSell: m['can_sell'] == true,
      session: m['session'] == null ? null : CashSession.fromMap(_map(m['session'])),
      types: [
        for (final t in (m['types'] as List).map(_map))
          SaleType(
            id: t['id'] as String,
            name: t['name'] as String,
            price: (t['price'] as num).toDouble(),
            available: (t['available'] as num).toInt(),
          ),
      ],
    );
  }

  @override
  Future<void> openCash(String eventId, double opening) =>
      _rpc('open_cash', {'p_event_id': eventId, 'p_opening_amount': opening});

  @override
  Future<String?> sell(DoorSale s) async => _map(await _rpc('sell_ticket', {
        'p_ticket_id': s.ticketId,
        'p_event_id': s.eventId,
        'p_ticket_type_id': s.type.id,
        'p_guest_name': s.guestName,
        'p_guest_phone': s.guestPhone,
        'p_method': s.method.name,
        'p_amount': s.type.price,
        'p_admit': s.admit,
      }))['qr_token'] as String?;

  @override
  Future<CashSession> closeCash(String sessionId, double counted, {String? reason}) async {
    try {
      return CashSession.fromMap(_map(await _rpc('close_cash', {
        'p_session_id': sessionId,
        'p_counted_cash': counted,
        'p_reason': reason,
      })));
    } on PostgrestException catch (e) {
      if (e.message.contains('difference_reason_required')) throw CashDifference(double.tryParse(e.hint ?? '') ?? 0);
      rethrow;
    }
  }

  @override
  Future<List<CashSession>> report(String eventId) async => [
        for (final s in await _rpc('event_cash_report', {'p_event_id': eventId}) as List) CashSession.fromMap(_map(s)),
      ];
}

/// Demo: en memoria, con las mismas reglas.
class DemoDoorSales implements DoorSales {
  final _types = <String, int>{'General': 24, 'VIP': 6};
  final _sold = <String>{};
  CashSession? _open;

  List<SaleType> get _list => [
        SaleType(id: 'General', name: 'General', price: 50, available: _types['General']!),
        SaleType(id: 'VIP', name: 'VIP', price: 120, available: _types['VIP']!),
      ];

  @override
  Future<DoorSaleStatus> status(String eventId) async =>
      DoorSaleStatus(canSell: true, session: _open, types: _list);

  @override
  Future<void> openCash(String eventId, double opening) async =>
      _open = CashSession(id: 'demo', opening: opening, openedAt: DateTime.now().toUtc(), expected: opening);

  @override
  Future<String?> sell(DoorSale s) async {
    final o = _open!;
    if (_sold.add(s.ticketId)) {
      _types[s.type.id] = _types[s.type.id]! - 1;
      final cash = s.method == PayMethod.cash ? s.type.price : 0.0;
      _open = CashSession(
        id: o.id,
        opening: o.opening,
        openedAt: o.openedAt,
        tickets: o.tickets + 1,
        cash: o.cash + cash,
        transfer: o.transfer + s.type.price - cash,
        expected: o.expected + cash,
      );
    }
    return s.admit ? null : 'DEMO-NO-VALIDO-${s.ticketId}';
  }

  @override
  Future<CashSession> closeCash(String sessionId, double counted, {String? reason}) async {
    final o = _open!;
    if (counted != o.expected && (reason ?? '').trim().isEmpty) throw CashDifference(counted - o.expected);
    _open = null;
    return CashSession(
      id: o.id,
      opening: o.opening,
      openedAt: o.openedAt,
      tickets: o.tickets,
      cash: o.cash,
      transfer: o.transfer,
      expected: o.expected,
      counted: counted,
      closedAt: DateTime.now().toUtc(),
      reason: reason,
    );
  }

  @override
  Future<List<CashSession>> report(String eventId) async => const [];
}

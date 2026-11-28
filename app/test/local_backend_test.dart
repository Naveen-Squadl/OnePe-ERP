import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:onepe_pos/core/api.dart';
import 'package:onepe_pos/core/local_backend.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final b = LocalBackend.instance;
  late String token;
  Future<dynamic> call(String m, String p, {Map<String, dynamic>? q, Object? body}) =>
      b.handle(m, p, query: q, body: body, token: token);

  test('demo data, checkout, cancel, reports', () async {
    token = '';
    final login = await b.handle('POST', '/auth/login', body: {'email': 'demo@onepe.local', 'password': 'Demo@1234'});
    token = login['token'];
    expect(login['shop']['name'], 'OnePe Demo Wine Shop');
    expect(login['shop']['features']['credit'], false);
    expect(login['user']['permissions'], contains('bills.create'));

    final products = await call('GET', '/products') as List;
    expect(products.length, 35);
    expect(products.any((p) => (p['name'] as String).toLowerCase().contains('cake')), false);
    for (final p in products) {
      expect(p['stock'], inInclusiveRange(20, 50), reason: p['name']);
      expect(p['imageUrl'], startsWith('asset:assets/demo_products/'));
      expect(File((p['imageUrl'] as String).substring(6)).existsSync(), true, reason: p['imageUrl']);
    }
    final cats = await call('GET', '/categories') as List;
    expect(cats.map((c) => c['name']), containsAll(['Beer', 'Whisky', 'Expenses']));

    final beer = products.firstWhere((p) => p['name'] == 'Kingfisher Strong Beer 650ml');
    final stockBefore = beer['stock'] as num;
    final bill = await call('POST', '/bills/checkout', body: {
      'id': '11111111-1111-4111-8111-111111111111',
      'items': [
        {'productId': beer['id'], 'quantity': 2, 'soldPrice': 1},
      ],
      'paymentMethod': 'UPI',
    });
    expect(bill['totalAmount'], 400); // item price wins over the sent price
    expect(bill['billNo'], startsWith('ODW-MAIN-'));
    final after = await call('GET', '/products/${beer['id']}');
    expect(after['stock'], stockBefore - 2);

    // Idempotent replay
    final again = await call('POST', '/bills/checkout', body: {'id': bill['id'], 'items': [{'productId': beer['id'], 'quantity': 5}]});
    expect(again['billNo'], bill['billNo']);

    // Credit is off → short payment without customer rejected
    await expectLater(
      call('POST', '/bills/checkout', body: {'id': '22222222-2222-4222-8222-222222222222', 'items': [{'productId': beer['id'], 'quantity': 1}], 'receivedAmount': 10}),
      throwsA(isA<ApiException>()),
    );

    await call('POST', '/bills/${bill['id']}/cancel', body: {'reason': 'Wrong item'});
    expect((await call('GET', '/products/${beer['id']}'))['stock'], stockBefore);
    await call('POST', '/bills/${bill['id']}/restore');
    expect((await call('GET', '/products/${beer['id']}'))['stock'], stockBefore - 2);

    final summary = await call('GET', '/reports/summary', q: {'preset': 'last7'});
    expect(summary['transactions'], greaterThan(30));
    expect(summary['byPaymentMethod']['UPI'], greaterThan(0));
    for (final r in ['sales-matrix', 'customer-sales', 'outstanding', 'user-sales', 'inventory', 'gst', 'purchases', 'branch-sales']) {
      await call('GET', '/reports/$r', q: {'preset': 'month'});
    }
    final bills = await call('GET', '/bills', q: {'status': 'completed'}) as List;
    expect(bills.first['id'], bill['id']);

    final stock = await call('POST', '/stock/adjust', body: {'productId': beer['id'], 'mode': 'add', 'quantity': 10});
    expect(stock['stock'], stockBefore + 8);
    expect((await call('GET', '/stock/history', q: {'productId': beer['id']}) as List).isNotEmpty, true);
    await call('POST', '/stock/inward', body: {'productId': beer['id'], 'quantity': 5});

    final cust = await call('POST', '/customers', body: {'name': 'Test', 'phone': '9123456789'});
    await call('POST', '/customers/${cust['id']}/payments', body: {'amount': 100});
    final ledger = await call('GET', '/customers/${cust['id']}/ledger');
    expect(ledger['closing'], -100);

    final sups = await call('GET', '/suppliers') as List;
    expect(sups.length, 1);
    final po = await call('POST', '/purchases', body: {
      'supplierId': sups.first['id'], 'status': 'PENDING',
      'items': [{'productId': beer['id'], 'quantity': 12, 'unitPrice': 150}],
    });
    await call('POST', '/purchases/${po['id']}/inward', body: {});
    expect((await call('GET', '/users'))['users'].length, 2);
    expect((await call('GET', '/branches'))['branches'].length, 1);
    await call('PUT', '/shop', body: {'settings': {'gstInclusive': true}});
    expect((await call('GET', '/auth/me'))['shop']['settings']['storageLocations'], ['Counter', 'Godown']);
    final p = await call('POST', '/products', body: {'name': 'Test Item', 'basePrice': 99, 'openingStock': 4});
    expect(p['stock'], 4);
    expect((await call('GET', '/products', q: {'q': '890900'}) as List).length, 0);
    final byCode = await call('GET', '/products/barcode/${beer['barcode']}');
    expect(byCode['id'], beer['id']);
  });
}

part of 'local_backend.dart';

/// Demo data for the offline build: a Tamil Nadu retail liquor outlet (TASMAC-style IMFL / beer / wine
/// catalogue, sold at MRP, no GST – liquor is outside GST), opening stock, one depot purchase and a week
/// of sample sales so the dashboard and reports have something to show.
/// Logins: demo@onepe.local / Demo@1234 (admin), cashier@onepe.local / Cashier@123.
/// Prices are indicative demo MRPs, barcodes are made up.
extension _DemoSeed on LocalBackend {
  static const _products = <(String, String, double, String, String)>[
    // name, category, MRP, HSN, unit
    ('Kingfisher Strong Beer 650ml', 'Beer', 200, '2203', 'btl'),
    ('Kingfisher Premium Lager 650ml', 'Beer', 190, '2203', 'btl'),
    ('Budweiser Magnum Strong 650ml', 'Beer', 240, '2203', 'btl'),
    ('Tuborg Strong Beer 650ml', 'Beer', 200, '2203', 'btl'),
    ('Heineken Lager 650ml', 'Beer', 250, '2203', 'btl'),
    ('Kingfisher Ultra 500ml Can', 'Beer', 180, '2203', 'can'),
    ("McDowell's No.1 Brandy 180ml", 'Brandy', 170, '2208', 'btl'),
    ("McDowell's No.1 Brandy 375ml", 'Brandy', 330, '2208', 'btl'),
    ("McDowell's No.1 Brandy 750ml", 'Brandy', 650, '2208', 'btl'),
    ('Mansion House Brandy 180ml', 'Brandy', 190, '2208', 'btl'),
    ('Mansion House Brandy 750ml', 'Brandy', 740, '2208', 'btl'),
    ('Honey Bee Brandy 180ml', 'Brandy', 160, '2208', 'btl'),
    ("Officer's Choice Whisky 180ml", 'Whisky', 160, '2208', 'btl'),
    ("Officer's Choice Whisky 750ml", 'Whisky', 620, '2208', 'btl'),
    ('Royal Stag Whisky 180ml', 'Whisky', 230, '2208', 'btl'),
    ('Royal Stag Whisky 375ml', 'Whisky', 450, '2208', 'btl'),
    ('Royal Stag Whisky 750ml', 'Whisky', 880, '2208', 'btl'),
    ('Imperial Blue Whisky 180ml', 'Whisky', 220, '2208', 'btl'),
    ('Imperial Blue Whisky 750ml', 'Whisky', 860, '2208', 'btl'),
    ('Royal Challenge Whisky 180ml', 'Whisky', 230, '2208', 'btl'),
    ("Blenders Pride Whisky 180ml", 'Whisky', 340, '2208', 'btl'),
    ("Blenders Pride Whisky 750ml", 'Whisky', 1300, '2208', 'btl'),
    ('8PM Whisky 180ml', 'Whisky', 160, '2208', 'btl'),
    ('Old Monk XXX Rum 180ml', 'Rum', 200, '2208', 'btl'),
    ('Old Monk XXX Rum 750ml', 'Rum', 760, '2208', 'btl'),
    ("McDowell's No.1 Celebration Rum 180ml", 'Rum', 190, '2208', 'btl'),
    ('Bacardi White Rum 750ml', 'Rum', 1150, '2208', 'btl'),
    ('Magic Moments Vodka 180ml', 'Vodka', 240, '2208', 'btl'),
    ('Magic Moments Vodka 750ml', 'Vodka', 940, '2208', 'btl'),
    ('Smirnoff Vodka 750ml', 'Vodka', 1250, '2208', 'btl'),
    ('Romanov Vodka 180ml', 'Vodka', 160, '2208', 'btl'),
    ('Blue Riband Gin 180ml', 'Gin', 190, '2208', 'btl'),
    ('Greater Than London Dry Gin 750ml', 'Gin', 1400, '2208', 'btl'),
    ('Sula Shiraz Red Wine 750ml', 'Wine', 950, '2204', 'btl'),
    ('Big Banyan Merlot Red Wine 750ml', 'Wine', 800, '2204', 'btl'),
  ];

  /// File name of the bundled product picture (assets/demo_products, made by a script – generic bottles, no logos).
  static String _slug(String name) => name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');

  static const _categories = ['Beer', 'Brandy', 'Whisky', 'Rum', 'Vodka', 'Gin', 'Wine'];

  /// EAN-13 with a valid check digit (so barcode scanning works in the demo).
  static String _ean(int n) {
    final base = '890900${n.toString().padLeft(6, '0')}';
    var sum = 0;
    for (var i = 0; i < 12; i++) {
      sum += int.parse(base[i]) * (i.isEven ? 1 : 3);
    }
    return '$base${(10 - sum % 10) % 10}';
  }

  /// Both demo shops (the login screen picks one): the TASMAC-style wine shop and the restaurant.
  void _seedDemo() {
    _seedWineShop();
    _seedRestaurant();
  }

  void _seedWineShop() {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 8));
    _clock = start.add(const Duration(hours: 9));
    try {
      final shopId = _id();
      _c('shops').add({
        'id': shopId,
        'name': 'OnePe Demo Wine Shop',
        'ownerName': 'Shop Supervisor',
        'ownerEmail': 'demo@onepe.local',
        'address': 'Shop No. 1234, Anna Salai, Chennai, Tamil Nadu 600002',
        'contactNumber': '9876543210',
        'gstNumber': null,
        'upiId': null,
        'logoUrl': null,
        'thanksNote': 'Thank you! Drink responsibly. Sale to persons below 21 years is prohibited.',
        'shopType': 'RETAIL',
        'isActive': true,
        'plan': 'PREMIUM',
        'maxUsers': 10,
        'maxBranches': 3,
        'subscriptionStart': _ts,
        'subscriptionExpiry': LocalBackend._iso(now.add(const Duration(days: 365))),
        'settings': {
          // Liquor counters sell for cash / UPI / card only: no credit, no loyalty.
          'features': {'credit': false, 'loyalty': false, 'batches': false, 'barcode': true, 'locations': true},
          'storageLocations': ['Counter', 'Godown'],
          'gstInclusive': false,
          'showLogoAndShop': true,
          'showBillDetails': true,
          'showCustomerAccount': false,
        },
        'lastLoginAt': null,
        'createdAt': _ts,
        'updatedAt': _ts,
      });
      final branchId = _id();
      _c('branches').add({
        'id': branchId,
        'shopId': shopId,
        'name': 'Anna Salai Outlet',
        'code': 'MAIN',
        'address': 'Anna Salai, Chennai',
        'contactNumber': null,
        'upiId': null,
        'tableNames': <String>[],
        'printer': <String, dynamic>{},
        'isMain': true,
        'isActive': true,
        'createdAt': _ts,
        'updatedAt': _ts,
      });
      J user(String name, String email, String password, String role) {
        final u = <String, dynamic>{
          'id': _id(),
          'shopId': shopId,
          'branchId': branchId,
          'name': name,
          'email': email,
          'password': password,
          'role': role,
          'isActive': true,
          'lastLoginAt': null,
          'createdAt': _ts,
          'updatedAt': _ts,
        };
        _c('users').add(u);
        return u;
      }

      final admin = user('Shop Supervisor', 'demo@onepe.local', 'Demo@1234', 'ADMIN');
      final cashier = user('Counter Salesman', 'cashier@onepe.local', 'Cashier@123', 'CASHIER');

      final cats = <String, String>{};
      for (final (i, name) in _categories.indexed) {
        final id = _id();
        cats[name] = id;
        _c('categories').add({'id': id, 'shopId': shopId, 'name': name, 'isStockCategory': true, 'isExpenseCategory': false, 'sortOrder': i, 'createdAt': _ts, 'updatedAt': _ts});
      }
      _c('categories').add({'id': _id(), 'shopId': shopId, 'name': 'Expenses', 'isStockCategory': false, 'isExpenseCategory': true, 'sortOrder': 99, 'createdAt': _ts, 'updatedAt': _ts});

      final products = <J>[];
      for (final (i, (name, cat, mrp, hsn, unit)) in _products.indexed) {
        final p = <String, dynamic>{
          'id': _id(),
          'shopId': shopId,
          'categoryId': cats[cat],
          'name': name,
          'barcode': _ean(i + 1),
          'hsnCode': hsn,
          'unit': unit,
          'basePrice': mrp,
          'maxPrice': null,
          'purchasePrice': _r2(mrp * 0.82),
          'gstPercent': 0.0,
          'isIgst': false,
          'isPriceVariable': false,
          'trackStock': true,
          'lowStockThreshold': 12.0,
          'storageLocation': 'Counter',
          'imageUrl': 'asset:assets/demo_products/${_slug(name)}.png',
          'branchScope': 'ALL',
          'isActive': true,
          'createdAt': _ts,
          'updatedAt': _ts,
        };
        _c('products').add(p);
        products.add(p);
        _ensurePb(p['id'], branchId);
      }

      // A week of counter sales (12 noon – 10 pm), mostly walk-in – planned first so opening stock can be chosen
      // to leave every item with 20–50 in stock at the end.
      final rnd = _Rand(2026);
      final methods = ['CASH', 'CASH', 'CASH', 'UPI', 'UPI', 'UPI', 'CARD'];
      final sales = <(DateTime, List<J>, String, J)>[];
      final sold = <String, double>{};
      for (var day = 6; day >= 0; day--) {
        final date = DateTime(now.year, now.month, now.day).subtract(Duration(days: day));
        final count = 8 + rnd.next(8) + (date.weekday >= 5 ? 6 : 0);
        final times = List.generate(count, (_) => date.add(Duration(minutes: 12 * 60 + rnd.next(10 * 60)))).where((t) => t.isBefore(now)).toList()
          ..sort();
        for (final t in times) {
          final lines = <J>[];
          final picks = 1 + rnd.next(3);
          for (var k = 0; k < picks; k++) {
            final p = products[rnd.next(products.length)];
            if (lines.any((l) => l['productId'] == p['id'])) continue;
            final beer = p['categoryId'] == cats['Beer'];
            final qty = beer ? 1 + rnd.next(4) : 1 + rnd.next(2);
            lines.add({'productId': p['id'], 'quantity': qty});
            sold[p['id']] = (sold[p['id']] ?? 0) + qty;
          }
          sales.add((t, lines, methods[rnd.next(methods.length)], rnd.next(3) == 0 ? admin : cashier));
        }
      }

      // Depot purchase two days in: 12 of each beer / quarter (first 10 items).
      final purchased = {
        for (final p in products.where((p) => p['categoryId'] == cats['Beer'] || (p['name'] as String).contains('180ml')).take(10)) p['id'] as String: 12.0,
      };
      for (final p in products) {
        final target = 20 + rnd.next(31); // stock left after the demo sales: 20–50
        _inwardBatch(
          _MoveCtx(shopId, branchId, admin, note: 'Opening stock'),
          productId: p['id'],
          productName: p['name'],
          quantity: target + (sold[p['id']] ?? 0) - (purchased[p['id']] ?? 0),
          batchNumber: 'OPENING',
          purchasePrice: p['purchasePrice'],
          location: 'Counter',
          type: 'manual_add',
        );
      }

      _clock = start.add(const Duration(days: 2, hours: 10));
      final depot = _newSupplier(shopId, name: 'IMFL Depot – Chennai North', phone: '9444000000', address: 'Chennai');
      final ctx = _Ctx(this, _Req('POST', const ['purchases'], const {}, const {}, null, branchId), admin);
      _createPurchase(ctx, {
        'supplierId': depot['id'],
        'invoiceNumber': 'DEPOT-INV-4471',
        'status': 'RECEIVED',
        'location': 'Godown',
        'items': [
          for (final p in products.where((p) => purchased.containsKey(p['id'])))
            {'productId': p['id'], 'quantity': purchased[p['id']], 'unitPrice': p['purchasePrice']},
        ],
        'amountPaid': 0,
      });
      final purchase = _c('purchases').last;
      _clock = start.add(const Duration(days: 3, hours: 11));
      _c('supplierPayments').add({
        'id': _id(),
        'shopId': shopId,
        'supplierId': depot['id'],
        'amount': purchase['totalAmount'],
        'method': 'BANK',
        'note': 'Paid by NEFT',
        'userId': admin['id'],
        'createdAt': _ts,
      });
      depot['currentBalance'] = 0.0;

      _newCustomer(shopId, name: 'Ravi Kumar', phone: '9000000001');
      _newCustomer(shopId, name: 'Senthil', phone: '9000000002');

      for (final (t, lines, method, user) in sales) {
        _clock = t;
        _checkout(user, shopId, branchId, _checkoutInput({'id': _id(), 'items': lines, 'paymentMethod': method, 'billDate': t.toIso8601String()}));
      }
    } finally {
      _clock = null;
    }
  }
}

/// Small deterministic random generator (same demo data on every device).
class _Rand {
  int _s;
  _Rand(this._s);
  int next(int max) {
    _s = (_s * 1103515245 + 12345) & 0x7fffffff;
    return _s % max;
  }
}

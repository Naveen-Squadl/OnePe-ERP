part of 'local_backend.dart';

/// Second demo shop for the offline build: a South + North Indian restaurant ("OnePe Demo Restaurant",
/// business type RESTAURANT → tables + KOT on). Dishes are sold without stock (made to order), bottled
/// water / soft drinks are stocked and bought from a distributor. Menu prices exclude 5 % GST (restaurant rate).
/// Logins: restaurant@onepe.local / Demo@1234 (admin), captain@onepe.local / Cashier@123.
/// Pictures: assets/demo_products/`rest_<slug>.png`, drawn by app/tool/make_restaurant_images.py (same names).
extension _RestaurantSeed on LocalBackend {
  static const _menu = <(String, String, double, bool)>[
    // name, category, price (excl. GST), stocked item?
    ('Idli (2 pcs)', 'South Indian', 40, false),
    ('Medu Vada (2 pcs)', 'South Indian', 50, false),
    ('Plain Dosa', 'South Indian', 70, false),
    ('Masala Dosa', 'South Indian', 90, false),
    ('Ghee Roast Dosa', 'South Indian', 120, false),
    ('Onion Uttapam', 'South Indian', 90, false),
    ('Ven Pongal', 'South Indian', 70, false),
    ('Poori Masala', 'South Indian', 80, false),
    ('Parotta with Salna', 'South Indian', 80, false),
    ('Chicken Chettinad', 'South Indian', 260, false),
    ('Paneer Butter Masala', 'North Indian', 220, false),
    ('Kadai Paneer', 'North Indian', 220, false),
    ('Palak Paneer', 'North Indian', 210, false),
    ('Dal Makhani', 'North Indian', 180, false),
    ('Dal Tadka', 'North Indian', 150, false),
    ('Chole Masala', 'North Indian', 160, false),
    ('Butter Chicken', 'North Indian', 280, false),
    ('Paneer Tikka', 'Starters', 230, false),
    ('Gobi Manchurian', 'Starters', 160, false),
    ('Chicken 65', 'Starters', 220, false),
    ('Tandoori Chicken (Half)', 'Starters', 260, false),
    ('Veg Biryani', 'Biryani', 190, false),
    ('Chicken Biryani', 'Biryani', 250, false),
    ('Mutton Biryani', 'Biryani', 340, false),
    ('South Indian Meals', 'Meals & Rice', 150, false),
    ('North Indian Thali', 'Meals & Rice', 220, false),
    ('Jeera Rice', 'Meals & Rice', 130, false),
    ('Curd Rice', 'Meals & Rice', 90, false),
    ('Butter Naan', 'Breads', 50, false),
    ('Garlic Naan', 'Breads', 60, false),
    ('Tandoori Roti', 'Breads', 30, false),
    ('Aloo Paratha', 'Breads', 80, false),
    ('Gulab Jamun (2 pcs)', 'Desserts', 60, false),
    ('Rasmalai (2 pcs)', 'Desserts', 80, false),
    ('Rava Kesari', 'Desserts', 50, false),
    ('Filter Coffee', 'Beverages', 30, false),
    ('Masala Chai', 'Beverages', 25, false),
    ('Sweet Lassi', 'Beverages', 70, false),
    ('Fresh Lime Soda', 'Beverages', 60, false),
    ('Mineral Water 1L', 'Beverages', 20, true),
    ('Soft Drink 300ml', 'Beverages', 40, true),
  ];

  static const _categories = ['South Indian', 'North Indian', 'Starters', 'Biryani', 'Meals & Rice', 'Breads', 'Desserts', 'Beverages'];

  static const _tables = ['T1', 'T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'T8', 'Family 1', 'Family 2'];

  static String _slug(String name) => 'rest_${name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '')}';

  void _seedRestaurant() {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 8));
    _clock = start.add(const Duration(hours: 8));
    try {
      final shopId = _id();
      _c('shops').add({
        'id': shopId,
        'name': 'OnePe Demo Restaurant',
        'ownerName': 'Restaurant Manager',
        'ownerEmail': 'restaurant@onepe.local',
        'address': 'No. 56, Cathedral Road, Chennai, Tamil Nadu 600086',
        'contactNumber': '9876500000',
        'gstNumber': null,
        'upiId': null,
        'logoUrl': null,
        'thanksNote': 'Thank you for dining with us! Visit again.',
        'shopType': 'RESTAURANT',
        'isActive': true,
        'plan': 'PREMIUM',
        'maxUsers': 10,
        'maxBranches': 3,
        'subscriptionStart': _ts,
        'subscriptionExpiry': LocalBackend._iso(now.add(const Duration(days: 365))),
        'settings': {
          'features': {'tables': true, 'kot': true, 'stock': true, 'batches': false, 'purchases': true, 'credit': true, 'loyalty': false},
          'tableNames': _tables,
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
        'name': 'Cathedral Road',
        'code': 'MAIN',
        'address': 'Cathedral Road, Chennai',
        'contactNumber': null,
        'upiId': null,
        'tableNames': _tables,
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

      final admin = user('Restaurant Manager', 'restaurant@onepe.local', 'Demo@1234', 'ADMIN');
      final captain = user('Captain', 'captain@onepe.local', 'Cashier@123', 'CASHIER');

      final cats = <String, String>{};
      for (final (i, name) in _categories.indexed) {
        final id = _id();
        cats[name] = id;
        _c('categories').add({'id': id, 'shopId': shopId, 'name': name, 'isStockCategory': name == 'Beverages', 'isExpenseCategory': false, 'sortOrder': i, 'createdAt': _ts, 'updatedAt': _ts});
      }
      _c('categories').add({'id': _id(), 'shopId': shopId, 'name': 'Expenses', 'isStockCategory': false, 'isExpenseCategory': true, 'sortOrder': 99, 'createdAt': _ts, 'updatedAt': _ts});

      final products = <J>[];
      for (final (name, cat, price, stocked) in _menu) {
        final p = <String, dynamic>{
          'id': _id(),
          'shopId': shopId,
          'categoryId': cats[cat],
          'name': name,
          'barcode': null,
          'hsnCode': stocked ? '2201' : '996331',
          'unit': stocked ? 'btl' : 'plate',
          'basePrice': price,
          'maxPrice': null,
          'purchasePrice': stocked ? _r2(price * 0.6) : null,
          'gstPercent': 5.0,
          'isIgst': false,
          'isPriceVariable': false,
          'trackStock': stocked,
          'lowStockThreshold': stocked ? 24.0 : 0.0,
          'storageLocation': null,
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
      J byName(String n) => products.firstWhere((p) => p['name'] == n);

      // Day parts: breakfast tiffin, lunch, dinner – each with its own likely dishes.
      final tiffin = products.where((p) => p['categoryId'] == cats['South Indian'] && p['name'] != 'Chicken Chettinad').toList();
      final drinks = products.where((p) => p['categoryId'] == cats['Beverages']).toList();
      final mains = products.where((p) => !tiffin.contains(p) && !drinks.contains(p) && p['categoryId'] != cats['Desserts']).toList();
      final desserts = products.where((p) => p['categoryId'] == cats['Desserts']).toList();
      final breads = products.where((p) => p['categoryId'] == cats['Breads']).toList();

      final rnd = _Rand(2027);
      final methods = ['CASH', 'CASH', 'UPI', 'UPI', 'UPI', 'CARD'];
      final sales = <(DateTime, List<J>, String, J, String?)>[];
      final sold = <String, double>{};
      List<J> order(bool breakfast, int guests) {
        final lines = <J>[];
        void add(J p, int qty) {
          final l = lines.where((l) => l['productId'] == p['id']).firstOrNull;
          if (l != null) {
            l['quantity'] += qty;
          } else {
            lines.add({'productId': p['id'], 'quantity': qty, 'kotPrintedQuantity': qty});
          }
          if (p['trackStock'] == true) sold[p['id']] = (sold[p['id']] ?? 0) + qty;
        }

        if (breakfast) {
          for (var g = 0; g < guests; g++) {
            add(tiffin[rnd.next(tiffin.length)], 1);
          }
          add(byName(rnd.next(3) == 0 ? 'Masala Chai' : 'Filter Coffee'), 1 + rnd.next(guests));
        } else {
          for (var k = 0; k < 1 + (guests + 1) ~/ 2; k++) {
            final m = mains[rnd.next(mains.length)];
            add(m, 1);
            if (m['categoryId'] == cats['North Indian']) add(breads[rnd.next(breads.length)], 2 + rnd.next(2));
          }
          if (rnd.next(2) == 0) add(drinks[rnd.next(drinks.length)], 1 + rnd.next(guests));
          if (rnd.next(3) == 0) add(desserts[rnd.next(desserts.length)], 1);
        }
        return lines;
      }

      for (var day = 6; day >= 0; day--) {
        final date = DateTime(now.year, now.month, now.day).subtract(Duration(days: day));
        final busy = date.weekday >= 6 ? 4 : 0;
        for (final (from, hours, count, breakfast) in [(7 * 60 + 30, 3, 6 + rnd.next(5), true), (12 * 60, 3, 8 + rnd.next(6) + busy, false), (19 * 60, 3, 9 + rnd.next(6) + busy, false)]) {
          for (var k = 0; k < count; k++) {
            final t = date.add(Duration(minutes: from + rnd.next(hours * 60)));
            if (!t.isBefore(now)) continue;
            final takeaway = rnd.next(4) == 0;
            final table = takeaway ? null : _tables[rnd.next(_tables.length)];
            sales.add((t, order(breakfast, 1 + rnd.next(4)), methods[rnd.next(methods.length)], rnd.next(3) == 0 ? admin : captain, table));
          }
        }
      }
      sales.sort((a, b) => a.$1.compareTo(b.$1));

      // Opening stock for the bottled drinks, then one distributor delivery two days in.
      final water = byName('Mineral Water 1L'), cola = byName('Soft Drink 300ml');
      final purchased = {water['id'] as String: 48.0, cola['id'] as String: 48.0};
      for (final p in [water, cola]) {
        _inwardBatch(
          _MoveCtx(shopId, branchId, admin, note: 'Opening stock'),
          productId: p['id'],
          productName: p['name'],
          quantity: 36 + rnd.next(20) + (sold[p['id']] ?? 0) - purchased[p['id']]!,
          batchNumber: 'OPENING',
          purchasePrice: p['purchasePrice'],
          location: null,
          type: 'manual_add',
        );
      }
      _clock = start.add(const Duration(days: 2, hours: 11));
      final distributor = _newSupplier(shopId, name: 'Fresh Beverages Distributor', phone: '9444100000', address: 'Chennai');
      _createPurchase(_Ctx(this, _Req('POST', const ['purchases'], const {}, const {}, null, branchId), admin), {
        'supplierId': distributor['id'],
        'invoiceNumber': 'FBD-2291',
        'status': 'RECEIVED',
        'items': [
          for (final p in [water, cola]) {'productId': p['id'], 'quantity': purchased[p['id']], 'unitPrice': p['purchasePrice']},
        ],
        'amountPaid': 0,
      });
      _newSupplier(shopId, name: 'Koyambedu Vegetables', phone: '9444200000', address: 'Koyambedu Market, Chennai');

      // A corporate customer that eats on credit and pays at month end; one regular.
      final office = _newCustomer(shopId, name: 'Sri Ganesh Textiles (staff lunch)', phone: '9000000011');
      _newCustomer(shopId, name: 'Priya Raman', phone: '9000000012');

      for (final (i, (t, lines, method, user, table)) in sales.indexed) {
        _clock = t;
        final credit = i % 17 == 5 && t.hour < 16;
        _checkout(user, shopId, branchId, _checkoutInput({
          'id': _id(),
          'items': lines,
          'paymentMethod': credit ? 'CREDIT' : method,
          if (credit) 'customerId': office['id'],
          'tableName': ?table,
          'billDate': t.toIso8601String(),
        }));
      }

      // Two tables are eating right now (orders sent to the kitchen, not billed yet).
      _clock = now.subtract(const Duration(minutes: 25));
      for (final (table, items) in [
        ('T3', [('Paneer Butter Masala', 1), ('Butter Naan', 3), ('Sweet Lassi', 2)]),
        ('Family 1', [('Chicken Biryani', 2), ('Chicken 65', 1), ('Mineral Water 1L', 2), ('Gulab Jamun (2 pcs)', 2)]),
      ]) {
        _checkout(captain, shopId, branchId, _checkoutInput({
          'id': _id(),
          'status': 'WAITING',
          'tableName': table,
          'items': [
            for (final (n, q) in items) {'productId': byName(n)['id'], 'quantity': q, 'kotPrintedQuantity': q},
          ],
        }));
      }
    } finally {
      _clock = null;
    }
  }
}

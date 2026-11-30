import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import '../services/local_store.dart';
import 'api.dart';
import 'features.dart';

part 'local_demo_seed.dart';
part 'local_demo_restaurant.dart';

typedef J = Map<String, dynamic>;

/// Demo / stand-alone mode (`--dart-define=LOCAL_MODE=true`): the whole REST API answered inside the app,
/// with the data kept in one JSON file on the device ([LocalStore]). No server or database is needed.
///
/// Port of `backend/src` (routes + billing / stock / ledger / report services) – same paths, same JSON,
/// same rules (item price only, completed bills never edited, FIFO batches, advances …). When a server rule
/// changes, change it here too. Super-admin screens (`/admin`) are not available in this mode.
class LocalBackend {
  LocalBackend._();
  static final instance = LocalBackend._();

  static const _file = 'onepe_local_db.json';

  /// Bump when the demo data changes: devices with older data get the new demo shop on next start.
  static const seedVersion = 3;
  static const _uuid = Uuid();

  J? _db;
  String? _saved;
  Future<void>? _loading;
  Future<void> _writes = Future.value();

  /// Seeding sets this so demo history gets past dates.
  DateTime? _clock;

  Future<void> _ensure() async {
    if (_db != null) return;
    _loading ??= _load();
    await _loading;
  }

  Future<void> _load() async {
    final raw = await LocalStore.read(_file);
    if (raw != null) {
      try {
        final db = Map<String, dynamic>.from(jsonDecode(raw));
        if (db['seedVersion'] == seedVersion) {
          _db = db;
          _saved = raw;
          return;
        }
        // Older demo data → replaced by the current demo shop.
      } catch (_) {
        // Corrupt file → start again with the demo data.
      }
    }
    _db = _emptyDb();
    _seedDemo();
    await _persist();
  }

  Future<void> _persist() {
    _saved = jsonEncode(_db);
    final data = _saved!;
    return _writes = _writes.then((_) => LocalStore.write(_file, data));
  }

  /// Wipes everything on this device and loads the demo data again.
  Future<void> reset() async {
    await _ensure();
    _db = _emptyDb();
    _seedDemo();
    await _persist();
  }

  J _emptyDb() => {
        for (final c in [
          'shops', 'branches', 'users', 'categories', 'products', 'productBranches', 'customers', 'customerPrices',
          'customerPayments', 'suppliers', 'supplierPayments', 'bills', 'stockBatches', 'stockMovements', 'purchases',
          'activityLogs', 'enquiries',
        ])
          c: <dynamic>[],
        'sequences': <String, dynamic>{},
        'version': 1,
        'seedVersion': seedVersion,
      };

  // ───────────────────────────── entry point ─────────────────────────────

  Future<dynamic> handle(String method, String path, {Map<String, dynamic>? query, Object? body, String? token, String? branchId}) async {
    await _ensure();
    final q = <String, String>{};
    query?.forEach((k, v) {
      if (v != null && v.toString().isNotEmpty) q[k] = v.toString();
    });
    final r = _Req(method, path.split('?').first.split('/').where((s) => s.isNotEmpty).toList(), q,
        body is Map ? Map<String, dynamic>.from(body) : <String, dynamic>{}, token, branchId);
    final mutating = method != 'GET';
    try {
      final out = _route(r);
      if (mutating) await _persist();
      return out == null ? null : jsonDecode(jsonEncode(out)); // callers get a copy, never the stored maps
    } catch (e) {
      if (mutating && _saved != null) _db = Map<String, dynamic>.from(jsonDecode(_saved!)); // roll back
      if (e is ApiException) rethrow;
      throw ApiException(500, 'Something went wrong: $e');
    }
  }

  /// Stores an uploaded photo / logo on the device; returns its `local-media/…` path.
  Future<String> saveMedia(List<int> bytes, String ext) async {
    final name = 'local-media/${_uuid.v4()}.$ext';
    await LocalStore.write('media_${name.split('/').last}', base64Encode(bytes));
    return name;
  }

  static final _media = <String, Uint8List?>{};

  /// Bytes of a `local-media/…` photo (cached in memory after the first read).
  static Future<Uint8List?> mediaBytes(String path) async {
    if (_media.containsKey(path)) return _media[path];
    final raw = await LocalStore.read('media_${path.split('/').last}');
    return _media[path] = raw == null ? null : base64Decode(raw);
  }

  dynamic _route(_Req r) {
    final s = r.seg;
    if (s.isEmpty) throw _notFound('Route');
    switch (s[0]) {
      case 'auth':
        return _auth(r);
      case 'public':
        return _public(r);
    }
    final u = _authenticate(r);
    final c = _Ctx(this, r, u);
    switch (s[0]) {
      case 'shop':
        return _shopRoutes(c);
      case 'branches':
        return _branchRoutes(c);
      case 'users':
        return _userRoutes(c);
      case 'categories':
        return _categoryRoutes(c);
      case 'products':
        return _productRoutes(c);
      case 'customers':
        return _customerRoutes(c);
      case 'suppliers':
        return _supplierRoutes(c);
      case 'bills':
        return _billRoutes(c);
      case 'stock':
        return _stockRoutes(c);
      case 'purchases':
        return _purchaseRoutes(c);
      case 'reports':
        return _reportRoutes(c);
      case 'sync':
        return _syncRoutes(c);
      case 'admin':
        throw ApiException(403, 'Super Admin screens are not available in the offline demo');
    }
    throw _notFound('Route');
  }

  // ───────────────────────────── helpers ─────────────────────────────

  List<J> _c(String name) => (_db![name] as List).cast<J>();
  J? _find(String col, bool Function(J) test) => _c(col).where(test).firstOrNull;
  J? _byId(String col, String? id) => id == null ? null : _find(col, (x) => x['id'] == id);

  DateTime get _now => _clock ?? DateTime.now();
  String get _ts => _iso(_now);
  static String _iso(DateTime d) => DateTime.fromMillisecondsSinceEpoch(d.millisecondsSinceEpoch, isUtc: true).toIso8601String();
  static DateTime _date(dynamic iso) => DateTime.parse(iso as String);
  String _id() => _uuid.v4();

  int _next(String shopId, String key) {
    final seq = _db!['sequences'] as Map<String, dynamic>;
    final k = '$shopId:$key';
    final v = ((seq[k] as num?) ?? 0).toInt() + 1;
    seq[k] = v;
    return v;
  }

  static String _p2(int n) => n.toString().padLeft(2, '0');
  static String _yymmdd(DateTime d) => '${_p2(d.year % 100)}${_p2(d.month)}${_p2(d.day)}';
  static String _ymd(DateTime d) => '${d.year}${_p2(d.month)}${_p2(d.day)}';

  static String _shopInitials(String name) {
    final words = name.replaceAll(RegExp(r'[^A-Za-z0-9 ]'), ' ').split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final i = words.map((w) => w[0]).join().toUpperCase();
    return i.isEmpty ? 'BL' : i.substring(0, i.length.clamp(0, 3));
  }

  String _nextBillNo(String shopId, String shopName, String branchCode, String kind, DateTime d) {
    final day = _ymd(d);
    final prefix = '${_shopInitials(shopName)}-$branchCode${kind == 'EXPENSE' ? '-EXP' : ''}';
    final seq = _next(shopId, 'bill:$branchCode:$kind:$day');
    return '$prefix-$day-${seq.toString().padLeft(3, '0')}';
  }

  void _log(J? user, String? shopId, String action, String description, [J? metadata]) {
    _c('activityLogs').add({
      'id': _id(),
      'shopId': shopId ?? user?['shopId'],
      'userId': user?['id'],
      'userName': user?['name'],
      'action': action,
      'description': description,
      'metadata': metadata,
      'createdAt': _ts,
    });
  }

  static bool _within(dynamic iso, DateTime? from, DateTime? to) {
    if (from == null && to == null) return true;
    if (iso == null) return false;
    final d = _date(iso);
    if (from != null && d.isBefore(from)) return false;
    if (to != null && d.isAfter(to)) return false;
    return true;
  }

  static int _byDateDesc(J a, J b, String k) => (b[k] as String).compareTo(a[k] as String);
  static bool _has(dynamic v, String q) => v != null && v.toString().toLowerCase().contains(q.toLowerCase());

  static String _fmt(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  // ───────────────────────────── auth ─────────────────────────────

  J _authenticate(_Req r) {
    final t = r.token;
    if (t == null || !t.startsWith('local.')) throw ApiException(401, 'Not authenticated');
    final u = _byId('users', t.substring(6));
    if (u == null || u['isActive'] != true) throw ApiException(401, 'This account has been disabled');
    final shop = _byId('shops', u['shopId']);
    if (shop != null && shop['isActive'] != true) throw ApiException(403, 'Your shop account is inactive. Contact support.');
    return u;
  }

  J _sessionPayload(J u) {
    final shop = _byId('shops', u['shopId']);
    final branches = _c('branches').where((b) => b['shopId'] == u['shopId'] && b['isActive'] == true).toList()..sort(_branchOrder);
    J? plan;
    if (shop?['subscriptionExpiry'] != null) {
      final daysLeft = (_date(shop!['subscriptionExpiry']).difference(DateTime.now()).inHours / 24).ceil();
      plan = {'status': daysLeft < 0 ? 'expired' : daysLeft <= 7 ? 'expiring' : 'active', 'daysLeft': daysLeft};
    }
    return {
      'user': {
        'id': u['id'],
        'name': u['name'],
        'email': u['email'],
        'role': u['role'],
        'shopId': u['shopId'],
        'branchId': u['branchId'],
        'permissions': _rolePermissions[u['role']] ?? const [],
      },
      'shop': shop == null ? null : _shopView(shop),
      'branches': branches,
      'plan': plan,
    };
  }

  static int _branchOrder(J a, J b) {
    if (a['isMain'] != b['isMain']) return a['isMain'] == true ? -1 : 1;
    return (a['createdAt'] as String).compareTo(b['createdAt'] as String);
  }

  dynamic _auth(_Req r) {
    final s = r.seg;
    if (r.method == 'POST' && s.length == 2 && s[1] == 'login') {
      final email = r.str('email')?.toLowerCase() ?? '';
      final password = r.body['password']?.toString() ?? '';
      if (!email.contains('@')) throw _bad('Please enter a valid email');
      if (password.isEmpty) throw _bad('Please enter your password');
      final u = _find('users', (x) => x['email'] == email);
      if (u == null) throw ApiException(401, 'No account found with this email.');
      if (u['password'] != password) throw ApiException(401, 'Incorrect password. Please try again.');
      if (u['isActive'] != true) throw ApiException(403, 'This account has been disabled');
      final shop = _byId('shops', u['shopId']);
      if (shop != null && shop['isActive'] != true) throw ApiException(403, 'Your shop account is inactive. Contact support.');
      u['lastLoginAt'] = _ts;
      shop?['lastLoginAt'] = _ts;
      _log(u, null, 'login', '${u['name']} signed in');
      return {'token': 'local.${u['id']}', ..._sessionPayload(u)};
    }
    final u = _authenticate(r);
    if (r.method == 'GET' && s.length == 2 && s[1] == 'me') return _sessionPayload(u);
    if (r.method == 'POST' && s.length == 2 && s[1] == 'change-password') {
      final cur = r.body['currentPassword']?.toString() ?? '';
      final next = r.body['newPassword']?.toString() ?? '';
      if (next.length < 6) throw _bad('Password must be at least 6 characters');
      if (u['password'] != cur) throw _bad('Current password is incorrect');
      u['password'] = next;
      u['updatedAt'] = _ts;
      return {'ok': true};
    }
    throw _notFound('Route');
  }

  dynamic _public(_Req r) {
    if (r.method == 'POST' && r.seg.length == 2 && r.seg[1] == 'enquiries') {
      final name = r.str('name');
      final contact = r.str('contactNo');
      if (name == null) throw _bad('name: Required');
      if (contact == null || contact.length < 6) throw _bad('contactNo: Enter a valid number');
      final e = {
        'id': _id(),
        'name': name,
        'businessType': r.str('businessType'),
        'contactNo': contact,
        'location': r.str('location'),
        'status': 'NEW',
        'createdAt': _ts,
        'updatedAt': _ts,
      };
      _c('enquiries').add(e);
      return e;
    }
    if (r.method == 'GET' && r.seg.length == 2 && r.seg[1] == 'legal') {
      return {
        'version': '1.0',
        'terms': 'By using OnePe POS you agree to keep your login credentials confidential and to use the software for lawful business purposes.',
        'privacy': 'Your business data is stored on this device and is never shared with third parties without your consent.',
      };
    }
    throw _notFound('Route');
  }

  // ───────────────────────────── settings / features ─────────────────────────────

  static J _readSettings(dynamic raw) {
    final s = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    return {
      'gstInclusive': s['gstInclusive'] is bool ? s['gstInclusive'] : false,
      'showLogoAndShop': s['showLogoAndShop'] is bool ? s['showLogoAndShop'] : true,
      'showBillDetails': s['showBillDetails'] is bool ? s['showBillDetails'] : true,
      'showCustomerAccount': s['showCustomerAccount'] is bool ? s['showCustomerAccount'] : true,
      'loyaltyPointsRatio': s['loyaltyPointsRatio'] is num && (s['loyaltyPointsRatio'] as num) > 0 ? s['loyaltyPointsRatio'] : 100,
      'whatsappCustomerShare': s['whatsappCustomerShare'] is bool ? s['whatsappCustomerShare'] : false,
      'storageLocations': s['storageLocations'] is List ? List<String>.from(s['storageLocations']) : ['Showroom', 'Warehouse'],
      'tableNames': s['tableNames'] is List ? List<String>.from(s['tableNames']) : <String>[],
      'expiryReminderDays': s['expiryReminderDays'] is num ? (s['expiryReminderDays'] as num).toInt() : 3,
      'features': s['features'] is Map ? Map<String, dynamic>.from(s['features']) : <String, dynamic>{},
    };
  }

  static Map<String, bool> _features(J shop) =>
      effectiveFeatures(shop['shopType'] as String, Map<String, dynamic>.from(_readSettings(shop['settings'])['features']));

  static J _shopView(J shop) => {...shop, 'settings': _readSettings(shop['settings']), 'features': _features(shop)};

  bool _hasFeature(String shopId, String f) => _features(_byId('shops', shopId)!)[f] ?? false;

  static const _featureLabels = {
    'tables': 'Tables & dine-in',
    'kot': 'Kitchen order tickets (KOT)',
    'stock': 'Stock tracking',
    'batches': 'Batches & expiry',
    'barcode': 'Barcodes & labels',
    'purchases': 'Purchases & suppliers',
    'credit': 'Customer credit (dues)',
    'loyalty': 'Loyalty points',
    'locations': 'Storage locations',
  };

  void _requireFeature(_Ctx c, String f) {
    if (!_hasFeature(c.shopId, f)) throw ApiException(403, '${_featureLabels[f]} is turned off for this shop (Settings → Features)');
  }

  // ───────────────────────────── shop / branches / users / categories ─────────────────────────────

  dynamic _shopRoutes(_Ctx c) {
    final r = c.r;
    final shop = _byId('shops', c.shopId)!;
    if (r.method == 'GET' && r.seg.length == 1) return _shopView(shop);
    if (r.method == 'GET' && r.seg.length == 2 && r.seg[1] == 'activity') {
      c.require(['settings.manage']);
      final (from, to) = r.range();
      final limit = (int.tryParse(r.q['limit'] ?? '') ?? 500).clamp(1, 1000);
      return (_c('activityLogs').where((a) => a['shopId'] == c.shopId && _within(a['createdAt'], from, to)).toList()
            ..sort((a, b) => _byDateDesc(a, b, 'createdAt')))
          .take(limit)
          .toList();
    }
    if (r.method == 'PUT' && r.seg.length == 1) {
      c.require(['settings.manage']);
      final b = r.body;
      final role = c.user['role'];
      final adminOnly = b['shopType'] != null || b.containsKey('upiId') || (b['settings'] is Map && (b['settings'] as Map)['features'] != null);
      if (adminOnly && role != 'ADMIN' && role != 'SUPER_ADMIN') throw ApiException(403, 'Only Admins can change these settings');
      if (b.containsKey('name') && (r.str('name') ?? '').isEmpty) throw _bad('Please enter shop name');
      for (final k in ['name', 'address', 'contactNumber', 'gstNumber', 'upiId', 'logoUrl', 'thanksNote', 'shopType']) {
        if (b.containsKey(k)) shop[k] = r.str(k);
      }
      if (b['settings'] is Map) {
        final saved = _readSettings(shop['settings']);
        final incoming = Map<String, dynamic>.from(b['settings']);
        shop['settings'] = {
          ...saved,
          ...incoming,
          'features': {...saved['features'] as Map, ...?(incoming['features'] as Map?)},
        };
      }
      shop['updatedAt'] = _ts;
      _log(c.user, c.shopId, 'shop_updated', 'Updated shop settings', {'fields': b.keys.toList()});
      return _shopView(shop);
    }
    throw _notFound('Route');
  }

  dynamic _branchRoutes(_Ctx c) {
    final r = c.r;
    final shop = _byId('shops', c.shopId)!;
    final mine = _c('branches').where((b) => b['shopId'] == c.shopId).toList()..sort(_branchOrder);
    if (r.method == 'GET' && r.seg.length == 1) {
      return {'branches': mine, 'maxBranches': shop['maxBranches'], 'limitReached': mine.length >= (shop['maxBranches'] as num)};
    }
    c.require(['branches.manage']);
    String? code() {
      final v = r.str('code')?.toUpperCase();
      if (v != null && !RegExp(r'^[A-Z0-9]{2,8}$').hasMatch(v)) throw _bad('Code must be 2-8 letters/digits');
      return v;
    }

    void apply(J b) {
      for (final k in ['name', 'address', 'contactNumber', 'upiId']) {
        if (r.body.containsKey(k)) b[k] = r.str(k);
      }
      final cd = code();
      if (cd != null) b['code'] = cd;
      if (r.body['tableNames'] is List) b['tableNames'] = List<String>.from((r.body['tableNames'] as List).map((e) => e.toString().trim()).where((e) => e.isNotEmpty));
      if (r.body['printer'] is Map) b['printer'] = r.body['printer'];
      if (r.body['isActive'] is bool) b['isActive'] = r.body['isActive'];
      b['updatedAt'] = _ts;
    }

    if (r.method == 'POST' && r.seg.length == 1) {
      if ((r.str('name') ?? '').isEmpty) throw _bad('name: Required');
      if (mine.length >= (shop['maxBranches'] as num)) {
        throw _bad('You have reached the maximum allowed outlets (${shop['maxBranches']}) set by the Super Admin. Contact Super Admin to increase outlet capacity.');
      }
      final b = <String, dynamic>{
        'id': _id(),
        'shopId': c.shopId,
        'code': 'BR${mine.length + 1}',
        'tableNames': <String>[],
        'printer': <String, dynamic>{},
        'isMain': mine.isEmpty,
        'isActive': true,
        'createdAt': _ts,
      };
      apply(b);
      if (mine.any((x) => x['code'] == b['code'])) throw ApiException(409, 'Duplicate value for shopId, code');
      _c('branches').add(b);
      _log(c.user, c.shopId, 'branch_created', 'Created branch ${b['name']}');
      return b;
    }
    final b = mine.where((x) => x['id'] == (r.seg.length > 1 ? r.seg[1] : null)).firstOrNull;
    if (b == null) throw _notFound('Branch');
    if (r.method == 'PUT') {
      apply(b);
      return b;
    }
    if (r.method == 'DELETE') {
      if (b['isMain'] == true) throw _bad('The main branch cannot be deleted');
      if (_c('bills').any((x) => x['branchId'] == b['id'])) throw _bad('Branch has bills. Deactivate it instead of deleting.');
      _c('branches').remove(b);
      _c('productBranches').removeWhere((x) => x['branchId'] == b['id']);
      for (final u in _c('users').where((u) => u['branchId'] == b['id'])) {
        u['branchId'] = null;
      }
      _log(c.user, c.shopId, 'branch_deleted', 'Deleted branch ${b['name']}');
      return {'ok': true};
    }
    throw _notFound('Route');
  }

  static const _staffRoles = ['ADMIN', 'MANAGER', 'CASHIER', 'SALESMAN', 'BILLER', 'STORE_KEEPER', 'STOCK_MANAGER'];

  static J _userView(J u) => {for (final k in ['id', 'name', 'email', 'role', 'branchId', 'isActive', 'lastLoginAt', 'createdAt']) k: u[k]};

  dynamic _userRoutes(_Ctx c) {
    final r = c.r;
    if (r.method == 'GET' && r.seg.length == 2 && r.seg[1] == 'roles') {
      return [for (final role in _staffRoles) {'role': role, 'permissions': _roleDescriptions[role]}];
    }
    c.require(['users.manage']);
    final shop = _byId('shops', c.shopId)!;
    final mine = _c('users').where((u) => u['shopId'] == c.shopId).toList()..sort((a, b) => (a['createdAt'] as String).compareTo(b['createdAt'] as String));
    if (r.method == 'GET' && r.seg.length == 1) return {'users': mine.map(_userView).toList(), 'maxUsers': shop['maxUsers']};
    String? role() {
      final v = r.str('role');
      if (v != null && !_staffRoles.contains(v)) throw _bad('role: Invalid role');
      return v;
    }

    String? branch() {
      final v = r.str('branchId');
      if (v != null && _find('branches', (b) => b['id'] == v && b['shopId'] == c.shopId) == null) throw _notFound('Branch');
      return v;
    }

    if (r.method == 'POST' && r.seg.length == 1) {
      final name = r.str('name');
      final email = r.str('email')?.toLowerCase();
      final password = r.body['password']?.toString() ?? '';
      final rl = role();
      if (name == null || rl == null) throw _bad('All fields are required');
      if (email == null || !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) throw _bad('Invalid email address');
      if (password.length < 6) throw _bad('Password must be at least 6 characters');
      if (mine.length >= (shop['maxUsers'] as num)) {
        throw _bad('User limit reached (${shop['maxUsers']} users allowed). Please upgrade your plan or contact support to increase the limit.');
      }
      if (_find('users', (u) => u['email'] == email) != null) throw ApiException(409, 'Duplicate value for email');
      final u = {
        'id': _id(),
        'shopId': c.shopId,
        'branchId': branch(),
        'name': name,
        'email': email,
        'password': password,
        'role': rl,
        'isActive': true,
        'lastLoginAt': null,
        'createdAt': _ts,
        'updatedAt': _ts,
      };
      _c('users').add(u);
      _log(c.user, c.shopId, 'user_created', 'Created ${rl.toLowerCase()} $name', {'targetUserId': u['id'], 'targetEmail': email});
      return _userView(u);
    }
    final target = mine.where((u) => u['id'] == (r.seg.length > 1 ? r.seg[1] : null)).firstOrNull;
    if (target == null) throw _notFound('User');
    if (r.method == 'PUT') {
      final rl = role();
      final active = r.body['isActive'];
      if (target['id'] == c.user['id'] && (active == false || (rl != null && rl != target['role']))) {
        throw ApiException(403, 'You cannot deactivate or change the role of your own account');
      }
      if (r.body.containsKey('name') && r.str('name') != null) target['name'] = r.str('name');
      if (rl != null) target['role'] = rl;
      if (r.body.containsKey('branchId')) target['branchId'] = branch();
      if (active is bool) target['isActive'] = active;
      final pw = r.body['password']?.toString();
      if (pw != null && pw.isNotEmpty) {
        if (pw.length < 6) throw _bad('password: Password must be at least 6 characters');
        target['password'] = pw;
      }
      target['updatedAt'] = _ts;
      final action = active is! bool ? 'user_updated' : active ? 'user_activated' : 'user_deactivated';
      _log(c.user, c.shopId, action, 'Updated user ${target['name']}', {'targetUserId': target['id']});
      return _userView(target);
    }
    if (r.method == 'DELETE') {
      if (target['id'] == c.user['id']) throw ApiException(403, 'You cannot delete your own account');
      _c('users').remove(target);
      _log(c.user, c.shopId, 'user_deleted', 'Deleted user ${target['name']}', {'targetEmail': target['email']});
      return {'ok': true};
    }
    throw _notFound('Route');
  }

  dynamic _categoryRoutes(_Ctx c) {
    final r = c.r;
    final mine = _c('categories').where((x) => x['shopId'] == c.shopId).toList();
    if (r.method == 'GET' && r.seg.length == 1) {
      mine.sort((a, b) {
        final s = (a['sortOrder'] as num).compareTo(b['sortOrder'] as num);
        return s != 0 ? s : (a['name'] as String).compareTo(b['name'] as String);
      });
      return [
        for (final cat in mine) {...cat, '_count': {'products': _c('products').where((p) => p['categoryId'] == cat['id']).length}},
      ];
    }
    c.require(['products.manage']);
    void apply(J cat) {
      if (r.body.containsKey('name')) {
        final n = r.str('name');
        if (n == null) throw _bad('Category Name is required');
        if (mine.any((x) => x['id'] != cat['id'] && x['name'] == n)) throw ApiException(409, 'Duplicate value for shopId, name');
        cat['name'] = n;
      }
      for (final k in ['isStockCategory', 'isExpenseCategory']) {
        if (r.body[k] is bool) cat[k] = r.body[k];
      }
      if (r.body['sortOrder'] is num) cat['sortOrder'] = (r.body['sortOrder'] as num).toInt();
      cat['updatedAt'] = _ts;
    }

    if (r.method == 'POST' && r.seg.length == 1) {
      if (r.str('name') == null) throw _bad('Category Name is required');
      final cat = <String, dynamic>{'id': _id(), 'shopId': c.shopId, 'isStockCategory': true, 'isExpenseCategory': false, 'sortOrder': 0, 'createdAt': _ts};
      apply(cat);
      _c('categories').add(cat);
      return cat;
    }
    final cat = mine.where((x) => x['id'] == (r.seg.length > 1 ? r.seg[1] : null)).firstOrNull;
    if (cat == null) throw _notFound('Category');
    if (r.method == 'PUT') {
      apply(cat);
      return cat;
    }
    if (r.method == 'DELETE') {
      _c('categories').remove(cat);
      for (final p in _c('products').where((p) => p['categoryId'] == cat['id'])) {
        p['categoryId'] = null;
      }
      return {'ok': true};
    }
    throw _notFound('Route');
  }

  // ───────────────────────────── products ─────────────────────────────

  J? _pb(String productId, String branchId) => _find('productBranches', (x) => x['productId'] == productId && x['branchId'] == branchId);

  J _ensurePb(String productId, String branchId) {
    var row = _pb(productId, branchId);
    if (row == null) {
      row = {'productId': productId, 'branchId': branchId, 'price': null, 'stock': 0.0, 'enabled': true, 'updatedAt': _ts};
      _c('productBranches').add(row);
    }
    return row;
  }

  J _presentProduct(J p, String branchId) {
    final branches = _c('productBranches').where((b) => b['productId'] == p['id']).toList();
    final pb = branches.where((b) => b['branchId'] == branchId).firstOrNull;
    final cat = _byId('categories', p['categoryId']);
    final stock = _n(pb?['stock']);
    return {
      ...p,
      'category': cat == null
          ? null
          : {'id': cat['id'], 'name': cat['name'], 'isExpenseCategory': cat['isExpenseCategory'], 'isStockCategory': cat['isStockCategory']},
      'branches': branches,
      'price': pb?['price'] != null ? _n(pb!['price']) : _n(p['basePrice']),
      'stock': stock,
      'totalStock': branches.fold<double>(0, (s, b) => s + _n(b['stock'])),
      'availableHere': p['branchScope'] == 'ALL' || pb?['enabled'] == true,
      'isLowStock': p['trackStock'] == true && stock <= _n(p['lowStockThreshold']),
    };
  }

  void _writeProductBranches(String productId, String shopId, String activeBranch, String? availability, List? overridesRaw) {
    if (availability == null && overridesRaw == null) return;
    final shopBranches = _c('branches').where((b) => b['shopId'] == shopId).map((b) => b['id'] as String).toList();
    final overrides = <String, J>{
      for (final o in (overridesRaw ?? const []).whereType<Map>())
        if (shopBranches.contains(o['branchId'])) o['branchId'] as String: Map<String, dynamic>.from(o),
    };
    for (final id in shopBranches) {
      final o = overrides[id];
      final enabled = availability == 'this_branch'
          ? id == activeBranch
          : availability == 'specific_branches'
              ? (o?['enabled'] ?? true) == true && o != null
              : true;
      final row = _ensurePb(productId, id);
      row['enabled'] = enabled;
      if (o != null) row['price'] = o['price'] == null ? null : _n(o['price']);
      row['updatedAt'] = _ts;
    }
  }

  static const _productFields = [
    'name', 'categoryId', 'barcode', 'hsnCode', 'unit', 'basePrice', 'maxPrice', 'purchasePrice', 'gstPercent', 'isIgst',
    'isPriceVariable', 'trackStock', 'lowStockThreshold', 'storageLocation', 'imageUrl', 'isActive',
  ];

  void _applyProduct(J p, J body, {required bool create}) {
    for (final k in _productFields) {
      if (!body.containsKey(k)) continue;
      final v = body[k];
      switch (k) {
        case 'basePrice' || 'gstPercent' || 'lowStockThreshold':
          final d = _n(v);
          if (d < 0) throw _bad('$k: Number must be greater than or equal to 0');
          if (k == 'gstPercent' && d > 28) throw _bad('gstPercent: Number must be less than or equal to 28');
          p[k] = d;
        case 'maxPrice' || 'purchasePrice':
          p[k] = v == null || v.toString().isEmpty ? null : _n(v);
        case 'isIgst' || 'isPriceVariable' || 'trackStock' || 'isActive':
          if (v is bool) p[k] = v;
        case 'unit':
          p[k] = v?.toString() ?? 'pcs';
        default:
          final s = v?.toString().trim();
          p[k] = s == null || s.isEmpty ? null : s;
      }
    }
    if (create || body.containsKey('name')) {
      if ((p['name'] as String?)?.isNotEmpty != true) throw _bad('name: String must contain at least 1 character(s)');
    }
  }

  void _checkBarcode(String shopId, J p) {
    final code = p['barcode'];
    if (code == null) return;
    final other = _find('products', (x) => x['shopId'] == shopId && x['barcode'] == code && x['id'] != p['id']);
    if (other == null) return;
    if (other['isActive'] != true) throw _bad('Barcode $code belongs to the archived product "${other['name']}" – restore it from Archived');
    throw ApiException(409, 'Duplicate value for shopId, barcode');
  }

  dynamic _productRoutes(_Ctx c) {
    final r = c.r;
    final s = r.seg;
    final branchId = c.branchId;
    if (r.method == 'GET' && s.length == 1) {
      final q = r.q['q']?.trim();
      final scope = r.q['scope'] ?? 'this_branch';
      final filter = r.q['filter'];
      final list = _c('products').where((p) {
        if (p['shopId'] != c.shopId) return false;
        if (filter == 'archived') {
          if (p['isActive'] != false) return false;
        } else if (r.q['includeInactive'] != 'true' && p['isActive'] != true) {
          return false;
        }
        if (r.q['categoryId'] != null && p['categoryId'] != r.q['categoryId']) return false;
        if (q != null && q.isNotEmpty && !(_has(p['name'], q) || p['barcode'] == q || (p['hsnCode'] as String?)?.startsWith(q) == true)) return false;
        if (scope == 'this_branch' && p['branchScope'] != 'ALL' && _pb(p['id'], branchId)?['enabled'] != true) return false;
        return true;
      }).toList()
        ..sort((a, b) => (a['name'] as String).toLowerCase().compareTo((b['name'] as String).toLowerCase()));
      return list.map((p) => _presentProduct(p, branchId)).toList();
    }
    if (r.method == 'GET' && s.length == 3 && s[1] == 'barcode') {
      final p = _find('products', (x) => x['shopId'] == c.shopId && x['barcode'] == s[2] && x['isActive'] == true);
      if (p == null) throw ApiException(404, 'No matching product found for code: ${s[2]}', );
      final out = _presentProduct(p, branchId);
      if (out['availableHere'] != true) throw ApiException(403, '${p['name']} is not available in current branch');
      return out;
    }
    if (r.method == 'POST' && s.length == 1) {
      c.require(['products.manage']);
      final p = <String, dynamic>{
        'id': _id(),
        'shopId': c.shopId,
        'categoryId': null,
        'barcode': null,
        'hsnCode': null,
        'unit': 'pcs',
        'maxPrice': null,
        'purchasePrice': null,
        'gstPercent': 0.0,
        'isIgst': false,
        'isPriceVariable': false,
        'trackStock': true,
        'lowStockThreshold': 5.0,
        'storageLocation': null,
        'imageUrl': null,
        'isActive': true,
        'createdAt': _ts,
        'updatedAt': _ts,
      };
      if (!r.body.containsKey('basePrice')) throw _bad('basePrice: Required');
      _applyProduct(p, r.body, create: true);
      final availability = r.str('availability') ?? 'all_branches';
      p['branchScope'] = availability == 'all_branches' ? 'ALL' : 'SPECIFIC';
      _checkBarcode(c.shopId, p);
      _c('products').add(p);
      _writeProductBranches(p['id'], c.shopId, branchId, availability, r.body['branches'] as List? ?? const []);
      final opening = _n(r.body['openingStock']);
      if (opening > 0 && p['trackStock'] == true) {
        _inwardBatch(
          _MoveCtx(c.shopId, branchId, c.user, note: 'Opening stock'),
          productId: p['id'],
          productName: p['name'],
          quantity: opening,
          batchNumber: r.str('batchNumber'),
          expiryDate: r.str('expiryDate'),
          purchasePrice: p['purchasePrice'],
          location: p['storageLocation'],
          type: 'manual_add',
        );
      }
      return _presentProduct(p, branchId);
    }
    final p = _find('products', (x) => x['id'] == (s.length > 1 ? s[1] : null) && x['shopId'] == c.shopId);
    if (p == null) throw _notFound('Product');
    if (r.method == 'GET' && s.length == 2) return _presentProduct(p, branchId);
    if (r.method == 'PUT' && s.length == 2) {
      c.require(['products.manage', 'products.edit_limited']);
      var body = Map<String, dynamic>.from(r.body)..removeWhere((k, _) => ['openingStock', 'batchNumber', 'expiryDate'].contains(k));
      if (c.user['role'] == 'STORE_KEEPER') {
        body = {for (final k in ['name', 'barcode', 'hsnCode', 'storageLocation', 'lowStockThreshold', 'unit']) if (body.containsKey(k)) k: body[k]};
      }
      _applyProduct(p, body, create: false);
      final availability = body['availability']?.toString();
      if (availability != null) p['branchScope'] = availability == 'all_branches' ? 'ALL' : 'SPECIFIC';
      _checkBarcode(c.shopId, p);
      p['updatedAt'] = _ts;
      _writeProductBranches(p['id'], c.shopId, branchId, availability, body['branches'] as List?);
      return _presentProduct(p, branchId);
    }
    if ((r.method == 'POST' && s.length == 3 && s[2] == 'archive') || (r.method == 'DELETE' && s.length == 2)) {
      c.require(['products.manage']);
      p['isActive'] = false;
      p['updatedAt'] = _ts;
      _log(c.user, c.shopId, 'product_archived', 'Archived product ${p['name']}');
      return p;
    }
    if (r.method == 'POST' && s.length == 3 && s[2] == 'restore') {
      c.require(['products.manage']);
      p['isActive'] = true;
      p['updatedAt'] = _ts;
      _log(c.user, c.shopId, 'product_restored', 'Restored product ${p['name']}');
      return p;
    }
    throw _notFound('Route');
  }

  // ───────────────────────────── stock ─────────────────────────────

  double _moveStock(_MoveCtx ctx, String productId, String productName, double delta, String type) {
    final row = _ensurePb(productId, ctx.branchId);
    row['stock'] = _r3(_n(row['stock']) + delta);
    row['updatedAt'] = _ts;
    _c('stockMovements').add({
      'id': _id(),
      'shopId': ctx.shopId,
      'branchId': ctx.branchId,
      'productId': productId,
      'productName': productName,
      'type': type,
      'quantity': delta,
      'balanceAfter': row['stock'],
      'refType': ctx.refType,
      'refId': ctx.refId,
      'note': ctx.note,
      'userId': ctx.user?['id'],
      'userName': ctx.user?['name'],
      'createdAt': _ts,
    });
    return _n(row['stock']);
  }

  double _setStock(_MoveCtx ctx, String productId, String productName, double target) {
    final row = _ensurePb(productId, ctx.branchId);
    final delta = _r3(target - _n(row['stock']));
    if (delta == 0) return target;
    return _moveStock(ctx, productId, productName, delta, 'manual_correction');
  }

  static int _fifo(J a, J b) {
    final ea = a['expiryDate'] as String?, eb = b['expiryDate'] as String?;
    if (ea != eb) {
      if (ea == null) return 1;
      if (eb == null) return -1;
      return ea.compareTo(eb);
    }
    return (a['createdAt'] as String).compareTo(b['createdAt'] as String);
  }

  List<J> _consumeBatches(String shopId, String branchId, String productId, double qty) {
    if (qty <= 0) return [];
    final batches = _c('stockBatches')
        .where((b) => b['shopId'] == shopId && b['branchId'] == branchId && b['productId'] == productId && _n(b['remainingQuantity']) > 0)
        .toList()
      ..sort(_fifo);
    final out = <J>[];
    var left = qty;
    for (final b in batches) {
      if (left <= 0) break;
      final take = left < _n(b['remainingQuantity']) ? left : _n(b['remainingQuantity']);
      b['remainingQuantity'] = _r3(_n(b['remainingQuantity']) - take);
      b['updatedAt'] = _ts;
      out.add({'batchId': b['id'], 'qty': take});
      left = _r3(left - take);
    }
    return out;
  }

  void _restoreBatches(dynamic allocations) {
    for (final a in (allocations as List? ?? const []).whereType<Map>()) {
      final b = _byId('stockBatches', a['batchId']);
      if (b != null) b['remainingQuantity'] = _r3(_n(b['remainingQuantity']) + _n(a['qty']));
    }
  }

  String _autoBatchNumber(DateTime d) => 'B-${_yymmdd(d)}-${_p2(d.hour)}${_p2(d.minute)}';

  J _inwardBatch(
    _MoveCtx ctx, {
    required String productId,
    required String productName,
    required double quantity,
    String? batchNumber,
    String? expiryDate,
    dynamic purchasePrice,
    String? location,
    String? purchaseId,
    String? type,
  }) {
    final number = (batchNumber?.trim().isNotEmpty ?? false) ? batchNumber!.trim() : _autoBatchNumber(_now);
    final batch = {
      'id': _id(),
      'shopId': ctx.shopId,
      'branchId': ctx.branchId,
      'productId': productId,
      'batchNumber': number,
      'inwardQuantity': quantity,
      'remainingQuantity': quantity,
      'purchasePrice': purchasePrice == null ? null : _n(purchasePrice),
      'expiryDate': expiryDate == null ? null : _iso(DateTime.parse(expiryDate)),
      'location': location,
      'purchaseId': purchaseId,
      'notes': ctx.note,
      'createdAt': _ts,
      'updatedAt': _ts,
    };
    _c('stockBatches').add(batch);
    _moveStock(ctx.withNote(ctx.note ?? 'Batch: $number'), productId, productName, quantity, type ?? 'inward_batch');
    return batch;
  }

  dynamic _stockRoutes(_Ctx c) {
    final r = c.r;
    final s = r.seg;
    c.require(['inventory.view', 'inventory.manage']);
    final branchId = c.branchId;
    if (r.method == 'GET' && s.length == 1) {
      final q = r.q['q']?.trim();
      final list = _c('products').where((p) {
        if (p['shopId'] != c.shopId || p['isActive'] != true || p['trackStock'] != true) return false;
        final cat = _byId('categories', p['categoryId']);
        if (cat != null && cat['isStockCategory'] != true) return false;
        return q == null || _has(p['name'], q);
      }).toList()
        ..sort((a, b) => (a['name'] as String).toLowerCase().compareTo((b['name'] as String).toLowerCase()));
      return [
        for (final p in list)
          {
            ...p,
            'category': _byId('categories', p['categoryId']) == null ? null : {'name': _byId('categories', p['categoryId'])!['name']},
            'batches': _c('stockBatches').where((b) => b['productId'] == p['id'] && b['branchId'] == branchId && _n(b['remainingQuantity']) > 0).toList()..sort(_fifo),
            'stock': _n(_pb(p['id'], branchId)?['stock']),
            'isLowStock': _n(_pb(p['id'], branchId)?['stock']) <= _n(p['lowStockThreshold']),
          },
      ];
    }
    if (r.method == 'POST' && s.length == 2 && s[1] == 'adjust') {
      c.require(['inventory.manage']);
      _requireFeature(c, 'stock');
      final p = _find('products', (x) => x['id'] == r.str('productId') && x['shopId'] == c.shopId);
      if (p == null) throw _notFound('Product');
      final mode = r.str('mode');
      final qty = _n(r.body['quantity']);
      if (!['add', 'remove', 'set'].contains(mode)) throw _bad('mode: Invalid enum value');
      if (qty < 0) throw _bad('quantity: Number must be greater than or equal to 0');
      final ctx = _MoveCtx(c.shopId, branchId, c.user, note: r.str('note'), refType: 'manual');
      final stock = mode == 'set'
          ? _setStock(ctx, p['id'], p['name'], qty)
          : _moveStock(ctx, p['id'], p['name'], mode == 'add' ? qty : -qty, mode == 'add' ? 'manual_add' : 'manual_outward');
      return {'productId': p['id'], 'stock': stock};
    }
    if (r.method == 'POST' && s.length == 2 && s[1] == 'inward') {
      c.require(['inventory.manage']);
      _requireFeature(c, 'stock');
      final p = _find('products', (x) => x['id'] == r.str('productId') && x['shopId'] == c.shopId);
      if (p == null) throw _notFound('Product');
      final qty = _n(r.body['quantity']);
      if (qty <= 0) throw _bad('quantity: Number must be greater than 0');
      return _inwardBatch(
        _MoveCtx(c.shopId, branchId, c.user, note: r.str('note'), refType: 'manual'),
        productId: p['id'],
        productName: p['name'],
        quantity: qty,
        batchNumber: r.str('batchNumber'),
        expiryDate: r.str('expiryDate'),
        purchasePrice: r.body['purchasePrice'],
        location: r.str('location') ?? p['storageLocation'],
      );
    }
    if (r.method == 'GET' && s.length == 2 && s[1] == 'batches') {
      final filter = r.q['filter'] ?? 'all';
      final days = int.tryParse(r.q['days'] ?? '') ?? 3;
      final now = DateTime.now();
      final soon = now.add(Duration(days: days));
      final q = r.q['q'];
      final list = _c('stockBatches').where((b) {
        if (b['shopId'] != c.shopId || b['branchId'] != branchId || _n(b['remainingQuantity']) <= 0) return false;
        final exp = b['expiryDate'] == null ? null : _date(b['expiryDate']);
        if (filter == 'expiring' && (exp == null || exp.isBefore(now) || exp.isAfter(soon))) return false;
        if (filter == 'expired' && (exp == null || !exp.isBefore(now))) return false;
        if (q != null && !(_has(b['batchNumber'], q) || _has(_byId('products', b['productId'])?['name'], q))) return false;
        return true;
      }).toList()
        ..sort(_fifo);
      return [
        for (final b in list)
          {
            ...b,
            'product': () {
              final p = _byId('products', b['productId']);
              return p == null ? null : {'name': p['name'], 'basePrice': p['basePrice'], 'unit': p['unit']};
            }(),
            'daysLeft': b['expiryDate'] == null ? null : (_date(b['expiryDate']).difference(now).inHours / 24).ceil(),
          },
      ];
    }
    if (r.method == 'GET' && s.length == 2 && s[1] == 'history') {
      final (from, to) = r.range();
      final limit = (int.tryParse(r.q['limit'] ?? '') ?? 500).clamp(1, 2000);
      return (_c('stockMovements')
              .where((m) =>
                  m['shopId'] == c.shopId &&
                  m['branchId'] == branchId &&
                  (r.q['productId'] == null || m['productId'] == r.q['productId']) &&
                  (r.q['type'] == null || m['type'] == r.q['type']) &&
                  _within(m['createdAt'], from, to))
              .toList()
            ..sort((a, b) => _byDateDesc(a, b, 'createdAt')))
          .take(limit)
          .toList();
    }
    throw _notFound('Route');
  }

  // ───────────────────────────── customers ─────────────────────────────

  static String _label(J c) => (c['name'] as String?)?.isNotEmpty == true ? c['name'] : (c['phone'] ?? 'customer');

  dynamic _customerRoutes(_Ctx c) {
    final r = c.r;
    final s = r.seg;
    if (r.method == 'GET' && s.length == 1) {
      final q = r.q['q']?.trim();
      final filter = r.q['filter'];
      return (_c('customers').where((x) {
        if (x['shopId'] != c.shopId || (x['isArchived'] == true) != (filter == 'archived')) return false;
        if (q != null && q.isNotEmpty && !(_has(x['name'], q) || (x['phone'] as String?)?.contains(q) == true || _has(x['gstin'], q))) return false;
        final bal = _n(x['currentBalance']);
        if (filter == 'due' && !(bal > 0)) return false;
        if (filter == 'advance' && !(bal < 0)) return false;
        if (filter == 'settled' && !(bal <= 0)) return false;
        return true;
      }).toList()
        ..sort((a, b) => (a['name'] as String).toLowerCase().compareTo((b['name'] as String).toLowerCase())));
    }
    if (r.method == 'GET' && s.length == 3 && s[1] == 'phone') {
      final x = _find('customers', (x) => x['shopId'] == c.shopId && x['phone'] == s[2]);
      if (x == null) throw _notFound('Customer');
      return x;
    }
    if (r.method == 'GET' && s.length == 2 && s[1] == 'activity') {
      c.require(['customers.manage']);
      final (from, to) = r.range();
      return (_c('activityLogs')
              .where((a) =>
                  a['shopId'] == c.shopId &&
                  ((a['action'] as String).startsWith('customer_') ||
                      a['action'] == 'advance_refunded' ||
                      (a['action'] == 'payment_received' && _has(a['description'], 'advance'))) &&
                  _within(a['createdAt'], from, to))
              .toList()
            ..sort((a, b) => _byDateDesc(a, b, 'createdAt')))
          .take(1000)
          .toList();
    }
    J details() {
      final phone = r.str('phone');
      if (phone != null && !RegExp(r'^\d{10}$').hasMatch(phone)) throw _bad('phone: Must be 10 digits');
      return {
        for (final k in ['name', 'phone', 'address', 'gstin'])
          if (r.body.containsKey(k)) k: k == 'name' ? (r.str(k) ?? '') : r.str(k),
      };
    }

    if (r.method == 'POST' && s.length == 1) {
      c.require(['customers.manage']);
      final d = details();
      final name = (d['name'] as String?) ?? '';
      final phone = d['phone'] as String?;
      if (name.isEmpty && phone == null) throw _bad('Enter a mobile number or a name');
      final same = phone == null ? null : _find('customers', (x) => x['shopId'] == c.shopId && x['phone'] == phone);
      if (same != null && same['isArchived'] != true) throw _bad('${_label(same)} already has mobile $phone');
      if (same != null) {
        same.addAll(d);
        same['name'] = name.isNotEmpty ? name : same['name'];
        same['isArchived'] = false;
        same['archivedAt'] = null;
        same['updatedAt'] = _ts;
        _log(c.user, c.shopId, 'customer_restored', 'Restored archived customer ${_label(same)}');
        return same;
      }
      final opening = _n(r.body['openingBalance']);
      final x = _newCustomer(c.shopId, name: name, phone: phone, address: d['address'], gstin: d['gstin'], opening: opening);
      final o = opening != 0 ? ' with opening balance ₹${_fmt(opening.abs())} ${opening > 0 ? 'due' : 'advance'}' : '';
      _log(c.user, c.shopId, 'customer_created',
          'Added customer ${_label(x)}${name.isNotEmpty && phone != null ? ' ($phone)' : ''}$o', {'customerId': x['id']});
      return x;
    }
    final x = _find('customers', (x) => x['id'] == (s.length > 1 ? s[1] : null) && x['shopId'] == c.shopId);
    if (x == null) throw _notFound('Customer');
    if (r.method == 'GET' && s.length == 2) return x;
    if (r.method == 'PUT' && s.length == 2) {
      c.require(['customers.manage']);
      final opening = r.body['openingBalance'];
      if (opening != null && _n(opening) != _n(x['openingBalance'])) {
        throw _bad('The opening balance can only be set when the customer is created. Record a payment instead.');
      }
      final d = details();
      if (d['phone'] != null && _find('customers', (o) => o['shopId'] == c.shopId && o['phone'] == d['phone'] && o['id'] != x['id']) != null) {
        throw ApiException(409, 'Duplicate value for shopId, phone');
      }
      const labels = {'name': 'name', 'phone': 'mobile', 'address': 'address', 'gstin': 'GSTIN'};
      final changed = [
        for (final k in labels.keys)
          if (d.containsKey(k) && (d[k] ?? '') != (x[k] ?? '')) '${labels[k]} ${(x[k] as String?)?.isNotEmpty == true ? x[k] : '–'} → ${(d[k] as String?)?.isNotEmpty == true ? d[k] : '–'}',
      ];
      x.addAll(d);
      x['updatedAt'] = _ts;
      if (changed.isNotEmpty) _log(c.user, c.shopId, 'customer_updated', 'Edited customer ${_label(x)}: ${changed.join(', ')}', {'customerId': x['id']});
      return x;
    }
    if ((r.method == 'POST' && s.length == 3 && s[2] == 'archive') || (r.method == 'DELETE' && s.length == 2)) {
      c.require(['customers.manage']);
      final bal = _n(x['currentBalance']);
      if (bal > 0.009) throw ApiException(409, '${_label(x)} owes you ₹${_fmt(bal)} – collect or settle it before archiving');
      if (bal < -0.009) throw ApiException(409, '${_label(x)} has ₹${_fmt(-bal)} advance – refund it before archiving');
      x['isArchived'] = true;
      x['archivedAt'] = _ts;
      x['updatedAt'] = _ts;
      _log(c.user, c.shopId, 'customer_archived', 'Archived customer ${_label(x)}');
      return x;
    }
    if (r.method == 'POST' && s.length == 3 && s[2] == 'restore') {
      c.require(['customers.manage']);
      x['isArchived'] = false;
      x['archivedAt'] = null;
      x['updatedAt'] = _ts;
      _log(c.user, c.shopId, 'customer_restored', 'Restored archived customer ${_label(x)}');
      return x;
    }
    if (r.method == 'GET' && s.length == 3 && s[2] == 'bills') {
      final (from, to) = r.range();
      return (_c('bills').where((b) => b['customerId'] == x['id'] && b['isDeleted'] != true && _within(b['billDate'], from, to)).toList()
            ..sort((a, b) => _byDateDesc(a, b, 'billDate')))
          .take(500)
          .toList();
    }
    if (r.method == 'GET' && s.length == 3 && s[2] == 'ledger') {
      final (from, to) = r.range();
      return _customerLedger(x, from, to);
    }
    if (r.method == 'POST' && s.length == 3 && (s[2] == 'payments' || s[2] == 'refunds')) {
      final refund = s[2] == 'refunds';
      c.require(refund ? ['customers.manage'] : ['customers.manage', 'bills.create']);
      if (x['isArchived'] == true) throw ApiException(409, '${_label(x)} is archived – restore them first');
      final amount = _n(r.body['amount']);
      if (amount <= 0) throw _bad('amount: Number must be greater than 0');
      final method = r.str('method') ?? 'CASH';
      final opening = _n(x['currentBalance']);
      if (refund) {
        final advance = opening < 0 ? -opening : 0.0;
        if (amount > advance + 0.009) throw _bad('Only ₹${_fmt(advance)} advance is available to refund');
      }
      final day = _yymmdd(_now);
      final receiptNo = '${refund ? 'REF' : 'PAY'}-$day-${_next(c.shopId, '${refund ? 'ref' : 'pay'}:$day').toString().padLeft(3, '0')}';
      final payment = {
        'id': _id(),
        'shopId': c.shopId,
        'branchId': c.branchId,
        'customerId': x['id'],
        'receiptNo': receiptNo,
        'amount': amount,
        'method': method,
        'isRefund': refund,
        'note': r.str('note'),
        'userId': c.user['id'],
        'userName': c.user['name'],
        'createdAt': _ts,
      };
      _c('customerPayments').add(payment);
      x['currentBalance'] = _r2(opening + (refund ? amount : -amount));
      x['updatedAt'] = _ts;
      if (refund) {
        _log(c.user, c.shopId, 'advance_refunded', 'Advance of ₹${_fmt(amount)} refunded via $method to ${_label(x)}');
      } else {
        final bal = _n(x['currentBalance']);
        final toAdvance = bal < 0 ? (amount < -bal ? amount : -bal) : 0.0;
        _log(
          c.user,
          c.shopId,
          'payment_received',
          toAdvance > 0
              ? '${toAdvance == amount ? 'Advance' : 'Payment (₹${_fmt(toAdvance)} as advance)'} of ₹${_fmt(amount)} received via $method from ${_label(x)}'
              : 'Payment of ₹${_fmt(amount)} recorded via $method for ${_label(x)}',
        );
      }
      return {'payment': payment, 'customer': x, 'openingBalance': opening};
    }
    throw _notFound('Route');
  }

  J _newCustomer(String shopId, {required String name, String? phone, String? address, String? gstin, double opening = 0}) {
    final x = {
      'id': _id(),
      'shopId': shopId,
      'name': name,
      'phone': phone,
      'address': address,
      'gstin': gstin,
      'openingBalance': opening,
      'currentBalance': opening,
      'loyaltyPoints': 0.0,
      'isArchived': false,
      'archivedAt': null,
      'createdAt': _ts,
      'updatedAt': _ts,
    };
    _c('customers').add(x);
    return x;
  }

  List<J> _ledgerEvents(String customerId, DateTime? from, DateTime? to) {
    final out = <J>[];
    for (final b in _c('bills').where((b) => b['customerId'] == customerId && _effective(b) && b['kind'] == 'SALE' && _within(b['billDate'], from, to))) {
      final applied = _r2(_n(b['receivedAmount']) - _n(b['changeAmount']));
      final items = (b['items'] as List).cast<J>();
      out.add({
        'date': b['billDate'],
        'ref': b['billNo'],
        'type': 'bill',
        'description': items.map((i) => '${i['productName']} x${_fmt(_n(i['quantity']))}').join(', ') +
            (_n(b['advanceUsed']) > 0 ? ' • ₹${_fmt(_n(b['advanceUsed']))} paid from advance' : '') +
            (applied > _n(b['totalAmount']) ? ' • ₹${_fmt(_r2(applied - _n(b['totalAmount'])))} kept as advance' : ''),
        'debit': _n(b['totalAmount']),
        'credit': applied,
        'billId': b['id'],
      });
    }
    for (final p in _c('customerPayments').where((p) => p['customerId'] == customerId && _within(p['createdAt'], from, to))) {
      final note = (p['note'] as String?)?.isNotEmpty == true ? ' – ${p['note']}' : '';
      out.add(p['isRefund'] == true
          ? {'date': p['createdAt'], 'ref': p['receiptNo'], 'type': 'refund', 'description': 'Advance Refunded (${p['method']})$note', 'debit': _n(p['amount']), 'credit': 0.0}
          : {'date': p['createdAt'], 'ref': p['receiptNo'], 'type': 'payment', 'description': 'Payment Received (${p['method']})$note', 'debit': 0.0, 'credit': _n(p['amount'])});
    }
    return out..sort((a, b) => (a['date'] as String).compareTo(b['date'] as String));
  }

  J _customerLedger(J c, DateTime? from, DateTime? to) {
    var opening = _n(c['openingBalance']);
    if (from != null) {
      final before = _ledgerEvents(c['id'], null, from.subtract(const Duration(milliseconds: 1)));
      opening = _r2(before.fold(opening, (s, e) => s + _n(e['debit']) - _n(e['credit'])));
    }
    var running = opening;
    final rows = <J>[];
    for (var e in _ledgerEvents(c['id'], from, to)) {
      final before = running;
      running = _r2(running + _n(e['debit']) - _n(e['credit']));
      if (e['type'] == 'payment' && running < 0) {
        final toAdvance = _r2(_n(e['credit']) < -running ? _n(e['credit']) : -running);
        e = {
          ...e,
          'description': before <= 0
              ? (e['description'] as String).replaceFirst('Payment Received', 'Advance Received')
              : '${e['description']} • ₹${_fmt(toAdvance)} as advance',
        };
      }
      rows.add({...e, 'runningBalance': running});
    }
    return {
      'customer': c,
      'opening': opening,
      'totalDebit': _r2(rows.fold(0.0, (s, r) => s + _n(r['debit']))),
      'totalCredit': _r2(rows.fold(0.0, (s, r) => s + _n(r['credit']))),
      'closing': running,
      'entries': rows,
    };
  }

  // ───────────────────────────── suppliers & purchases ─────────────────────────────

  dynamic _supplierRoutes(_Ctx c) {
    final r = c.r;
    final s = r.seg;
    c.require(['suppliers.manage', 'purchases.manage']);
    _requireFeature(c, 'purchases');
    if (r.method == 'GET' && s.length == 1) {
      final q = r.q['q']?.trim();
      return _c('suppliers')
          .where((x) =>
              x['shopId'] == c.shopId &&
              (x['isArchived'] == true) == (r.q['filter'] == 'archived') &&
              (q == null || q.isEmpty || _has(x['name'], q) || (x['phone'] as String?)?.contains(q) == true))
          .toList()
        ..sort((a, b) => (a['name'] as String).toLowerCase().compareTo((b['name'] as String).toLowerCase()));
    }
    if (r.method == 'GET' && s.length == 2 && s[1] == 'payments') {
      final (from, to) = r.range();
      return (_c('supplierPayments').where((p) => p['shopId'] == c.shopId && _within(p['createdAt'], from, to)).toList()
            ..sort((a, b) => _byDateDesc(a, b, 'createdAt')))
          .take(1000)
          .map((p) => {...p, 'supplier': {'name': _byId('suppliers', p['supplierId'])?['name']}})
          .toList();
    }
    if (r.method == 'POST' && s.length == 1) {
      final name = r.str('name');
      if (name == null) throw _bad('Supplier Name is required');
      return _newSupplier(c.shopId, name: name, phone: r.str('phone'), address: r.str('address'), gstin: r.str('gstin'), opening: _n(r.body['openingBalance']));
    }
    final x = _find('suppliers', (x) => x['id'] == (s.length > 1 ? s[1] : null) && x['shopId'] == c.shopId);
    if (x == null) throw _notFound('Supplier');
    if (r.method == 'PUT' && s.length == 2) {
      if (r.body.containsKey('name') && r.str('name') == null) throw _bad('Supplier Name is required');
      for (final k in ['name', 'phone', 'address', 'gstin']) {
        if (r.body.containsKey(k)) x[k] = r.str(k);
      }
      if (r.body['openingBalance'] != null) {
        final ob = _n(r.body['openingBalance']);
        x['currentBalance'] = _r2(_n(x['currentBalance']) + ob - _n(x['openingBalance']));
        x['openingBalance'] = ob;
      }
      x['updatedAt'] = _ts;
      return x;
    }
    if ((r.method == 'POST' && s.length == 3 && s[2] == 'archive') || (r.method == 'DELETE' && s.length == 2)) {
      final bal = _n(x['currentBalance']);
      if (bal > 0.009) throw ApiException(409, 'You owe ${x['name']} ₹${_fmt(bal)} – pay or settle it before archiving');
      if (bal < -0.009) throw ApiException(409, '${x['name']} has ₹${_fmt(-bal)} advance from you – settle it before archiving');
      x['isArchived'] = true;
      x['archivedAt'] = _ts;
      _log(c.user, c.shopId, 'supplier_archived', 'Archived supplier ${x['name']}');
      return x;
    }
    if (r.method == 'POST' && s.length == 3 && s[2] == 'restore') {
      x['isArchived'] = false;
      x['archivedAt'] = null;
      _log(c.user, c.shopId, 'supplier_restored', 'Restored archived supplier ${x['name']}');
      return x;
    }
    if (r.method == 'GET' && s.length == 3 && s[2] == 'purchases') {
      return _c('purchases').where((p) => p['supplierId'] == x['id']).toList()..sort((a, b) => _byDateDesc(a, b, 'invoiceDate'));
    }
    if (r.method == 'POST' && s.length == 3 && s[2] == 'payments') {
      final amount = _n(r.body['amount']);
      if (amount <= 0) throw _bad('amount: Number must be greater than 0');
      final method = r.str('method') ?? 'CASH';
      final payment = {
        'id': _id(),
        'shopId': c.shopId,
        'supplierId': x['id'],
        'amount': amount,
        'method': method,
        'note': r.str('note'),
        'userId': c.user['id'],
        'createdAt': _ts,
      };
      _c('supplierPayments').add(payment);
      x['currentBalance'] = _r2(_n(x['currentBalance']) - amount);
      x['updatedAt'] = _ts;
      _log(c.user, c.shopId, 'supplier_payment', 'Paid ₹${_fmt(amount)} to ${x['name']} via $method');
      return {'payment': payment, 'supplier': x};
    }
    throw _notFound('Route');
  }

  J _newSupplier(String shopId, {required String name, String? phone, String? address, String? gstin, double opening = 0}) {
    final x = {
      'id': _id(),
      'shopId': shopId,
      'name': name,
      'phone': phone,
      'address': address,
      'gstin': gstin,
      'openingBalance': opening,
      'currentBalance': opening,
      'isArchived': false,
      'archivedAt': null,
      'createdAt': _ts,
      'updatedAt': _ts,
    };
    _c('suppliers').add(x);
    return x;
  }

  void _receivePurchase(J user, J p, String branchId, String? location) {
    for (final it in (p['items'] as List).cast<J>()) {
      _inwardBatch(
        _MoveCtx(p['shopId'], branchId, user,
            refType: 'purchase',
            refId: p['id'],
            note: 'Purchase: ${p['invoiceNumber']}${it['batchNumber'] != null ? ' | Batch: ${it['batchNumber']}' : ''}'),
        productId: it['productId'],
        productName: it['productName'],
        quantity: _n(it['quantity']),
        batchNumber: it['batchNumber'],
        expiryDate: it['expiryDate'],
        purchasePrice: it['unitPrice'],
        location: location ?? p['location'],
        purchaseId: p['id'],
        type: 'purchase_inward',
      );
      final prod = _byId('products', it['productId']);
      if (prod != null) prod['purchasePrice'] = _n(it['unitPrice']);
    }
    p['status'] = 'RECEIVED';
    p['receivedAt'] = _ts;
    if (location != null) p['location'] = location;
    p['updatedAt'] = _ts;
  }

  J _createPurchase(_Ctx c, J body) {
    final shopId = c.shopId;
    final branchId = c.branchId;
    String? supplierId = body['supplierId'] as String?;
    String? supplierName;
    if (supplierId != null) {
      final s = _find('suppliers', (x) => x['id'] == supplierId && x['shopId'] == shopId);
      if (s == null) throw _notFound('Supplier');
      supplierName = s['name'];
    } else if (body['newSupplier'] is Map) {
      final ns = Map<String, dynamic>.from(body['newSupplier']);
      final name = ns['name']?.toString().trim() ?? '';
      if (name.isEmpty) throw _bad('newSupplier.name: Required');
      final s = _newSupplier(shopId, name: name, phone: ns['phone'], address: ns['address'], gstin: ns['gstin']);
      supplierId = s['id'];
      supplierName = s['name'];
    }
    final rawItems = (body['items'] as List? ?? const []).whereType<Map>().toList();
    if (rawItems.isEmpty) throw _bad('No items added to bill yet.');
    final items = <J>[];
    var gross = 0.0, gst = 0.0;
    for (final i in rawItems) {
      final p = _find('products', (x) => x['id'] == i['productId'] && x['shopId'] == shopId);
      if (p == null) throw _bad('Product ${i['productId']} not found');
      final qty = _n(i['quantity']);
      if (qty <= 0) throw _bad('items.quantity: Number must be greater than 0');
      final unit = _n(i['unitPrice']);
      final rate = _n(i['gstPercent']);
      final base = _r2(qty * unit);
      final total = _r2(base * (1 + rate / 100));
      gross += base;
      gst += total - base;
      final batch = i['batchNumber']?.toString().trim();
      items.add({
        'id': _id(),
        'productId': p['id'],
        'productName': p['name'],
        'hsnCode': p['hsnCode'],
        'quantity': qty,
        'unitPrice': unit,
        'gstPercent': rate,
        'total': total,
        'batchNumber': batch == null || batch.isEmpty ? null : batch,
        'expiryDate': i['expiryDate'] == null || i['expiryDate'].toString().isEmpty ? null : _iso(DateTime.parse(i['expiryDate'].toString())),
      });
    }
    gross = _r2(gross);
    gst = _r2(gst);
    final discount = _n(body['discountAmount']);
    final paid = _n(body['amountPaid']);
    final total = _r2(gross + gst - discount);
    final status = body['status']?.toString() ?? 'RECEIVED';
    final day = _yymmdd(_now);
    final given = body['invoiceNumber']?.toString().trim();
    final invoiceNumber = given != null && given.isNotEmpty
        ? given
        : '${status == 'PENDING' ? 'PO' : 'INV'}-$day-${_next(shopId, 'po:$day').toString().padLeft(3, '0')}';
    final location = body['location']?.toString().trim();
    final p = {
      'id': _id(),
      'shopId': shopId,
      'branchId': branchId,
      'supplierId': supplierId,
      'supplierName': supplierName,
      'invoiceNumber': invoiceNumber,
      'invoiceDate': body['invoiceDate'] != null ? _iso(DateTime.parse(body['invoiceDate'].toString())) : _ts,
      'status': 'PENDING',
      'grossAmount': gross,
      'discountAmount': discount,
      'gstAmount': gst,
      'totalAmount': total,
      'amountPaid': paid,
      'balanceDue': _r2(total - paid),
      'paymentMode': body['paymentMode']?.toString() ?? 'CASH',
      'location': location == null || location.isEmpty ? null : location,
      'notes': body['notes']?.toString(),
      'userId': c.user['id'],
      'userName': c.user['name'],
      'receivedAt': null,
      'createdAt': _ts,
      'updatedAt': _ts,
      'items': items,
    };
    _c('purchases').add(p);
    if (supplierId != null) {
      final s = _byId('suppliers', supplierId)!;
      s['currentBalance'] = _r2(_n(s['currentBalance']) + total - paid);
    }
    if (status == 'RECEIVED') _receivePurchase(c.user, p, branchId, p['location'] as String?);
    _log(c.user, shopId, 'purchase_created', '${p['status'] == 'PENDING' ? 'Purchase Order' : 'Purchase'} $invoiceNumber – ₹${_fmt(total)}');
    return p;
  }

  dynamic _purchaseRoutes(_Ctx c) {
    final r = c.r;
    final s = r.seg;
    c.require(['purchases.manage']);
    _requireFeature(c, 'purchases');
    if (r.method == 'GET' && s.length == 1) {
      final (from, to) = r.range();
      return (_c('purchases')
              .where((p) =>
                  p['shopId'] == c.shopId &&
                  (r.q['status'] == null || p['status'] == r.q['status']) &&
                  (r.q['supplierId'] == null || p['supplierId'] == r.q['supplierId']) &&
                  _within(p['invoiceDate'], from, to))
              .toList()
            ..sort((a, b) => _byDateDesc(a, b, 'invoiceDate')))
          .take(500)
          .toList();
    }
    if (r.method == 'POST' && s.length == 1) return _createPurchase(c, r.body);
    final p = _find('purchases', (x) => x['id'] == (s.length > 1 ? s[1] : null) && x['shopId'] == c.shopId);
    if (p == null) throw _notFound('Purchase');
    if (r.method == 'GET' && s.length == 2) return {...p, 'supplier': _byId('suppliers', p['supplierId'])};
    if (r.method == 'POST' && s.length == 3 && s[2] == 'inward') {
      if (p['status'] == 'RECEIVED') throw _bad('Purchase already inwarded');
      _receivePurchase(c.user, p, c.branchId, r.str('location'));
      return p;
    }
    if (r.method == 'DELETE' && s.length == 2) {
      if (p['status'] == 'RECEIVED') throw _bad('Received purchases cannot be deleted; adjust stock instead');
      final sup = _byId('suppliers', p['supplierId']);
      if (sup != null) sup['currentBalance'] = _r2(_n(sup['currentBalance']) - _n(p['balanceDue']));
      _c('purchases').remove(p);
      return {'ok': true};
    }
    throw _notFound('Route');
  }

  // ───────────────────────────── billing ─────────────────────────────

  static bool _effective(J b) => b['status'] == 'COMPLETED' && b['isCancelled'] != true && b['isDeleted'] != true;

  static J _computeLine(double qty, double price, double discount, double gstPercent, bool gstInclusive) {
    final gross = _r2(qty * price - discount);
    if (gstInclusive) {
      final taxable = _r2(gross / (1 + gstPercent / 100));
      return {'taxable': taxable, 'gst': _r2(gross - taxable), 'lineTotal': gross};
    }
    final gst = _r2(gross * gstPercent / 100);
    return {'taxable': gross, 'gst': gst, 'lineTotal': _r2(gross + gst)};
  }

  static J _computeTotals(List<J> lines, String discountType, double discountValue, double loyaltyRedeem, String roundMode) {
    final subtotal = _r2(lines.fold(0.0, (s, l) => s + _n(l['taxableAmount'])));
    final totalGst = _r2(lines.fold(0.0, (s, l) => s + _n(l['gstAmount'])));
    final itemDiscount = _r2(lines.fold(0.0, (s, l) => s + _n(l['discount'])));
    final gross = _r2(subtotal + totalGst);
    var discount = discountType == 'percent' ? _r2(gross * (discountValue > 100 ? 100 : discountValue) / 100) : discountValue;
    if (discount > gross) discount = gross;
    final rest = _r2(gross - discount);
    final redeem = loyaltyRedeem < rest ? loyaltyRedeem : rest;
    final exact = _r2(gross - discount - redeem);
    final total = roundMode == 'down' ? (exact + 1e-9).floorToDouble() : roundMode == 'up' ? (exact - 1e-9).ceilToDouble() : exact;
    return {
      'subtotal': subtotal,
      'totalGst': totalGst,
      'itemDiscount': itemDiscount,
      'discount': _r2(discount),
      'loyaltyRedeem': _r2(redeem),
      'roundOff': _r2(total - exact),
      'total': total,
    };
  }

  /// Validated checkout input with the server's defaults (CheckoutSchema).
  J _checkoutInput(J b) {
    final id = b['id']?.toString();
    if (id == null || id.isEmpty) throw _bad('id: Required');
    String e(String k, String def, List<String> allowed) {
      final v = b[k]?.toString() ?? def;
      if (!allowed.contains(v)) throw _bad('$k: Invalid enum value');
      return v;
    }

    double d(dynamic v, [double def = 0]) => v == null ? def : _n(v);
    final items = (b['items'] as List? ?? const []).whereType<Map>().map((i) {
      final qty = _n(i['quantity']);
      if (qty <= 0) throw _bad('items.quantity: Number must be greater than 0');
      return <String, dynamic>{
        'productId': i['productId'],
        'productName': i['productName']?.toString().trim(),
        'quantity': qty,
        'soldPrice': i['soldPrice'] == null ? null : _n(i['soldPrice']),
        'priceType': i['priceType']?.toString() ?? 'base',
        'discount': d(i['discount']),
        'note': i['note'],
        'kotPrintedQuantity': d(i['kotPrintedQuantity']),
      };
    }).toList();
    if (items.isEmpty) throw _bad('items: Cart is empty');
    final phone = b['customerPhone']?.toString().trim();
    if (phone != null && phone.isNotEmpty && !RegExp(r'^\d{10}$').hasMatch(phone)) throw _bad('customerPhone: Must be 10 digits');
    return {
      'id': id,
      'kind': e('kind', 'SALE', ['SALE', 'EXPENSE']),
      'status': e('status', 'COMPLETED', ['WAITING', 'COMPLETED']),
      'editing': b['editing'] == true,
      'tableName': b['tableName']?.toString().trim(),
      'customerId': b['customerId'],
      'customerPhone': phone == null || phone.isEmpty ? null : phone,
      'customerName': b['customerName']?.toString().trim(),
      'items': items,
      'discountType': e('discountType', 'flat', ['flat', 'percent']),
      'discountValue': d(b['discountValue']),
      'loyaltyPointsToRedeem': d(b['loyaltyPointsToRedeem']),
      'roundMode': e('roundMode', 'none', ['none', 'down', 'up']),
      'paymentMethod': e('paymentMethod', 'CASH', ['CASH', 'UPI', 'CARD', 'CREDIT', 'SPLIT', 'BANK', 'CHEQUE', 'ONEPE', 'ADVANCE']),
      'receivedAmount': b['receivedAmount'] == null ? null : _n(b['receivedAmount']),
      'cashAmount': d(b['cashAmount']),
      'upiAmount': d(b['upiAmount']),
      'cardAmount': d(b['cardAmount']),
      'giveChange': b['giveChange'] != false,
      'note': b['note'],
      'billDate': b['billDate'] == null ? null : _iso(DateTime.parse(b['billDate'].toString())),
    };
  }

  J? _resolveCustomer(String shopId, J input) {
    J active(J c) {
      if (c['isArchived'] == true) {
        c['isArchived'] = false;
        c['archivedAt'] = null;
      }
      return c;
    }

    if (input['customerId'] != null) {
      final c = _find('customers', (x) => x['id'] == input['customerId'] && x['shopId'] == shopId);
      if (c == null) throw _notFound('Customer');
      return active(c);
    }
    final phone = input['customerPhone'] as String?;
    if (phone != null) {
      final existing = _find('customers', (x) => x['shopId'] == shopId && x['phone'] == phone);
      if (existing != null) return active(existing);
      return _newCustomer(shopId, name: (input['customerName'] as String?) ?? '', phone: phone);
    }
    return null;
  }

  List<J> _priceItems(String shopId, String branchId, J input, J settings, bool offline, List<String> priceChanges) {
    return (input['items'] as List).cast<J>().map((i) {
      final p = i['productId'] == null ? null : _find('products', (x) => x['id'] == i['productId'] && x['shopId'] == shopId);
      if (i['productId'] != null && p == null) throw _bad('Product ${i['productId']} not found');
      if (p == null && (i['productName'] as String?)?.isNotEmpty != true) throw _bad('Ad-hoc item needs a productName');
      if (p != null && p['isActive'] != true && !offline) throw _bad('${p['name']} is archived – restore it in Inventory first');
      final pb = p == null ? null : _pb(p['id'], branchId);
      if (p != null && p['branchScope'] == 'SPECIFIC' && pb?['enabled'] != true) throw _bad('${p['name']} is not available in current branch');
      final branchPrice = pb?['price'] != null ? _n(pb!['price']) : null;
      final original = branchPrice ?? (p != null ? _n(p['basePrice']) : _n(i['soldPrice']));
      if (i['priceType'] == 'custom' && i['soldPrice'] == null) throw _bad('Enter price for ${p?['name'] ?? i['productName']}');
      final entered = p == null || p['isPriceVariable'] == true || input['kind'] == 'EXPENSE';
      final sold = (entered || offline) && i['soldPrice'] != null ? _n(i['soldPrice']) : original;
      if (offline && !entered && _r2(sold) != _r2(original)) {
        priceChanges.add('${p['name']} sold at ₹${_fmt(_r2(sold))} (item price now ₹${_fmt(_r2(original))})');
      }
      final gstPercent = input['kind'] == 'EXPENSE' ? 0.0 : (p != null ? _n(p['gstPercent']) : 0.0);
      final line = _computeLine(_n(i['quantity']), sold, _n(i['discount']), gstPercent, settings['gstInclusive'] == true);
      return <String, dynamic>{
        'id': _id(),
        'productId': p?['id'],
        'productName': p?['name'] ?? i['productName'],
        'categoryId': p?['categoryId'],
        'hsnCode': p?['hsnCode'],
        'quantity': _r3(_n(i['quantity'])),
        'originalPrice': original,
        'soldPrice': _r2(sold),
        'priceType': sold == original ? (branchPrice != null ? 'branch' : 'base') : 'custom',
        'discount': _r2(_n(i['discount'])),
        'gstPercent': gstPercent,
        'isIgst': p?['isIgst'] ?? false,
        'taxableAmount': line['taxable'],
        'gstAmount': line['gst'],
        'lineTotal': line['lineTotal'],
        'note': i['note'],
        'kotPrintedQuantity': _n(i['kotPrintedQuantity']),
        'batchAllocations': null,
      };
    }).toList();
  }

  void _applyBillEffects(J bill, J? user, J settings, Map<String, bool> on, String label) {
    final items = (bill['items'] as List).cast<J>();
    if (bill['kind'] == 'SALE') {
      for (final it in items) {
        if (it['productId'] == null) continue;
        final product = _byId('products', it['productId']);
        if (product?['trackStock'] != true) continue;
        _moveStock(_MoveCtx(bill['shopId'], bill['branchId'], user, refType: 'bill', refId: bill['id'], note: '$label${bill['billNo']}'),
            it['productId'], it['productName'], -_n(it['quantity']), 'sale');
        it['batchAllocations'] = _consumeBatches(bill['shopId'], bill['branchId'], it['productId'], _n(it['quantity']));
      }
    }
    if (bill['customerId'] != null && bill['kind'] == 'SALE') {
      final c = _byId('customers', bill['customerId'])!;
      final opening = _n(c['currentBalance']);
      final applied = _r2(_n(bill['receivedAmount']) - _n(bill['changeAmount']));
      final closing = _r2(opening + _n(bill['totalAmount']) - applied);
      final earned = on['loyalty'] == true ? (_n(bill['totalAmount']) / _n(settings['loyaltyPointsRatio'])).floorToDouble() : 0.0;
      c['currentBalance'] = closing;
      c['loyaltyPoints'] = _r2(_n(c['loyaltyPoints']) + earned - _n(bill['loyaltyPointsRedeemed']));
      c['updatedAt'] = _ts;
      bill['customerOpeningBal'] = opening;
      bill['customerClosingBal'] = closing;
      bill['loyaltyPointsEarned'] = earned;
      for (final it in items) {
        if (it['productId'] == null) continue;
        final cp = _find('customerPrices', (x) => x['customerId'] == c['id'] && x['productId'] == it['productId']);
        if (cp != null) {
          cp['lastPrice'] = it['soldPrice'];
          cp['updatedAt'] = _ts;
        } else {
          _c('customerPrices').add({'customerId': c['id'], 'productId': it['productId'], 'lastPrice': it['soldPrice'], 'updatedAt': _ts});
        }
      }
    }
  }

  void _revertBillEffects(J bill, J? user, String label) {
    if (bill['kind'] == 'SALE') {
      for (final it in (bill['items'] as List).cast<J>()) {
        if (it['productId'] == null) continue;
        if (_byId('products', it['productId'])?['trackStock'] != true) continue;
        _moveStock(_MoveCtx(bill['shopId'], bill['branchId'], user, refType: 'bill', refId: bill['id'], note: '$label${bill['billNo']}'),
            it['productId'], it['productName'], _n(it['quantity']), 'sale_reversal');
        _restoreBatches(it['batchAllocations']);
        it['batchAllocations'] = null;
      }
    }
    if (bill['customerId'] != null && bill['kind'] == 'SALE') {
      final c = _byId('customers', bill['customerId']);
      if (c != null) {
        final applied = _r2(_n(bill['receivedAmount']) - _n(bill['changeAmount']));
        c['currentBalance'] = _r2(_n(c['currentBalance']) - (_n(bill['totalAmount']) - applied));
        c['loyaltyPoints'] = _r2(_n(c['loyaltyPoints']) + _n(bill['loyaltyPointsRedeemed']) - _n(bill['loyaltyPointsEarned']));
        c['updatedAt'] = _ts;
      }
    }
  }

  J _checkout(J user, String shopId, String branchId, J input, {bool offline = false}) {
    final shop = _byId('shops', shopId)!;
    final settings = _readSettings(shop['settings']);
    final on = _features(shop);
    final branch = _byId('branches', branchId)!;
    final existing = _byId('bills', input['id']);
    if (existing != null && existing['shopId'] != shopId) throw ApiException(403, 'Permission denied');
    if (existing != null && existing['status'] == 'COMPLETED') {
      if (input['editing'] == true) throw ApiException(409, 'Completed bills cannot be edited. Cancel the bill and create a new one.');
      return existing;
    }
    if (existing != null && (existing['isDeleted'] == true || existing['isCancelled'] == true)) throw ApiException(409, 'Bill is cancelled or deleted');

    final kind = input['kind'] as String;
    final status = input['status'] as String;
    final method = input['paymentMethod'] as String;
    final customer = kind == 'SALE' ? _resolveCustomer(shopId, input) : null;
    if (method == 'CREDIT' && customer == null) throw _bad('Select a customer for credit sales');

    final prodIds = (input['items'] as List).cast<J>().map((i) => i['productId']).whereType<String>().toList();
    if (kind == 'EXPENSE' || prodIds.isNotEmpty) {
      final cats = prodIds.map((id) => _byId('categories', _byId('products', id)?['categoryId']));
      final hasExpense = cats.any((c) => c?['isExpenseCategory'] == true);
      final hasSale = cats.any((c) => c?['isExpenseCategory'] != true);
      if (kind == 'SALE' && hasExpense) throw _bad('Cannot mix expense items with customer sales.');
      if (kind == 'EXPENSE' && hasSale) throw _bad('Cannot mix sales items with an expense voucher.');
    }

    final priceChanges = <String>[];
    final lines = _priceItems(shopId, branchId, input, settings, offline, priceChanges);
    final available = customer == null ? 0.0 : _n(customer['loyaltyPoints']);
    final redeemReq = on['loyalty'] == true ? (_n(input['loyaltyPointsToRedeem']) < available ? _n(input['loyaltyPointsToRedeem']) : available) : 0.0;
    final totals = _computeTotals(lines, input['discountType'], _n(input['discountValue']), redeemReq, input['roundMode']);
    final total = _n(totals['total']);

    double received;
    if (method == 'CREDIT' || method == 'ADVANCE') {
      received = 0;
    } else if (method == 'SPLIT') {
      received = _r2(_n(input['cashAmount']) + _n(input['upiAmount']) + _n(input['cardAmount']));
    } else {
      received = input['receivedAmount'] == null ? total : _n(input['receivedAmount']);
    }
    if (customer == null && kind == 'SALE' && received < total && status == 'COMPLETED') {
      throw _bad('Received amount is less than bill total. Select a customer to record the balance as due.');
    }
    final change = customer != null && input['giveChange'] == false ? 0.0 : (_r2(received - total) > 0 ? _r2(received - total) : 0.0);
    final paying = customer != null && kind == 'SALE' && status == 'COMPLETED';
    final shortfall = paying ? (_r2(total - (received - change)) > 0 ? _r2(total - (received - change)) : 0.0) : 0.0;
    final adv = -_n(customer?['currentBalance']);
    final advanceUsed = shortfall < (adv > 0 ? adv : 0) ? shortfall : (adv > 0 ? adv : 0.0);
    if (method == 'ADVANCE' && shortfall - advanceUsed > 0.009) {
      throw _bad('Advance is not enough for this bill – collect the remaining ${_fmt(_r2(shortfall - advanceUsed))}.');
    }
    if (on['credit'] != true && shortfall - advanceUsed > 0.009) {
      throw _bad('Customer credit is turned off for this shop – collect the full amount (Settings → Features).');
    }

    final billDate = (input['billDate'] as String?) ?? existing?['billDate'] ?? _ts;
    final billNo = existing?['billNo'] ?? _nextBillNo(shopId, shop['name'], branch['code'], kind, _date(billDate).toLocal());
    final completed = status == 'COMPLETED';
    final bill = existing ??
        <String, dynamic>{
          'id': input['id'],
          'createdAt': _ts,
          'isCancelled': false,
          'cancelledByUserId': null,
          'cancelledByUserName': null,
          'cancelledAt': null,
          'cancelReason': null,
          'isDeleted': false,
          'deletedByUserId': null,
          'deletedByUserName': null,
          'deletedAt': null,
          'customerOpeningBal': null,
          'customerClosingBal': null,
          'loyaltyPointsEarned': 0.0,
        };
    bill.addAll({
      'shopId': shopId,
      'branchId': branchId,
      'billNo': billNo,
      'kind': kind,
      'status': status,
      'tableName': input['tableName'],
      'customerId': customer?['id'],
      'customerName': (customer != null ? customer['name'] : input['customerName']) is String &&
              ((customer != null ? customer['name'] : input['customerName']) as String).isNotEmpty
          ? (customer != null ? customer['name'] : input['customerName'])
          : null,
      'customerContact': customer?['phone'] ?? input['customerPhone'],
      'subtotal': totals['subtotal'],
      'totalGst': totals['totalGst'],
      'itemDiscount': totals['itemDiscount'],
      'discount': totals['discount'],
      'loyaltyPointsRedeemed': totals['loyaltyRedeem'],
      'roundOff': totals['roundOff'],
      'totalAmount': total,
      'receivedAmount': completed ? received : 0.0,
      'changeAmount': completed ? change : 0.0,
      'advanceUsed': _r2(advanceUsed),
      'paymentMethod': method,
      'cashAmount': method == 'CASH' ? received : _n(input['cashAmount']),
      'upiAmount': method == 'UPI' ? received : _n(input['upiAmount']),
      'cardAmount': method == 'CARD' ? received : _n(input['cardAmount']),
      'note': input['note'],
      'userId': existing?['userId'] ?? user['id'],
      'userName': existing?['userName'] ?? user['name'],
      'billDate': billDate,
      'updatedAt': _ts,
      'items': lines,
    });
    if (existing == null) _c('bills').add(bill);
    if (completed) _applyBillEffects(bill, user, settings, on, 'Bill: ');
    final kept = paying ? _r2(received - change - total) : 0.0;
    if (kept > 0.009) {
      _log(user, shopId, 'payment_received', '₹${_fmt(kept)} change kept as advance on bill $billNo for ${_label(customer!)}',
          {'billId': bill['id'], 'customerId': customer['id']});
    }
    if (priceChanges.isNotEmpty) {
      _log(user, shopId, 'offline_price_difference', 'Offline bill $billNo: ${priceChanges.join('; ')}', {'billId': bill['id']});
    }
    return bill;
  }

  dynamic _billRoutes(_Ctx c) {
    final r = c.r;
    final s = r.seg;
    if (r.method == 'GET' && s.length == 1) {
      c.require(['bills.view', 'bills.create']);
      final q = r.q['q']?.trim();
      final status = r.q['status'];
      final all = r.q['allBranches'] == 'true';
      final (from, to) = r.range();
      final branchId = all ? null : c.branchId;
      final own = c.user['role'] == 'CASHIER' || c.user['role'] == 'BILLER';
      final limit = (int.tryParse(r.q['limit'] ?? '') ?? 200).clamp(1, 1000);
      return (_c('bills').where((b) {
        if (b['shopId'] != c.shopId) return false;
        if (branchId != null && b['branchId'] != branchId) return false;
        if ((b['isDeleted'] == true) != (r.q['deleted'] == 'true')) return false;
        if (status == 'waiting' && b['status'] != 'WAITING') return false;
        if (status == 'completed' && b['status'] != 'COMPLETED') return false;
        if (r.q['kind'] != null && b['kind'] != r.q['kind']) return false;
        if (!_within(b['billDate'], from, to)) return false;
        if (q != null && q.isNotEmpty && !(_has(b['billNo'], q) || _has(b['customerName'], q) || (b['customerContact'] as String?)?.contains(q) == true)) return false;
        if (own && b['userId'] != c.user['id']) return false;
        return true;
      }).toList()
            ..sort((a, b) => _byDateDesc(a, b, 'billDate')))
          .take(limit)
          .toList();
    }
    if (r.method == 'POST' && s.length == 2 && s[1] == 'checkout') {
      c.require(['bills.create']);
      return _checkout(c.user, c.shopId, c.branchId, _checkoutInput(r.body));
    }
    final b = _find('bills', (x) => x['id'] == (s.length > 1 ? s[1] : null) && x['shopId'] == c.shopId);
    if (b == null) throw _notFound('Bill');
    if (r.method == 'GET' && s.length == 2) return {...b, 'customer': _byId('customers', b['customerId'])};
    if (r.method == 'POST' && s.length == 3 && s[2] == 'kot') {
      c.require(['bills.create']);
      _requireFeature(c, 'kot');
      final items = (b['items'] as List).cast<J>();
      final pending = [
        for (final i in items)
          if (_r3(_n(i['quantity']) - _n(i['kotPrintedQuantity'])) > 0)
            {'productName': i['productName'], 'note': i['note'], 'quantity': _r3(_n(i['quantity']) - _n(i['kotPrintedQuantity']))},
      ];
      for (final i in items) {
        i['kotPrintedQuantity'] = i['quantity'];
      }
      return {'billNo': b['billNo'], 'tableName': b['tableName'], 'items': pending};
    }
    if (r.method == 'POST' && s.length == 3 && s[2] == 'cancel') {
      c.require(['bills.cancel']);
      if (b['isCancelled'] == true) return b;
      if (b['status'] != 'COMPLETED') throw ApiException(409, 'Waiting orders are not billed yet – delete the order instead.');
      if (b['isDeleted'] == true) throw ApiException(409, 'Bill is deleted');
      final reason = (r.body['reason'] ?? '').toString().trim();
      if (reason.isEmpty) throw _bad('Enter a reason for cancelling the bill');
      _revertBillEffects(b, c.user, 'Reversed from Cancelled Bill: ');
      b.addAll({'isCancelled': true, 'cancelledAt': _ts, 'cancelledByUserId': c.user['id'], 'cancelledByUserName': c.user['name'], 'cancelReason': reason, 'updatedAt': _ts});
      _log(c.user, c.shopId, 'bill_cancelled', 'Cancelled bill ${b['billNo']}: $reason', {'billId': b['id'], 'total': b['totalAmount'], 'reason': reason});
      return b;
    }
    if (r.method == 'DELETE' && s.length == 2) {
      c.require(['bills.delete']);
      if (b['isDeleted'] == true) return b;
      if (b['status'] == 'COMPLETED') throw ApiException(409, 'Completed bills cannot be deleted. Cancel the bill instead.');
      b.addAll({'isDeleted': true, 'deletedAt': _ts, 'deletedByUserId': c.user['id'], 'deletedByUserName': c.user['name'], 'updatedAt': _ts});
      _log(c.user, c.shopId, 'bill_deleted', 'Deleted bill ${b['billNo']} for ₹${_fmt(_n(b['totalAmount']))}', {'billId': b['id'], 'total': b['totalAmount']});
      return b;
    }
    if (r.method == 'POST' && s.length == 3 && s[2] == 'restore') {
      c.require(['bills.cancel', 'bills.delete']);
      if (b['isDeleted'] != true && b['isCancelled'] != true) return b;
      final role = c.user['role'];
      if (b['isCancelled'] == true && role != 'ADMIN' && role != 'SUPER_ADMIN') throw ApiException(403, 'Only the shop admin can restore a cancelled bill');
      b.addAll({
        'isDeleted': false, 'deletedAt': null, 'deletedByUserId': null, 'deletedByUserName': null,
        'isCancelled': false, 'cancelledAt': null, 'cancelledByUserId': null, 'cancelledByUserName': null, 'cancelReason': null,
        'updatedAt': _ts,
      });
      if (b['status'] == 'COMPLETED') {
        final shop = _byId('shops', c.shopId)!;
        _applyBillEffects(b, c.user, _readSettings(shop['settings']), _features(shop), 'Re-deducted from Restored Bill: ');
      }
      _log(c.user, c.shopId, 'bill_restored', 'Restored bill ${b['billNo']}', {'billId': b['id']});
      return b;
    }
    if (r.method == 'DELETE' && s.length == 3 && s[2] == 'permanent') {
      c.require(['bills.delete']);
      if (b['status'] == 'COMPLETED') throw ApiException(409, 'Completed bills are kept for the record and cannot be deleted.');
      _c('bills').remove(b);
      _log(c.user, c.shopId, 'bill_deleted', 'Permanently deleted bill ${b['billNo']}', {'billId': b['id'], 'permanent': true});
      return {'ok': true};
    }
    throw _notFound('Route');
  }

  dynamic _syncRoutes(_Ctx c) {
    final r = c.r;
    if (r.method == 'POST' && r.seg.length == 2 && r.seg[1] == 'push') {
      c.require(['bills.create']);
      final results = <J>[];
      for (final raw in (r.body['bills'] as List? ?? const [])) {
        final id = raw is Map ? raw['id']?.toString() : null;
        try {
          final input = _checkoutInput(Map<String, dynamic>.from(raw as Map));
          final existing = _byId('bills', input['id']);
          if (existing != null && existing['shopId'] == c.shopId && existing['status'] != 'WAITING') {
            results.add({'id': id, 'ok': true, 'billNo': existing['billNo'], 'duplicate': true});
            continue;
          }
          final b = _checkout(c.user, c.shopId, c.branchId, input, offline: true);
          results.add({'id': b['id'], 'ok': true, 'billNo': b['billNo']});
        } catch (e) {
          results.add({'id': id, 'ok': false, 'error': e.toString()});
        }
      }
      return {'results': results, 'synced': results.where((x) => x['ok'] == true).length};
    }
    if (r.method == 'GET' && r.seg.length == 2 && r.seg[1] == 'pull') {
      return {
        'serverTime': _ts,
        'shop': _byId('shops', c.shopId),
        'branches': _c('branches').where((b) => b['shopId'] == c.shopId).toList(),
        'categories': _c('categories').where((b) => b['shopId'] == c.shopId).toList(),
        'products': _c('products').where((b) => b['shopId'] == c.shopId).toList(),
        'customers': _c('customers').where((b) => b['shopId'] == c.shopId).toList(),
        'bills': <J>[],
      };
    }
    throw _notFound('Route');
  }

  // ───────────────────────────── reports ─────────────────────────────

  static DateTime _sod(DateTime d) => DateTime(d.year, d.month, d.day);
  static DateTime _eod(DateTime d) => DateTime(d.year, d.month, d.day, 23, 59, 59, 999);

  static (DateTime, DateTime) _resolveRange(Map<String, String> q) {
    final now = DateTime.now();
    switch (q['preset']) {
      case 'yesterday':
        final y = now.subtract(const Duration(days: 1));
        return (_sod(y), _eod(y));
      case 'last7':
        return (_sod(now.subtract(const Duration(days: 6))), _eod(now));
      case 'week':
        return (_sod(now.subtract(Duration(days: now.weekday - 1))), _eod(now));
      case 'month':
        return (DateTime(now.year, now.month, 1), _eod(now));
      case 'last_month':
        return (DateTime(now.year, now.month - 1, 1), _eod(DateTime(now.year, now.month, 0)));
    }
    return (
      q['from'] != null ? _sod(DateTime.parse(q['from']!)) : _sod(now),
      q['to'] != null ? _eod(DateTime.parse(q['to']!)) : _eod(now),
    );
  }

  List<J> _reportBills(_Rf f, [String? kind]) => _c('bills')
      .where((b) =>
          b['shopId'] == f.shopId &&
          (f.branchId == null || b['branchId'] == f.branchId) &&
          (f.userId == null || b['userId'] == f.userId) &&
          (f.customerId == null || b['customerId'] == f.customerId) &&
          (kind == null || b['kind'] == kind) &&
          _effective(b) &&
          _within(b['billDate'], f.from, f.to))
      .toList()
    ..sort((a, b) => (a['billDate'] as String).compareTo(b['billDate'] as String));

  static String _bucketKey(DateTime d, String b) => switch (b) {
        'hour' => '${_p2(d.hour)}:00',
        'day' => '${d.year}-${_p2(d.month)}-${_p2(d.day)}',
        'week' => () {
            final s = d.subtract(Duration(days: d.weekday - 1));
            return 'W ${s.year}-${_p2(s.month)}-${_p2(s.day)}';
          }(),
        _ => '${d.year}-${_p2(d.month)}',
      };

  dynamic _reportRoutes(_Ctx c) {
    final r = c.r;
    final s = r.seg;
    c.require(['reports.view', 'reports.export']);
    if (r.method != 'GET' || s.length < 2) throw _notFound('Route');
    final (from, to) = _resolveRange(r.q);
    _Rf f() => _Rf(
          c.shopId,
          from,
          to,
          r.q['branch'] == 'all' ? null : c.branchId,
          c.user['role'] == 'SALESMAN' ? c.user['id'] : r.q['userId'],
          r.q['customerId'],
        );
    switch (s[1]) {
      case 'summary':
        return _summary(f(), r.q['bucket'] ?? 'auto');
      case 'sales-matrix':
        return _salesMatrix(f());
      case 'customer-sales':
        return _customerSales(f());
      case 'customer-ledger':
        final cu = _find('customers', (x) => x['id'] == (s.length > 2 ? s[2] : null) && x['shopId'] == c.shopId);
        if (cu == null) throw _notFound('Customer');
        return _customerLedger(cu, r.q['sinceRegistration'] == 'true' ? null : from, to);
      case 'outstanding':
        return _outstanding(c.shopId, r.q['filter'] ?? 'all');
      case 'user-sales':
        return _userSales(f());
      case 'inventory':
        return _inventory(c.shopId, r.q['branch'] == 'all' ? null : c.branchId, r.q['location']);
      case 'gst':
        return _gst(f());
      case 'purchases':
        return _purchaseReport(f());
      case 'branch-sales':
        return _branchSales(f());
    }
    throw _notFound('Route');
  }

  J _summary(_Rf f, String bucket) {
    final sales = _reportBills(f, 'SALE');
    final expenses = _reportBills(f, 'EXPENSE');
    final payments = _c('customerPayments')
        .where((p) => p['shopId'] == f.shopId && (f.branchId == null || p['branchId'] == f.branchId) && _within(p['createdAt'], f.from, f.to))
        .toList();
    final days = f.to.difference(f.from).inMinutes / 1440;
    final b = bucket != 'auto' ? bucket : days <= 1.01 ? 'hour' : days <= 62 ? 'day' : days <= 200 ? 'week' : 'month';
    double sum(Iterable<J> xs, double Function(J) g) => _r2(xs.fold(0.0, (s, x) => s + g(x)));
    final gross = sum(sales, (x) => _n(x['subtotal']) + _n(x['totalGst']) + _n(x['itemDiscount']));
    final discounts = sum(sales, (x) => _n(x['itemDiscount']) + _n(x['discount']) + _n(x['loyaltyPointsRedeemed']));
    final net = sum(sales, (x) => _n(x['totalAmount']));
    final exp = sum(expenses, (x) => _n(x['totalAmount']));
    final collected = _r2(sum(sales, (x) => _n(x['receivedAmount']) - _n(x['changeAmount'])) +
        sum(payments, (p) => (p['isRefund'] == true ? -1 : 1) * _n(p['amount'])));
    final byMethod = <String, double>{};
    void add(String k, double v) => byMethod[k] = _r2((byMethod[k] ?? 0) + v);
    for (final x in sales) {
      if (x['paymentMethod'] == 'SPLIT') {
        add('CASH', _n(x['cashAmount']));
        add('UPI', _n(x['upiAmount']));
        add('CARD', _n(x['cardAmount']));
      } else {
        add(x['paymentMethod'], _n(x['totalAmount']));
      }
    }
    final trend = <String, J>{};
    for (final x in sales) {
      final k = _bucketKey(_date(x['billDate']).toLocal(), b);
      final t = trend.putIfAbsent(k, () => {'label': k, 'revenue': 0.0, 'bills': 0});
      t['revenue'] = _r2(_n(t['revenue']) + _n(x['totalAmount']));
      t['bills'] = (t['bills'] as int) + 1;
    }
    final series = trend.values.toList()..sort((a, c) => (a['label'] as String).compareTo(c['label'] as String));
    J? peak;
    for (final t in series) {
      if (peak == null || _n(t['revenue']) > _n(peak['revenue'])) peak = t;
    }
    final items = <String, J>{};
    for (final x in sales) {
      for (final i in (x['items'] as List).cast<J>()) {
        final it = items.putIfAbsent(i['productId'] ?? i['productName'], () => {'name': i['productName'], 'qty': 0.0, 'amount': 0.0});
        it['qty'] = _r3(_n(it['qty']) + _n(i['quantity']));
        it['amount'] = _r2(_n(it['amount']) + _n(i['lineTotal']));
      }
    }
    return {
      'range': {'from': _iso(f.from), 'to': _iso(f.to), 'bucket': b},
      'grossSales': gross,
      'discounts': discounts,
      'netSales': net,
      'expenses': exp,
      'netCollection': _r2(collected - exp),
      'netAfterExpenses': _r2(net - exp),
      'transactions': sales.length,
      'expenseVouchers': expenses.length,
      'paymentsReceived': sum(payments, (p) => _n(p['amount'])),
      'byPaymentMethod': byMethod,
      'trend': series,
      'peak': peak,
      'topItems': (items.values.toList()..sort((a, c) => _n(c['amount']).compareTo(_n(a['amount'])))).take(10).toList(),
    };
  }

  J _salesMatrix(_Rf f) {
    final rows = _reportBills(f, 'SALE');
    final cats = {for (final c in _c('categories').where((c) => c['shopId'] == f.shopId)) c['id']: c['name']};
    final m = <String, J>{};
    for (final b in rows) {
      for (final i in (b['items'] as List).cast<J>()) {
        final r = m.putIfAbsent(i['productId'] ?? i['productName'], () => {
              'productId': i['productId'],
              'name': i['productName'],
              'category': cats[i['categoryId']] ?? 'Uncategorized',
              'qty': 0.0,
              'amount': 0.0,
              'gst': 0.0,
            });
        r['qty'] = _r3(_n(r['qty']) + _n(i['quantity']));
        r['amount'] = _r2(_n(r['amount']) + _n(i['lineTotal']));
        r['gst'] = _r2(_n(r['gst']) + _n(i['gstAmount']));
      }
    }
    final items = m.values.toList()
      ..sort((a, b) {
        final c = (a['category'] as String).compareTo(b['category'] as String);
        return c != 0 ? c : _n(b['amount']).compareTo(_n(a['amount']));
      });
    final grid = <String, J>{};
    for (final b in rows) {
      final r = grid.putIfAbsent(b['customerId'] ?? 'walk-in', () => {'customer': b['customerName'] ?? 'Walk-in', 'cells': <String, dynamic>{}, 'qty': 0.0, 'amount': 0.0});
      for (final i in (b['items'] as List).cast<J>()) {
        final cell = (r['cells'] as Map).putIfAbsent(i['productName'], () => <String, dynamic>{'qty': 0.0, 'amount': 0.0}) as Map;
        cell['qty'] = _r3(_n(cell['qty']) + _n(i['quantity']));
        cell['amount'] = _r2(_n(cell['amount']) + _n(i['lineTotal']));
        r['qty'] = _r3(_n(r['qty']) + _n(i['quantity']));
        r['amount'] = _r2(_n(r['amount']) + _n(i['lineTotal']));
      }
    }
    final customers = grid.values.toList()..sort((a, b) => _n(b['amount']).compareTo(_n(a['amount'])));
    return {
      'items': items,
      'products': items.map((i) => i['name']).toList(),
      'customers': customers,
      'activeCustomers': customers.length,
      'totalQty': _r3(items.fold(0.0, (s, i) => s + _n(i['qty']))),
      'totalAmount': _r2(items.fold(0.0, (s, i) => s + _n(i['amount']))),
    };
  }

  J _outstanding(String shopId, String filter) {
    final customers = _c('customers').where((c) => c['shopId'] == shopId).toList()
      ..sort((a, b) => (a['name'] as String).toLowerCase().compareTo((b['name'] as String).toLowerCase()));
    final rows = <J>[];
    for (final c in customers) {
      final bills = _c('bills').where((b) => b['customerId'] == c['id'] && b['kind'] == 'SALE' && _effective(b));
      final pays = _c('customerPayments').where((p) => p['customerId'] == c['id']);
      final totalBilled = _r2(bills.fold(0.0, (s, b) => s + _n(b['totalAmount'])));
      final received = _r2(bills.fold(0.0, (s, b) => s + _n(b['receivedAmount']) - _n(b['changeAmount'])) +
          pays.fold(0.0, (s, p) => s + (p['isRefund'] == true ? -1 : 1) * _n(p['amount'])));
      final out = _n(c['currentBalance']);
      final status = out > 0.009 ? 'DUE' : out < -0.009 ? 'ADVANCE' : 'SETTLED';
      if (filter == 'due' && status != 'DUE') continue;
      if (filter == 'settled' && status == 'DUE') continue;
      rows.add({
        'id': c['id'], 'name': c['name'], 'phone': c['phone'], 'createdAt': c['createdAt'],
        'openingBalance': _n(c['openingBalance']), 'totalBilled': totalBilled, 'totalReceived': received, 'outstandingBalance': out,
        'status': status,
      });
    }
    return {
      'customers': rows,
      'totalDue': _r2(rows.where((r) => _n(r['outstandingBalance']) > 0).fold(0.0, (s, r) => s + _n(r['outstandingBalance']))),
      'totalAdvance': _r2(rows.where((r) => _n(r['outstandingBalance']) < 0).fold(0.0, (s, r) => s - _n(r['outstandingBalance']))),
    };
  }

  List<J> _customerSales(_Rf f) {
    final m = <String, J>{};
    for (final b in _reportBills(f, 'SALE')) {
      final r = m.putIfAbsent(b['customerId'] ?? 'walk-in', () => {
            'customerId': b['customerId'], 'name': b['customerName'] ?? 'Walk-in', 'phone': b['customerContact'],
            'bills': 0, 'amount': 0.0, 'received': 0.0,
          });
      r['bills'] = (r['bills'] as int) + 1;
      r['amount'] = _r2(_n(r['amount']) + _n(b['totalAmount']));
      r['received'] = _r2(_n(r['received']) + _n(b['receivedAmount']) - _n(b['changeAmount']));
    }
    return m.values.toList()..sort((a, b) => _n(b['amount']).compareTo(_n(a['amount'])));
  }

  J _userSales(_Rf f) {
    final m = <String, J>{};
    for (final b in _reportBills(f, 'SALE')) {
      final r = m.putIfAbsent(b['userId'] ?? 'unknown', () => {
            'userId': b['userId'], 'userName': b['userName'] ?? 'Unknown User', 'billCount': 0, 'total': 0.0, 'items': <String, J>{},
          });
      r['billCount'] = (r['billCount'] as int) + 1;
      r['total'] = _r2(_n(r['total']) + _n(b['totalAmount']));
      for (final i in (b['items'] as List).cast<J>()) {
        final it = (r['items'] as Map<String, J>).putIfAbsent(i['productName'], () => {'name': i['productName'], 'qty': 0.0, 'amount': 0.0});
        it['qty'] = _r3(_n(it['qty']) + _n(i['quantity']));
        it['amount'] = _r2(_n(it['amount']) + _n(i['lineTotal']));
      }
    }
    final users = [
      for (final u in m.values)
        {...u, 'items': ((u['items'] as Map<String, J>).values.toList()..sort((a, b) => _n(b['amount']).compareTo(_n(a['amount']))))},
    ];
    return {'users': users, 'grandTotal': _r2(users.fold(0.0, (s, u) => s + _n(u['total'])))};
  }

  J _inventory(String shopId, String? branchId, String? location) {
    final products = _c('products')
        .where((p) => p['shopId'] == shopId && p['isActive'] == true && p['trackStock'] == true && (location == null || p['storageLocation'] == location))
        .toList()
      ..sort((a, b) => (a['name'] as String).toLowerCase().compareTo((b['name'] as String).toLowerCase()));
    final rows = [
      for (final p in products)
        () {
          final stock = _r3(_c('productBranches')
              .where((b) => b['productId'] == p['id'] && (branchId == null || b['branchId'] == branchId))
              .fold(0.0, (s, b) => s + _n(b['stock'])));
          final unit = _n(p['purchasePrice'] ?? p['basePrice']);
          return <String, dynamic>{
            'id': p['id'],
            'name': p['name'],
            'category': _byId('categories', p['categoryId'])?['name'] ?? 'General',
            'location': p['storageLocation'] ?? 'Unassigned',
            'stock': stock,
            'unitPrice': unit,
            'basePrice': _n(p['basePrice']),
            'value': _r2(stock * unit),
            'isLowStock': stock <= _n(p['lowStockThreshold']),
          };
        }(),
    ];
    final byLocation = <String, J>{};
    for (final r in rows) {
      final l = byLocation.putIfAbsent(r['location'], () => {'location': r['location'], 'products': 0, 'qty': 0.0, 'value': 0.0});
      l['products'] = (l['products'] as int) + 1;
      l['qty'] = _r3(_n(l['qty']) + _n(r['stock']));
      l['value'] = _r2(_n(l['value']) + _n(r['value']));
    }
    return {'items': rows, 'locations': byLocation.values.toList(), 'totalValue': _r2(rows.fold(0.0, (s, r) => s + _n(r['value'])))};
  }

  J _gst(_Rf f) {
    final rows = _reportBills(f, 'SALE');
    final hsn = <String, J>{};
    final slabs = <double, J>{};
    final invoices = [
      for (final b in rows)
        {
          'billNo': b['billNo'], 'date': b['billDate'], 'customer': b['customerName'] ?? 'Retail Customer',
          'taxable': _n(b['subtotal']), 'gst': _n(b['totalGst']), 'total': _n(b['totalAmount']),
        },
    ];
    for (final b in rows) {
      for (final i in (b['items'] as List).cast<J>()) {
        final rate = _n(i['gstPercent']);
        final taxable = _n(i['taxableAmount']);
        final tax = _n(i['gstAmount']);
        final igstOn = i['isIgst'] == true;
        final igst = igstOn ? tax : 0.0;
        final cgst = igstOn ? 0.0 : _r2(tax / 2);
        final sgst = igstOn ? 0.0 : _r2(tax - cgst);
        final code = (i['hsnCode'] as String?) ?? 'N/A';
        final h = hsn.putIfAbsent('$code@$rate', () => {'hsnCode': code, 'rate': rate, 'qty': 0.0, 'taxable': 0.0, 'cgst': 0.0, 'sgst': 0.0, 'igst': 0.0, 'totalTax': 0.0, 'gross': 0.0});
        h['qty'] = _r3(_n(h['qty']) + _n(i['quantity']));
        for (final (k, v) in [('taxable', taxable), ('cgst', cgst), ('sgst', sgst), ('igst', igst), ('totalTax', tax), ('gross', taxable + tax)]) {
          h[k] = _r2(_n(h[k]) + v);
        }
        final sl = slabs.putIfAbsent(rate, () => {'rate': rate, 'taxable': 0.0, 'cgst': 0.0, 'sgst': 0.0, 'igst': 0.0, 'gross': 0.0});
        for (final (k, v) in [('taxable', taxable), ('cgst', cgst), ('sgst', sgst), ('igst', igst), ('gross', taxable + tax)]) {
          sl[k] = _r2(_n(sl[k]) + v);
        }
      }
    }
    final hsnRows = hsn.values.toList()..sort((a, b) => (a['hsnCode'] as String).compareTo(b['hsnCode'] as String));
    double sum(String k) => _r2(hsnRows.fold(0.0, (s, r) => s + _n(r[k])));
    return {
      'hsn': hsnRows,
      'slabs': slabs.values.toList()..sort((a, b) => _n(a['rate']).compareTo(_n(b['rate']))),
      'invoices': invoices,
      'totals': {'taxable': sum('taxable'), 'cgst': sum('cgst'), 'sgst': sum('sgst'), 'igst': sum('igst'), 'totalTax': _r2(sum('cgst') + sum('sgst') + sum('igst'))},
    };
  }

  J _purchaseReport(_Rf f) {
    final purchases = _c('purchases')
        .where((p) => p['shopId'] == f.shopId && (f.branchId == null || p['branchId'] == f.branchId) && _within(p['invoiceDate'], f.from, f.to))
        .toList()
      ..sort((a, b) => (a['invoiceDate'] as String).compareTo(b['invoiceDate'] as String));
    final suppliers = <String, J>{};
    final products = <String, J>{};
    for (final p in purchases) {
      final k = (p['supplierName'] as String?) ?? 'Unknown Supplier';
      final s = suppliers.putIfAbsent(k, () => {'name': k, 'bills': 0, 'total': 0.0, 'paid': 0.0, 'balance': 0.0});
      s['bills'] = (s['bills'] as int) + 1;
      s['total'] = _r2(_n(s['total']) + _n(p['totalAmount']));
      s['paid'] = _r2(_n(s['paid']) + _n(p['amountPaid']));
      s['balance'] = _r2(_n(s['balance']) + _n(p['balanceDue']));
      for (final i in (p['items'] as List).cast<J>()) {
        final r = products.putIfAbsent(i['productId'], () => {'name': i['productName'], 'qty': 0.0, 'amount': 0.0});
        r['qty'] = _r3(_n(r['qty']) + _n(i['quantity']));
        r['amount'] = _r2(_n(r['amount']) + _n(i['total']));
      }
    }
    double sum(String k) => _r2(purchases.fold(0.0, (s, p) => s + _n(p[k])));
    return {
      'purchases': purchases,
      'suppliers': suppliers.values.toList(),
      'products': products.values.toList()..sort((a, b) => _n(b['amount']).compareTo(_n(a['amount']))),
      'totals': {'bills': purchases.length, 'amount': sum('totalAmount'), 'paid': sum('amountPaid'), 'due': sum('balanceDue')},
    };
  }

  List<J> _branchSales(_Rf f) {
    final rows = <String, J>{};
    for (final b in _reportBills(_Rf(f.shopId, f.from, f.to, null, f.userId, f.customerId), 'SALE')) {
      final r = rows.putIfAbsent(b['branchId'], () => {
            'branchId': b['branchId'],
            'branchName': _byId('branches', b['branchId'])?['name'] ?? b['branchId'],
            'bills': 0,
            'total': 0.0,
          });
      r['bills'] = (r['bills'] as int) + 1;
      r['total'] = _r2(_n(r['total']) + _n(b['totalAmount']));
    }
    return rows.values.toList();
  }

  // ───────────────────────────── roles ─────────────────────────────

  static const _allPermissions = [
    'bills.create', 'bills.view', 'bills.cancel', 'bills.delete', 'products.manage', 'products.edit_limited', 'customers.manage',
    'suppliers.manage', 'inventory.view', 'inventory.manage', 'purchases.manage', 'reports.view', 'reports.export',
    'settings.manage', 'users.manage', 'branches.manage', 'system.manage',
  ];

  static final _rolePermissions = <String, List<String>>{
    'SUPER_ADMIN': _allPermissions,
    'ADMIN': _allPermissions.where((p) => p != 'system.manage').toList(),
    'MANAGER': [
      'bills.create', 'bills.view', 'bills.cancel', 'bills.delete', 'products.manage', 'customers.manage', 'suppliers.manage',
      'inventory.view', 'inventory.manage', 'purchases.manage', 'reports.view', 'reports.export', 'settings.manage',
    ],
    'CASHIER': ['bills.create', 'bills.view', 'customers.manage'],
    'SALESMAN': ['bills.create', 'bills.view', 'reports.view', 'customers.manage'],
    'BILLER': ['bills.create'],
    'STORE_KEEPER': ['products.edit_limited', 'inventory.view', 'inventory.manage', 'purchases.manage', 'suppliers.manage'],
    'STOCK_MANAGER': ['products.manage', 'inventory.view', 'inventory.manage', 'reports.view', 'purchases.manage', 'suppliers.manage'],
  };

  static const _roleDescriptions = {
    'SUPER_ADMIN': ['Global System Control (All shops & Subscriptions)'],
    'ADMIN': ['Full Shop Control (Everything except global system settings)'],
    'MANAGER': ['Create, View & Delete Bills', 'Manage Products, Customers & Inventory', 'Export Reports & Printer Settings'],
    'CASHIER': ['Create Bills', 'View Bill History'],
    'SALESMAN': ['Create & View Bills', 'View Reports'],
    'BILLER': ['Create Bills (Fast Entry)'],
    'STORE_KEEPER': ['Update Stock Quantities', 'Manage Purchases', 'Log Stock In/Out'],
    'STOCK_MANAGER': ['Manage Product Master', 'Update Stock & Levels', 'Manage Inventory Master', 'View Inventory Reports'],
  };
}

// ───────────────────────────── small types ─────────────────────────────

double _n(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.tryParse(v.toString()) ?? 0);
double _r2(double v) => ((v + 2.220446049250313e-16) * 100).roundToDouble() / 100;
double _r3(double v) => ((v + 2.220446049250313e-16) * 1000).roundToDouble() / 1000;

ApiException _bad(String msg) => ApiException(400, msg);
ApiException _notFound(String what) => ApiException(404, '$what not found');

class _Req {
  final String method;
  final List<String> seg;
  final Map<String, String> q;
  final J body;
  final String? token;
  final String? branchHeader;
  _Req(this.method, this.seg, this.q, this.body, this.token, this.branchHeader);

  /// Trimmed string body field; null when missing or empty.
  String? str(String k) {
    final v = body[k]?.toString().trim();
    return v == null || v.isEmpty ? null : v;
  }

  /// `?from=&to=` history filter.
  (DateTime?, DateTime?) range() => (
        q['from'] == null ? null : DateTime.tryParse(q['from']!),
        q['to'] == null ? null : DateTime.tryParse(q['to']!),
      );
}

class _Ctx {
  final LocalBackend b;
  final _Req r;
  final J user;
  _Ctx(this.b, this.r, this.user);

  String get shopId {
    final s = user['shopId'] as String?;
    if (s == null) throw ApiException(403, 'No shop assigned');
    return s;
  }

  /// Active branch: admins / managers may switch via the header; other staff stay on their own branch.
  String get branchId {
    final role = user['role'];
    final canSwitch = role == 'ADMIN' || role == 'MANAGER' || role == 'SUPER_ADMIN' || user['branchId'] == null;
    final id = canSwitch ? (r.branchHeader ?? user['branchId']) : user['branchId'];
    final shop = shopId;
    if (id != null && b._find('branches', (x) => x['id'] == id && x['shopId'] == shop) != null) return id;
    final mine = b._c('branches').where((x) => x['shopId'] == shop).toList()..sort(LocalBackend._branchOrder);
    if (mine.isEmpty) throw _bad('Shop has no branch configured');
    return mine.first['id'];
  }

  void require(List<String> perms) {
    final mine = LocalBackend._rolePermissions[user['role']] ?? const [];
    if (!perms.any(mine.contains)) throw ApiException(403, 'Permission denied');
  }
}

class _MoveCtx {
  final String shopId, branchId;
  final J? user;
  final String? refType, refId, note;
  _MoveCtx(this.shopId, this.branchId, this.user, {this.refType, this.refId, this.note});
  _MoveCtx withNote(String n) => _MoveCtx(shopId, branchId, user, refType: refType, refId: refId, note: n);
}

class _Rf {
  final String shopId;
  final DateTime from, to;
  final String? branchId, userId, customerId;
  _Rf(this.shopId, this.from, this.to, this.branchId, this.userId, this.customerId);
}

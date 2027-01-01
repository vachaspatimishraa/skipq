import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Production API client — talks directly to the live SkipQ Node.js backend.
/// Zero hardcoded mock data, 8s timeout (#29), Idempotency-Key (#25).
class SkipQApiClient {
  SkipQApiClient({String? baseUrl})
      : baseUrl = baseUrl ?? const String.fromEnvironment('SKIPQ_API_URL', defaultValue: 'http://localhost:4000');

  final String baseUrl;
  static const Duration requestTimeout = Duration(seconds: 8);

  String? token;

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('$baseUrl$path').replace(queryParameters: query);

  Map<String, String> _headers({String? idempotencyKey}) {
    final map = <String, String>{
      'content-type': 'application/json',
      'accept': 'application/json',
    };
    if (token != null && token!.isNotEmpty) map['authorization'] = 'Bearer $token';
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) map['idempotency-key'] = idempotencyKey;
    return map;
  }

  Future<void> saveToken(String key, String? value) async {
    token = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (value == null || value.isEmpty) {
        await prefs.remove(key);
      } else {
        await prefs.setString(key, value);
      }
    } catch (_) {}
  }

  Future<String?> loadToken(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final t = prefs.getString(key);
      token = t;
      return t;
    } catch (_) {
      return null;
    }
  }

  String newIdempotencyKey([String prefix = 'chk']) {
    final r = Random();
    final rand = List.generate(12, (_) => r.nextInt(16).toRadixString(16)).join();
    return '$prefix-${DateTime.now().millisecondsSinceEpoch}-$rand';
  }

  Future<Map<String, dynamic>> _get(String path, {Map<String, String>? query}) async {
    final res = await http.get(_uri(path, query), headers: _headers()).timeout(requestTimeout);
    return _decode(res);
  }

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body, {String? idempotencyKey}) async {
    final res = await http
        .post(_uri(path), headers: _headers(idempotencyKey: idempotencyKey), body: jsonEncode(body))
        .timeout(requestTimeout);
    return _decode(res);
  }

  Future<Map<String, dynamic>> _patch(String path, Map<String, dynamic> body) async {
    final res = await http.patch(_uri(path), headers: _headers(), body: jsonEncode(body)).timeout(requestTimeout);
    return _decode(res);
  }

  Future<Map<String, dynamic>> _delete(String path) async {
    final res = await http.delete(_uri(path), headers: _headers()).timeout(requestTimeout);
    return _decode(res);
  }

  Map<String, dynamic> _decode(http.Response res) {
    final decoded = res.body.isNotEmpty ? jsonDecode(res.body) : <String, dynamic>{};
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return decoded is Map<String, dynamic> ? decoded : {'data': decoded};
    }
    final err = decoded is Map<String, dynamic>
        ? (decoded['error']?.toString() ?? 'Request failed (${res.statusCode})')
        : 'Request failed (${res.statusCode})';
    throw SkipQApiException(res.statusCode, err);
  }

  // ---------- Health & Release Check ----------
  Future<bool> isHealthy() async {
    try {
      final res = await _get('/healthz');
      return res['status'] == 'ok';
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> checkAppRelease({String platform = 'android', String currentVersion = '1.0.0'}) =>
      _get('/v1/app/release', query: {'platform': platform, 'currentVersion': currentVersion});

  // ---------- Auth (Real Argon2id JWT sessions) ----------
  Future<Map<String, dynamic>> me() => _get('/v1/auth/me');

  Future<Map<String, dynamic>> login(String email, String password, {String storageKey = 'skipq_user_jwt'}) async {
    final res = await _post('/v1/auth/login', {'email': email, 'password': password});
    await saveToken(storageKey, res['token']?.toString());
    return res;
  }

  Future<Map<String, dynamic>> requestSignupOtp({
    required String name,
    required String email,
    required String phone,
    required String password,
  }) =>
      _post('/v1/auth/signup/request-otp', {
        'name': name,
        'email': email,
        'phone': phone,
        'password': password,
      });

  Future<Map<String, dynamic>> verifySignupOtp({
    required String email,
    required String code,
  }) async {
    final res = await _post('/v1/auth/signup/verify-otp', {
      'email': email.trim(),
      'code': code.trim(),
    });
    await saveToken('skipq_user_jwt', res['token']?.toString());
    return res;
  }

  Future<Map<String, dynamic>> signup({
    required String name,
    required String email,
    required String phone,
    required String password,
  }) async {
    final res = await _post('/v1/auth/signup', {
      'name': name,
      'email': email,
      'phone': phone,
      'password': password,
    });
    await saveToken('skipq_user_jwt', res['token']?.toString());
    return res;
  }

  Future<Map<String, dynamic>> loginGuard(String storeCode, String localId, String password) async {
    final res = await _post('/v1/auth/guard/login', {
      'storeCode': storeCode,
      'localId': localId,
      'password': password,
    });
    await saveToken('skipq_guard_jwt', res['token']?.toString());
    return res;
  }

  Future<Map<String, dynamic>> resetGuardPassword(String newPassword, {String? currentPassword}) =>
      _post('/v1/auth/guard/reset-password', {
        if (currentPassword != null && currentPassword.isNotEmpty) 'currentPassword': currentPassword,
        'newPassword': newPassword,
      });

  Future<Map<String, dynamic>> requestPasswordReset(String email) =>
      _post('/v1/auth/forgot-password', {'email': email.trim()});

  Future<Map<String, dynamic>> confirmPasswordReset({
    required String email,
    required String code,
    required String newPassword,
  }) =>
      _post('/v1/auth/reset-password', {
        'email': email.trim(),
        'code': code.trim(),
        'newPassword': newPassword,
      });

  // ---------- Customer: Location-Based Malls, Barcode Lookup, Cart Checkout, Live Bill ----------
  Future<Map<String, dynamic>> fetchNearbyStores({String? query, String? category, double? lat, double? lng}) {
    final params = <String, String>{'page': '1', 'limit': '50'};
    if (query != null && query.trim().isNotEmpty) params['q'] = query.trim();
    if (category != null && category != 'All Stores') params['category'] = category;
    if (lat != null) params['lat'] = lat.toString();
    if (lng != null) params['lng'] = lng.toString();
    return _get('/v1/stores/nearby', query: params);
  }

  Future<Map<String, dynamic>> fetchProducts(String storeId, {String? barcode, String? query, bool live = false}) {
    final params = <String, String>{'limit': '50'};
    if (barcode != null && barcode.trim().isNotEmpty) params['barcode'] = barcode.trim();
    if (query != null && query.trim().isNotEmpty) params['q'] = query.trim();
    if (live) params['live'] = 'true';
    return _get('/v1/stores/$storeId/products', query: params);
  }

  Future<Map<String, dynamic>> createPaymentOrder({
    required String storeId,
    required List<Map<String, dynamic>> items,
  }) =>
      _post('/v1/payments/create-order', {'storeId': storeId, 'items': items});

  Future<Map<String, dynamic>> deleteMyAccount() => _delete('/v1/customer/account');

  Future<Map<String, dynamic>> fetchActiveAds({String? category}) =>
      _get('/v1/ads/active', query: category == null ? null : {'category': category});

  Future<Map<String, dynamic>> fetchAdConfig() => _get('/v1/ads/config');

  Future<Map<String, dynamic>> clickAd(String adId) => _post('/v1/ads/$adId/click', {});

  Future<Map<String, dynamic>> fetchNotifications() => _get('/v1/customer/notifications');

  Future<Map<String, dynamic>> checkoutUpi({
    required String storeId,
    required String upiApp,
    required List<Map<String, dynamic>> items,
    String? idempotencyKey,
  }) =>
      _post(
        '/v1/orders/checkout',
        {'storeId': storeId, 'upiApp': upiApp, 'items': items},
        idempotencyKey: idempotencyKey ?? newIdempotencyKey('upi'),
      );

  Future<Map<String, dynamic>> fetchBills({String? query, String? status, int page = 1, int limit = 100}) {
    final params = <String, String>{'page': '$page', 'limit': '$limit'};
    if (query != null && query.trim().isNotEmpty) params['q'] = query.trim();
    if (status != null && status.isNotEmpty && status != 'ALL') params['status'] = status;
    return _get('/v1/bills', query: params);
  }

  Future<Map<String, dynamic>> fetchBillStatus(String orderId) => _get('/v1/customer/bills/$orderId/status');

  Future<Map<String, dynamic>> fetchMyFlags() => _get('/v1/customer/flags');

  Future<Map<String, dynamic>> appealFlag(String flagId, String text) =>
      _post('/v1/customer/flags/$flagId/appeal', {'appealText': text});

  // ---------- Guard ----------
  Future<Map<String, dynamic>> verifyQr(String qrToken) => _post('/v1/guard/verify-qr', {'qrToken': qrToken});

  Future<Map<String, dynamic>> approveBill(String orderId) => _post('/v1/guard/bills/$orderId/approve', {});

  Future<Map<String, dynamic>> flagBill(String orderId, String reason, String note) =>
      _post('/v1/guard/bills/$orderId/flag', {'reason': reason, 'note': note});

  // ---------- Mall Backend ----------
  Future<Map<String, dynamic>> testStoreConnection(String endpoint, String? apiKey, Map<String, String> mapping) =>
      _post('/v1/mall/stores/test-connection', {'endpoint': endpoint, if (apiKey != null && apiKey.isNotEmpty) 'apiKey': apiKey, 'fieldMapping': mapping});

  Future<Map<String, dynamic>> createStore(Map<String, dynamic> payload) => _post('/v1/mall/stores', payload);

  Future<Map<String, dynamic>> upsertProduct(String storeId, Map<String, dynamic> product) =>
      _post('/v1/mall/$storeId/products', product);

  Future<Map<String, dynamic>> fetchMallGuards(String storeId) => _get('/v1/mall/$storeId/guards');

  Future<Map<String, dynamic>> createGuard(String storeId, Map<String, dynamic> payload) =>
      _post('/v1/mall/$storeId/guards', payload);

  Future<Map<String, dynamic>> resetGuardTempPassword(String storeId, String guardId, String tempPassword) =>
      _post('/v1/mall/$storeId/guards/$guardId/reset-password', {'tempPassword': tempPassword});

  Future<Map<String, dynamic>> setGuardActive(String storeId, String guardId, bool isActive) =>
      _patch('/v1/mall/$storeId/guards/$guardId/status', {'isActive': isActive});

  Future<Map<String, dynamic>> fetchMallLogs(String storeId) => _get('/v1/mall/$storeId/logs', query: {'limit': '50'});

  Future<Map<String, dynamic>> fetchMallFlags() => _get('/v1/mall/flags', query: {'limit': '50'});

  Future<Map<String, dynamic>> resolveFlag(String flagId, String decision) =>
      _post('/v1/mall/flags/$flagId/resolve', {'decision': decision});

  // ---------- Super-Admin ----------
  Future<Map<String, dynamic>> fetchAdminOverview() => _get('/v1/admin/overview');

  Future<Map<String, dynamic>> fetchAdminStores() => _get('/v1/admin/stores');

  Future<Map<String, dynamic>> setStoreActive(String storeId, bool isActive) =>
      _patch('/v1/admin/stores/$storeId/status', {'isActive': isActive});

  Future<Map<String, dynamic>> fetchAdminCustomers({String? query}) =>
      _get('/v1/admin/customers', query: query == null || query.isEmpty ? null : {'q': query});

  Future<Map<String, dynamic>> setCustomerBanned(String userId, bool isBanned) =>
      _patch('/v1/admin/customers/$userId/status', {'isBanned': isBanned});

  Future<Map<String, dynamic>> fetchAdminAds() => _get('/v1/admin/ads');

  Future<Map<String, dynamic>> createAd(Map<String, dynamic> payload) => _post('/v1/admin/ads', payload);

  Future<Map<String, dynamic>> setAdActive(String adId, bool isActive) =>
      _patch('/v1/admin/ads/$adId/status', {'isActive': isActive});

  Future<Map<String, dynamic>> updateAdConfig(Map<String, dynamic> payload) =>
      _patch('/v1/admin/ads/config', payload);

  Future<Map<String, dynamic>> broadcastNotification({
    required String targetUserId,
    required String title,
    required String message,
  }) =>
      _post('/v1/admin/notifications/broadcast', {
        'targetUserId': targetUserId,
        'title': title,
        'message': message,
      });

  Future<Map<String, dynamic>> fetchAdminNotifications() => _get('/v1/admin/notifications');

  Future<Map<String, dynamic>> publishRelease(Map<String, dynamic> payload) => _post('/v1/admin/releases', payload);
}

class SkipQApiException implements Exception {
  const SkipQApiException(this.statusCode, this.message);
  final int statusCode;
  final String message;

  @override
  String toString() => message;
}

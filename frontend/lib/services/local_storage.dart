import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';

/// Persists shopper cart & selected store locally for weak mall signal resilience.
class LocalCacheStorage {
  static const String _cartKey = 'skipq_cart_v1';
  static const String _storeKey = 'skipq_active_store_v1';

  Future<void> saveCart(List<CartLine> cart) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = cart.map((c) => {'storeId': c.storeId, 'barcode': c.barcode, 'qty': c.qty}).toList();
      await prefs.setString(_cartKey, jsonEncode(raw));
    } catch (_) {
      // Safe no-op in restricted test environments
    }
  }

  Future<List<CartLine>> loadCart() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cartKey);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw) as List;
      return decoded
          .map((e) => CartLine(
                storeId: e['storeId']?.toString() ?? 'store-dm',
                barcode: e['barcode']?.toString() ?? '',
                qty: (e['qty'] as num?)?.toInt() ?? 1,
              ))
          .where((c) => c.barcode.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveActiveStore(String storeId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storeKey, storeId);
    } catch (_) {}
  }

  Future<String?> loadActiveStore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_storeKey);
    } catch (_) {
      return null;
    }
  }
}

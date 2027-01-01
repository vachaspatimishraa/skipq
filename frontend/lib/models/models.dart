class GuardAccount {
  GuardAccount({
    required this.localId,
    required this.displayId,
    required this.fullName,
    required this.gate,
    required this.shift,
    required this.password,
    this.mustResetPassword = false,
    this.isActive = true,
    this.checksToday = 0,
  });

  final String localId;
  final String displayId;
  final String fullName;
  final String gate;
  final String shift;
  String password;
  bool mustResetPassword;
  bool isActive;
  int checksToday;
}

class StoreInfo {
  StoreInfo({
    required this.id,
    required this.code,
    required this.name,
    required this.branch,
    required this.category,
    required this.adapterMode,
    required this.endpoint,
    required this.distanceKm,
    required this.latencyMs,
    required this.guards,
    this.isActive = true,
  });

  final String id;
  final String code;
  final String name;
  final String branch;
  final String category;
  final String adapterMode;
  final String endpoint;
  final double distanceKm;
  final int latencyMs;
  final List<GuardAccount> guards;
  bool isActive;
}

class ProductItem {
  ProductItem({
    required this.barcode,
    required this.name,
    required this.category,
    required this.price,
    required this.mrp,
    required this.gstPct,
    required this.stock,
    this.isWeighted = false,
  });

  final String barcode;
  final String name;
  final String category;
  final int price;
  final int mrp;
  final double gstPct;
  int stock;
  final bool isWeighted;
}

class CartLine {
  CartLine({required this.storeId, required this.barcode, this.qty = 1});

  final String storeId;
  final String barcode;
  int qty;
}

class OrderItem {
  const OrderItem({
    required this.barcode,
    required this.name,
    required this.qty,
    required this.price,
    required this.gstPct,
  });

  final String barcode;
  final String name;
  final int qty;
  final int price;
  final double gstPct;
}

class OrderBill {
  OrderBill({
    required this.id,
    required this.billNumber,
    required this.storeId,
    required this.storeName,
    required this.userId,
    required this.userName,
    required this.items,
    required this.total,
    required this.savings,
    required this.upiApp,
    required this.createdAt,
    this.status = 'PAID',
    this.approvedBy,
  });

  final String id;
  final String billNumber;
  final String storeId;
  final String storeName;
  final String userId;
  final String userName;
  final List<OrderItem> items;
  final int total;
  final int savings;
  final String upiApp;
  final String createdAt;
  String status;
  String? approvedBy;
}

class TrustFlag {
  TrustFlag({
    required this.id,
    required this.userId,
    required this.userName,
    required this.storeId,
    required this.storeName,
    required this.billNumber,
    required this.guardDisplayId,
    required this.reason,
    required this.note,
    this.status = 'ACTIVE',
    this.appealText,
  });

  final String id;
  final String userId;
  final String userName;
  final String storeId;
  final String storeName;
  final String billNumber;
  final String guardDisplayId;
  final String reason;
  final String note;
  String status;
  String? appealText;
}

class AdCampaign {
  AdCampaign({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.ctaLabel,
    this.isActive = true,
    this.impressions = 0,
    this.clicks = 0,
    this.cpmRate = 150,
  });

  final String id;
  final String title;
  final String subtitle;
  final String ctaLabel;
  bool isActive;
  int impressions;
  int clicks;
  final int cpmRate;
}

class AppRelease {
  AppRelease({
    required this.latestVersion,
    required this.minVersion,
    required this.forceUpdate,
    required this.releaseNotes,
    required this.playStoreUrl,
    required this.apkDirectUrl,
  });

  String latestVersion;
  String minVersion;
  bool forceUpdate;
  String releaseNotes;
  String playStoreUrl;
  String apkDirectUrl;
}

class SyncLogEntry {
  const SyncLogEntry({
    required this.time,
    required this.storeName,
    required this.event,
    required this.detail,
    required this.status,
  });

  final String time;
  final String storeName;
  final String event;
  final String detail;
  final String status;
}

class CustomerAccount {
  CustomerAccount({
    required this.id,
    required this.name,
    required this.maskedPhone,
    required this.email,
    this.isBanned = false,
  });

  final String id;
  final String name;
  final String maskedPhone;
  final String email;
  bool isBanned;
}

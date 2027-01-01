import 'dart:async';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import '../models/models.dart';
import '../services/api_client.dart';
import '../theme/skipq_theme.dart';
import '../widgets/forgot_password_dialog.dart';
import '../widgets/qr_matrix.dart';
import '../widgets/scanner_sheet.dart';
import '../widgets/skeleton.dart';
import '../widgets/skipq_logo.dart';
import '../widgets/update_dialog.dart';

/// REAL Customer App (No prototype tab bar, no hardcoded mock state).
/// Flow: Splash -> Login/Signup -> Enable Location -> Select Mall -> Scan -> Cart -> UPI -> Live E-Bill QR (auto-polls Guard approval!).
class CustomerAppRoot extends StatefulWidget {
  const CustomerAppRoot({super.key, SkipQApiClient? api}) : _injectedApi = api;
  final SkipQApiClient? _injectedApi;

  @override
  State<CustomerAppRoot> createState() => _CustomerAppRootState();
}

enum _Stage { splash, auth, home }

class _CustomerAppRootState extends State<CustomerAppRoot> {
  static const String _appVersion = '1.2.0';
  late final SkipQApiClient _api = widget._injectedApi ?? SkipQApiClient();

  _Stage _stage = _Stage.splash;
  int _navIndex = 0; // 0: Home, 1: Scan, 2: Cart, 3: Bills, 4: Profile
  bool _isSignup = false;
  bool _signupOtpSent = false;
  bool _showPassword = false;
  String? _signupDevCode;
  String? _signupInfo;
  bool _busy = false;
  String? _authError;

  // Session user (loaded from backend /v1/auth/me)
  Map<String, dynamic>? _user;
  Map<String, dynamic>? _trust;

  // Location & live nearby malls from backend
  bool _locationEnabled = false;
  double? _lat;
  double? _lng;
  String _category = 'All Stores';
  String _searchQuery = '';
  bool _loadingStores = false;
  List<Map<String, dynamic>> _stores = [];
  List<Map<String, dynamic>> _ads = [];
  Map<String, dynamic>? _adConfig;
  List<Map<String, dynamic>> _notifications = [];
  Map<String, dynamic>? _selectedStore;

  // Live products & cart (prices always fetched from backend!)
  List<Map<String, dynamic>> _storeProducts = [];
  final List<Map<String, dynamic>> _cart = []; // {barcode, name, price, mrp, gstPct, qty}

  // Live bills & rotating QR polling
  List<Map<String, dynamic>> _bills = [];
  int _billsTotalSpend = 0;
  String _billQuery = '';
  String _billStatus = 'ALL';
  Map<String, dynamic>? _activeBill;
  String? _activeQrToken;
  int _qrSecondsLeft = 30;
  List<Map<String, dynamic>> _myFlags = [];
  Timer? _pollTimer;
  Timer? _qrTickTimer;

  // Controllers
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _pwCtrl = TextEditingController();
  final _otpCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();
  final _billSearchCtrl = TextEditingController();
  final _barcodeCtrl = TextEditingController();
  final _debouncer = Debouncer(delay: const Duration(milliseconds: 300));

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _qrTickTimer?.cancel();
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _pwCtrl.dispose();
    _otpCtrl.dispose();
    _searchCtrl.dispose();
    _billSearchCtrl.dispose();
    _barcodeCtrl.dispose();
    _debouncer.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    await Future<void>.delayed(const Duration(milliseconds: 700));
    final savedToken = await _api.loadToken('skipq_user_jwt');
    _checkRemoteUpdate();
    if (savedToken != null && savedToken.isNotEmpty) {
      try {
        final me = await _api.me();
        if (me['role'] == 'CUSTOMER' && me['user'] is Map<String, dynamic>) {
          _user = me['user'] as Map<String, dynamic>;
          _trust = _user?['trust'] as Map<String, dynamic>?;
          if (mounted) setState(() => _stage = _Stage.home);
          await _loadHomeData();
          return;
        }
      } catch (_) {
        await _api.saveToken('skipq_user_jwt', null);
      }
    }
    if (mounted) setState(() => _stage = _Stage.auth);
  }

  Future<void> _checkRemoteUpdate() async {
    try {
      final res = await _api.checkAppRelease(platform: 'android', currentVersion: _appVersion);
      if (res['updateAvailable'] == true && res['release'] is Map<String, dynamic> && mounted) {
        final r = res['release'] as Map<String, dynamic>;
        final release = AppRelease(
          latestVersion: r['latestVer']?.toString() ?? '1.3.0',
          minVersion: r['minVer']?.toString() ?? '1.0.0',
          forceUpdate: res['forceUpdate'] == true,
          releaseNotes: r['releaseNotes']?.toString() ?? 'Bug fixes and improvements.',
          playStoreUrl: r['playStoreUrl']?.toString() ?? 'https://skipq.com',
          apkDirectUrl: r['apkDirectUrl']?.toString() ?? 'https://skipq.com/download',
        );
        if (mounted) {
          unawaited(showSkipQUpdateDialog(
            context,
            release: release,
            onDismiss: () {},
            onAction: (msg) => _toast(msg),
          ));
        }
      }
    } catch (_) {}
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: error ? SkipQColors.error : SkipQColors.primary,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _submitAuth() async {
    setState(() {
      _busy = true;
      _authError = null;
      _signupInfo = null;
    });
    try {
      if (_isSignup && !_signupOtpSent) {
        // Step 1: Send 6-digit email verification OTP via Brevo before creating account
        final otpRes = await _api.requestSignupOtp(
          name: _nameCtrl.text.trim(),
          email: _emailCtrl.text.trim(),
          phone: _phoneCtrl.text.trim(),
          password: _pwCtrl.text,
        );
        if (!mounted) return;
        setState(() {
          _signupOtpSent = true;
          _signupDevCode = otpRes['devCode']?.toString();
          _signupInfo = otpRes['message']?.toString() ?? 'Verification code sent to your email.';
        });
        _toast(_signupInfo!);
        return;
      }

      final Map<String, dynamic> res;
      if (_isSignup && _signupOtpSent) {
        // Step 2: Verify OTP & create account in Neon PostgreSQL
        final code = _otpCtrl.text.trim();
        if (code.length != 6) {
          setState(() => _authError = 'Enter the 6-digit verification code sent to your email.');
          return;
        }
        res = await _api.verifySignupOtp(email: _emailCtrl.text.trim(), code: code);
      } else {
        res = await _api.login(_emailCtrl.text.trim(), _pwCtrl.text);
      }
      _user = res['user'] as Map<String, dynamic>?;
      _otpCtrl.clear();
      _signupOtpSent = false;
      _signupDevCode = null;
      _signupInfo = null;
      if (!mounted) return;
      setState(() {
        _stage = _Stage.home;
        _navIndex = 0;
        _bills = [];
        _billsTotalSpend = 0;
        _activeBill = null;
        _activeQrToken = null;
        _myFlags = [];
        _trust = null;
        _notifications = [];
        _cart.clear();
        _selectedStore = null;
        _storeProducts = [];
        _locationEnabled = false;
      });
      await _loadHomeData();
    } catch (e) {
      setState(() => _authError = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadHomeData() async {
    await Future.wait([
      _fetchStores(),
      _fetchAds(),
      _fetchAdConfig(),
      _fetchNotifications(),
      _fetchBills(),
      _fetchMyFlags(),
    ]);
  }

  Future<void> _enableLocationAndFetch() async {
    double lat = 28.5700;
    double lng = 77.3210;
    bool usedDeviceGps = false;
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (serviceEnabled) {
        var permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission();
        }
        if (permission == LocationPermission.always || permission == LocationPermission.whileInUse) {
          final pos = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.medium,
              timeLimit: Duration(seconds: 6),
            ),
          );
          lat = pos.latitude;
          lng = pos.longitude;
          usedDeviceGps = true;
        }
      }
    } catch (_) {
      // Desktop/unsupported browser falls back to pilot coordinates cleanly
    }
    setState(() {
      _locationEnabled = true;
      _lat = lat;
      _lng = lng;
    });
    await _fetchStores();
    _toast(
      usedDeviceGps
          ? 'GPS enabled — showing nearest SkipQ malls'
          : 'Using default pilot location (grant GPS permission for live distance)',
    );
  }

  Future<void> _fetchStores() async {
    if (!_locationEnabled && _stores.isEmpty) return;
    setState(() => _loadingStores = true);
    try {
      final res = await _api.fetchNearbyStores(
        query: _searchQuery.isEmpty ? null : _searchQuery,
        category: _category == 'All Stores' ? null : _category,
        lat: _lat,
        lng: _lng,
      );
      if (!mounted) return;
      setState(() => _stores = ((res['items'] as List?) ?? []).cast<Map<String, dynamic>>());
    } catch (e) {
      _toast('Could not load malls: $e', error: true);
    } finally {
      if (mounted) setState(() => _loadingStores = false);
    }
  }

  Future<void> _fetchAds() async {
    try {
      final res = await _api.fetchActiveAds();
      if (mounted) setState(() => _ads = ((res['ads'] as List?) ?? []).cast<Map<String, dynamic>>());
    } catch (_) {}
  }

  Future<void> _fetchAdConfig() async {
    try {
      final res = await _api.fetchAdConfig();
      if (mounted && res['config'] is Map<String, dynamic>) {
        setState(() => _adConfig = res['config'] as Map<String, dynamic>);
      }
    } catch (_) {}
  }

  Future<void> _fetchNotifications() async {
    try {
      final res = await _api.fetchNotifications();
      if (mounted) {
        setState(() => _notifications = ((res['items'] as List?) ?? []).cast<Map<String, dynamic>>());
      }
    } catch (_) {}
  }

  void _openNotificationsSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Offers & Messages', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              if (_notifications.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: Text('No personalized messages yet.', style: TextStyle(color: SkipQColors.textSecondary)),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _notifications.length,
                    separatorBuilder: (context, index) => const Divider(height: 12),
                    itemBuilder: (context, i) {
                      final n = _notifications[i];
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const CircleAvatar(
                          backgroundColor: SkipQColors.secondaryContainer,
                          child: Icon(Icons.notifications_active_rounded, color: SkipQColors.primary, size: 20),
                        ),
                        title: Text(n['title']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                        subtitle: Text(n['message']?.toString() ?? '', style: const TextStyle(fontSize: 12)),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _fetchBills() async {
    try {
      final res = await _api.fetchBills(query: _billQuery, status: _billStatus);
      final list = ((res['items'] as List?) ?? []).cast<Map<String, dynamic>>();
      if (!mounted) return;
      setState(() {
        _bills = list;
        _billsTotalSpend = (res['totalRevenue'] as num?)?.toInt() ?? 0;
        if (_activeBill == null && list.isNotEmpty) _activeBill = list.first;
      });
    } catch (_) {}
  }

  String _fmtDate(dynamic iso) {
    final dt = DateTime.tryParse(iso?.toString() ?? '')?.toLocal();
    if (dt == null) return '';
    String p(int v) => v.toString().padLeft(2, '0');
    return '${p(dt.day)}/${p(dt.month)}/${dt.year} ${p(dt.hour)}:${p(dt.minute)}';
  }

  Future<void> _fetchMyFlags() async {
    try {
      final res = await _api.fetchMyFlags();
      if (!mounted) return;
      setState(() {
        _myFlags = ((res['items'] as List?) ?? []).cast<Map<String, dynamic>>();
        _trust = res['trust'] as Map<String, dynamic>?;
      });
    } catch (_) {}
  }

  Future<void> _selectMallAndOpenScanner(Map<String, dynamic> store) async {
    setState(() {
      _selectedStore = store;
      _cart.clear();
      _navIndex = 1; // Opens Barcode Scanner immediately as requested!
    });
    try {
      final res = await _api.fetchProducts(store['id'].toString(), live: true);
      if (mounted) {
        setState(() => _storeProducts = ((res['items'] as List?) ?? []).cast<Map<String, dynamic>>());
      }
    } catch (e) {
      _toast('Could not load inventory: $e', error: true);
    }
  }

  Future<void> _lookupAndAddBarcode(String rawCode) async {
    final store = _selectedStore;
    if (store == null) {
      _toast('Select a mall from Home first.', error: true);
      setState(() => _navIndex = 0);
      return;
    }
    final code = rawCode.trim();
    if (code.isEmpty) return;
    try {
      final res = await _api.fetchProducts(store['id'].toString(), barcode: code);
      final items = ((res['items'] as List?) ?? []).cast<Map<String, dynamic>>();
      if (items.isEmpty) {
        _toast('Product barcode "$code" not found in ${store['name']}', error: true);
        return;
      }
      final p = items.first;
      setState(() {
        final idx = _cart.indexWhere((c) => c['barcode'] == p['barcode']);
        if (idx >= 0) {
          _cart[idx]['qty'] = (_cart[idx]['qty'] as int) + 1;
        } else {
          _cart.add({
            'barcode': p['barcode'],
            'name': p['name'],
            'price': p['price'],
            'mrp': p['mrp'],
            'gstPct': p['gstPct'],
            'qty': 1,
          });
        }
      });
      _toast('Added ${p['name']} (₹${p['price']})');
    } catch (e) {
      _toast('Scan failed: $e', error: true);
    }
  }

  void _startBillPolling(String orderId) {
    _pollTimer?.cancel();
    _qrTickTimer?.cancel();
    _refreshBillStatus(orderId);
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) => _refreshBillStatus(orderId));
    _qrTickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _qrSecondsLeft = _qrSecondsLeft <= 1 ? 30 : _qrSecondsLeft - 1;
      });
    });
  }

  Future<void> _refreshBillStatus(String orderId) async {
    try {
      final res = await _api.fetchBillStatus(orderId);
      final ord = res['order'] as Map<String, dynamic>?;
      if (!mounted || ord == null) return;
      setState(() {
        _activeBill = ord;
        _activeQrToken = res['qrToken']?.toString();
        _qrSecondsLeft = (res['qrExpiresInSec'] as num?)?.toInt() ?? 30;
        _trust = res['trust'] as Map<String, dynamic>?;
      });
      if (ord['status'] == 'EXIT_APPROVED') {
        _pollTimer?.cancel();
      }
    } catch (_) {}
  }

  Future<void> _checkoutUpi(String app) async {
    final store = _selectedStore;
    if (store == null || _cart.isEmpty) return;
    setState(() => _busy = true);
    try {
      final payOrder = await _api.createPaymentOrder(
        storeId: store['id'].toString(),
        items: _cart.map((c) => {'barcode': c['barcode'], 'qty': c['qty']}).toList(),
      );
      if (payOrder['mode'] == 'RAZORPAY') {
        _toast('Live Razorpay payment order created (${payOrder['orderId']}). Connect Razorpay Checkout SDK for live bank charge.');
        return;
      }
      final res = await _api.checkoutUpi(
        storeId: store['id'].toString(),
        upiApp: app,
        items: _cart.map((c) => {'barcode': c['barcode'], 'qty': c['qty']}).toList(),
      );
      final order = res['order'] as Map<String, dynamic>;
      final isDemo = res['paymentMode'] == 'DEMO';
      setState(() {
        _cart.clear();
        _activeBill = order;
        _activeQrToken = res['qrToken']?.toString();
        _qrSecondsLeft = (res['qrExpiresInSec'] as num?)?.toInt() ?? 30;
        _bills.insert(0, order);
        _navIndex = 3; // Jump straight to E-Bill with QR at top!
      });
      _startBillPolling(order['id'].toString());
      _toast(
        isDemo
            ? 'Demo bill created via $app (no real money charged). Show QR to guard.'
            : 'Payment done via $app! Show this QR to the exit guard.',
      );
    } catch (e) {
      _toast('Payment failed: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    _pollTimer?.cancel();
    _qrTickTimer?.cancel();
    await _api.saveToken('skipq_user_jwt', null);
    setState(() {
      _user = null;
      _trust = null;
      _cart.clear();
      _selectedStore = null;
      _storeProducts = [];
      _stores = [];
      _ads = [];
      _notifications = [];
      _myFlags = [];
      _bills = [];
      _billsTotalSpend = 0;
      _activeBill = null;
      _activeQrToken = null;
      _locationEnabled = false;
      _lat = null;
      _lng = null;
      _signupOtpSent = false;
      _signupDevCode = null;
      _signupInfo = null;
      _authError = null;
      _otpCtrl.clear();
      _stage = _Stage.auth;
    });
  }

  // ---------- BUILD ----------
  @override
  Widget build(BuildContext context) {
    return switch (_stage) {
      _Stage.splash => _buildSplash(),
      _Stage.auth => _buildAuth(),
      _Stage.home => _buildMainApp(),
    };
  }

  Widget _buildSplash() {
    return Scaffold(
      backgroundColor: SkipQColors.primaryContainer,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SkipQLogo(size: 88),
            const SizedBox(height: 18),
            const Text('SkipQ', style: TextStyle(fontSize: 34, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: -0.5)),
            const SizedBox(height: 4),
            const Text('FRICTIONLESS CHECKOUT', style: TextStyle(fontSize: 12, letterSpacing: 2.2, color: SkipQColors.onPrimaryContainer)),
            const SizedBox(height: 36),
            const SizedBox(width: 48, child: LinearProgressIndicator(color: Colors.white, backgroundColor: Colors.white24)),
          ],
        ),
      ),
    );
  }

  Widget _buildAuth() {
    return Scaffold(
      backgroundColor: SkipQColors.backgroundWarm,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                children: [
                  const SkipQLogo(size: 64),
                  const SizedBox(height: 14),
                  const Text('Welcome to SkipQ', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  const Text('Fastest way to shop and checkout.', style: TextStyle(fontSize: 14, color: SkipQColors.onSurfaceVariant)),
                  const SizedBox(height: 22),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: Colors.white,
                        side: const BorderSide(color: SkipQColors.borderSubtle),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.g_mobiledata_rounded, color: SkipQColors.primary, size: 28),
                      label: const Text('Continue with Google', style: TextStyle(color: SkipQColors.onSurfaceVariant, fontWeight: FontWeight.w600)),
                      onPressed: () {
                        // Connects to Google OAuth client ID in production; prompts email signup/login locally
                        _toast('Google Sign-In connects via OAuth client ID in production build. Use email below for local testing.');
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Row(
                    children: [
                      Expanded(child: Divider(color: SkipQColors.borderSubtle)),
                      Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: Text('OR', style: TextStyle(fontSize: 12, color: SkipQColors.textSecondary))),
                      Expanded(child: Divider(color: SkipQColors.borderSubtle)),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Card(
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: () => setState(() {
                                  _isSignup = false;
                                  _signupOtpSent = false;
                                  _signupDevCode = null;
                                  _signupInfo = null;
                                  _authError = null;
                                }),
                                child: Container(
                                  height: 50,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    border: Border(bottom: BorderSide(color: !_isSignup ? SkipQColors.primary : SkipQColors.borderSubtle, width: !_isSignup ? 2 : 1)),
                                  ),
                                  child: Text('Sign in', style: TextStyle(fontWeight: FontWeight.w600, color: !_isSignup ? SkipQColors.primary : SkipQColors.textSecondary)),
                                ),
                              ),
                            ),
                            Expanded(
                              child: InkWell(
                                onTap: () => setState(() { _isSignup = true; _authError = null; }),
                                child: Container(
                                  height: 50,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    border: Border(bottom: BorderSide(color: _isSignup ? SkipQColors.primary : SkipQColors.borderSubtle, width: _isSignup ? 2 : 1)),
                                  ),
                                  child: Text('Create account', style: TextStyle(fontWeight: FontWeight.w600, color: _isSignup ? SkipQColors.primary : SkipQColors.textSecondary)),
                                ),
                              ),
                            ),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            children: [
                              if (_isSignup && _signupOtpSent) ...[
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: SkipQColors.secondaryContainer,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    _signupInfo ?? 'Enter the 6-digit OTP sent to ${_emailCtrl.text.trim()}.',
                                    style: const TextStyle(fontSize: 12, color: SkipQColors.primary, fontWeight: FontWeight.w600),
                                  ),
                                ),
                                if (_signupDevCode != null) ...[
                                  const SizedBox(height: 8),
                                  Text('Local dev test OTP: $_signupDevCode', style: const TextStyle(fontSize: 11, color: SkipQColors.primary, fontWeight: FontWeight.w700)),
                                ],
                                const SizedBox(height: 14),
                                TextField(
                                  controller: _otpCtrl,
                                  keyboardType: TextInputType.number,
                                  maxLength: 6,
                                  decoration: const InputDecoration(labelText: '6-digit email OTP', counterText: ''),
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    TextButton(
                                      onPressed: _busy
                                          ? null
                                          : () => setState(() {
                                                _signupOtpSent = false;
                                                _otpCtrl.clear();
                                                _authError = null;
                                              }),
                                      child: const Text('Change email', style: TextStyle(fontSize: 12)),
                                    ),
                                    TextButton(
                                      onPressed: _busy
                                          ? null
                                          : () async {
                                              setState(() => _signupOtpSent = false);
                                              await _submitAuth();
                                            },
                                      child: const Text('Resend OTP', style: TextStyle(fontSize: 12)),
                                    ),
                                  ],
                                ),
                              ] else ...[
                                if (_isSignup) ...[
                                  TextField(controller: _nameCtrl, decoration: const InputDecoration(labelText: 'Full name')),
                                  const SizedBox(height: 12),
                                  TextField(controller: _phoneCtrl, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Phone number (optional)')),
                                  const SizedBox(height: 12),
                                ],
                                TextField(controller: _emailCtrl, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Email address')),
                                const SizedBox(height: 12),
                                TextField(
                                  controller: _pwCtrl,
                                  obscureText: !_showPassword,
                                  decoration: InputDecoration(
                                    labelText: 'Password',
                                    suffixIcon: IconButton(
                                      tooltip: _showPassword ? 'Hide password' : 'Show password',
                                      icon: Icon(_showPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 20),
                                      onPressed: () => setState(() => _showPassword = !_showPassword),
                                    ),
                                  ),
                                ),
                                if (!_isSignup)
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton(
                                      onPressed: () => showSkipQForgotPasswordDialog(
                                        context,
                                        api: _api,
                                        initialEmail: _emailCtrl.text.trim(),
                                        onSuccess: (msg) => _toast(msg),
                                      ),
                                      child: const Text('Forgot password?', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                    ),
                                  ),
                              ],
                              if (_authError != null) ...[
                                const SizedBox(height: 10),
                                Text(_authError!, style: const TextStyle(color: SkipQColors.error, fontSize: 12, fontWeight: FontWeight.w600)),
                              ],
                              const SizedBox(height: 18),
                              SizedBox(
                                width: double.infinity,
                                height: 50,
                                child: ElevatedButton(
                                  onPressed: _busy ? null : _submitAuth,
                                  child: _busy
                                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                                      : Text(
                                          !_isSignup
                                              ? 'Sign in'
                                              : _signupOtpSent
                                                  ? 'Verify & Create Account'
                                                  : 'Send Verification OTP',
                                          style: const TextStyle(fontWeight: FontWeight.w600),
                                        ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMainApp() {
    final cartCount = _cart.fold<int>(0, (s, c) => s + (c['qty'] as int));
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            if (_selectedStore == null) ...[
              const SkipQLogo(size: 28),
              const SizedBox(width: 8),
            ] else ...[
              const Icon(Icons.location_on_rounded, size: 20, color: SkipQColors.primary),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: Text(
                _selectedStore?['name']?.toString() ?? 'SkipQ',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: SkipQColors.primary),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Notifications',
            onPressed: _openNotificationsSheet,
            icon: Badge(
              isLabelVisible: _notifications.isNotEmpty,
              label: Text('${_notifications.length}'),
              child: const Icon(Icons.notifications_outlined, color: SkipQColors.onSurfaceVariant),
            ),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loadHomeData,
            icon: const Icon(Icons.refresh_rounded, color: SkipQColors.onSurfaceVariant),
          ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: SkipQColors.borderSubtle),
        ),
      ),
      body: switch (_navIndex) {
        0 => _buildHomeTab(),
        1 => _buildScanTab(),
        2 => _buildCartTab(),
        3 => _buildBillsTab(),
        _ => _buildProfileTab(),
      },
      bottomNavigationBar: NavigationBar(
        backgroundColor: Colors.white,
        selectedIndex: _navIndex,
        indicatorColor: SkipQColors.secondaryContainer,
        onDestinationSelected: (i) {
          setState(() => _navIndex = i);
          if (i == 3 && _activeBill != null) {
            _startBillPolling(_activeBill!['id'].toString());
          }
          if (i == 4) _fetchMyFlags();
        },
        destinations: [
          const NavigationDestination(icon: Icon(Icons.storefront_outlined), selectedIcon: Icon(Icons.storefront_rounded, color: SkipQColors.primary), label: 'Home'),
          const NavigationDestination(icon: Icon(Icons.qr_code_scanner_rounded), selectedIcon: Icon(Icons.qr_code_scanner_rounded, color: SkipQColors.primary), label: 'Scan'),
          NavigationDestination(
            icon: Badge(isLabelVisible: cartCount > 0, label: Text('$cartCount'), child: const Icon(Icons.shopping_bag_outlined)),
            selectedIcon: Badge(isLabelVisible: cartCount > 0, label: Text('$cartCount'), child: const Icon(Icons.shopping_bag_rounded, color: SkipQColors.primary)),
            label: 'Cart',
          ),
          const NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long_rounded, color: SkipQColors.primary), label: 'E-Bills'),
          const NavigationDestination(icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded, color: SkipQColors.primary), label: 'Profile'),
        ],
      ),
    );
  }

  Widget _buildHomeTab() {
    final adsEnabled = _adConfig?['isEnabled'] != false;
    final adProvider = _adConfig?['provider']?.toString() ?? 'HYBRID';
    final ad = adsEnabled && adProvider != 'ADMOB' ? _ads.firstOrNull : null;
    final showAdMobSlot = adsEnabled && (adProvider == 'ADMOB' || adProvider == 'HYBRID') && ad == null;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (ad != null) ...[
          InkWell(
            onTap: () {
              _api.clickAd(ad['id'].toString());
              _toast('Sponsored offer: ${ad['title']}');
            },
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: SkipQColors.primaryContainer, borderRadius: BorderRadius.circular(14)),
              child: Row(
                children: [
                  const Icon(Icons.campaign_rounded, color: SkipQColors.onPrimaryContainer, size: 26),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(ad['title']?.toString() ?? '', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
                        Text(ad['subtitle']?.toString() ?? '', style: const TextStyle(color: SkipQColors.onPrimaryContainer, fontSize: 11)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
        ] else if (showAdMobSlot) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: SkipQColors.borderSubtle),
            ),
            child: Row(
              children: [
                const Icon(Icons.ads_click_rounded, size: 18, color: SkipQColors.textSecondary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Ad slot active (${_adConfig?['admobBannerUnitId'] ?? 'AdMob'})',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: SkipQColors.textSecondary),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        if (!_locationEnabled)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                children: [
                  Container(
                    width: 68,
                    height: 68,
                    decoration: const BoxDecoration(color: SkipQColors.secondaryContainer, shape: BoxShape.circle),
                    child: const Icon(Icons.my_location_rounded, color: SkipQColors.primary, size: 32),
                  ),
                  const SizedBox(height: 12),
                  const Text('Turn on location to find nearby malls', textAlign: TextAlign.center, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  const Text('Select your mall to start scanning barcodes and skip the checkout line.', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: SkipQColors.textSecondary)),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.location_on_rounded),
                      label: const Text('Enable Location & Find Malls'),
                      onPressed: _enableLocationAndFetch,
                    ),
                  ),
                ],
              ),
            ),
          )
        else ...[
          TextField(
            controller: _searchCtrl,
            onChanged: (v) {
              _searchQuery = v.trim();
              _debouncer.run(_fetchStores);
            },
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search_rounded, color: SkipQColors.textSecondary),
              hintText: 'Search nearby malls...',
            ),
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: ['All Stores', 'Grocery', 'Fashion', 'Electronics', 'Pharmacy'].map((cat) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(cat),
                    selected: _category == cat,
                    onSelected: (_) {
                      setState(() => _category = cat);
                      _fetchStores();
                    },
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Nearby Malls', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              Text('${_stores.length} found', style: const TextStyle(fontSize: 12, color: SkipQColors.primary, fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 10),
          if (_loadingStores) ...const [SkipQSkeletonCard(), SkipQSkeletonCard()]
          else if (_stores.isEmpty)
            SkipQEmptyState(
              icon: Icons.storefront_outlined,
              title: 'No malls found',
              subtitle: 'Try another category or search term.',
              ctaLabel: 'Show All',
              onCta: () {
                _searchCtrl.clear();
                _searchQuery = '';
                setState(() => _category = 'All Stores');
                _fetchStores();
              },
            )
          else
            ..._stores.map((st) => Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    leading: CircleAvatar(
                      backgroundColor: SkipQColors.secondaryContainer,
                      child: Text(st['code']?.toString() ?? 'SQ', style: const TextStyle(color: SkipQColors.primary, fontWeight: FontWeight.w800, fontSize: 12)),
                    ),
                    title: Text(st['name']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                    subtitle: Text('${st['branch']} • ${st['distanceKm']} km • ${st['category']}', style: const TextStyle(fontSize: 12)),
                    trailing: const Icon(Icons.qr_code_scanner_rounded, color: SkipQColors.primary),
                    onTap: () => _selectMallAndOpenScanner(st),
                  ),
                )),
        ],
      ],
    );
  }

  Widget _buildScanTab() {
    if (_selectedStore == null) {
      return SkipQEmptyState(
        icon: Icons.location_on_outlined,
        title: 'Select a mall first',
        subtitle: 'Turn on location on Home and pick the mall you are shopping inside.',
        ctaLabel: 'Choose Mall',
        onCta: () => setState(() => _navIndex = 0),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              children: [
                Text('Shopping at ${_selectedStore!['name']}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.camera_alt_rounded),
                    label: const Text('Open Barcode Camera'),
                    onPressed: () async {
                      final code = await openSkipQCameraScanner(
                        context,
                        title: 'Scan Product Barcode',
                        hint: 'Point camera at any barcode to add it to your cart',
                      );
                      if (code != null) await _lookupAndAddBarcode(code);
                    },
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _barcodeCtrl, decoration: const InputDecoration(hintText: 'Or type barcode number...'))),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () async {
                        final code = _barcodeCtrl.text.trim();
                        _barcodeCtrl.clear();
                        await _lookupAndAddBarcode(code);
                      },
                      child: const Text('Add'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        const Text('Live Store Catalog', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: SkipQColors.textSecondary)),
        const SizedBox(height: 8),
        ..._storeProducts.map((p) => Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                title: Text(p['name']?.toString() ?? '', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                subtitle: Text('Barcode: ${p['barcode']} • Stock: ${p['stock']}', style: const TextStyle(fontSize: 11)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('₹${p['price']}', style: const TextStyle(fontWeight: FontWeight.w800, color: SkipQColors.primary)),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6)),
                      onPressed: () => _lookupAndAddBarcode(p['barcode'].toString()),
                      child: const Text('Add', style: TextStyle(fontSize: 11)),
                    ),
                  ],
                ),
              ),
            )),
      ],
    );
  }

  Widget _buildCartTab() {
    if (_cart.isEmpty) {
      return SkipQEmptyState(
        icon: Icons.shopping_bag_outlined,
        title: 'Your cart is empty',
        subtitle: 'Scan product barcodes to add items and skip the queue.',
        ctaLabel: 'Scan Products',
        onCta: () => setState(() => _navIndex = 1),
      );
    }
    final total = _cart.fold<int>(0, (s, c) => s + (c['price'] as int) * (c['qty'] as int));
    final savings = _cart.fold<int>(0, (s, c) => s + ((c['mrp'] as int) - (c['price'] as int)) * (c['qty'] as int));
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: _cart.map((c) => Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    title: Text(c['name'].toString(), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    subtitle: Text('₹${c['price']} × ${c['qty']}', style: const TextStyle(fontSize: 12)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: () => setState(() {
                            c['qty'] = (c['qty'] as int) - 1;
                            if ((c['qty'] as int) <= 0) _cart.remove(c);
                          }),
                        ),
                        Text('${c['qty']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                        IconButton(
                          icon: const Icon(Icons.add_circle_outline),
                          onPressed: () => setState(() => c['qty'] = (c['qty'] as int) + 1),
                        ),
                      ],
                    ),
                  ),
                )).toList(),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: SkipQColors.borderSubtle))),
          child: Column(
            children: [
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                const Text('Savings', style: TextStyle(color: SkipQColors.successGreen, fontWeight: FontWeight.w600)),
                Text('−₹$savings', style: const TextStyle(color: SkipQColors.successGreen, fontWeight: FontWeight.w700)),
              ]),
              const SizedBox(height: 6),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                const Text('Total Payable', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                Text('₹$total', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: SkipQColors.primary)),
              ]),
              const SizedBox(height: 12),
              Row(
                children: ['GPay', 'PhonePe', 'Paytm'].map((app) => Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: ElevatedButton(
                          onPressed: _busy ? null : () => _checkoutUpi(app),
                          child: Text(app, style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ),
                    )).toList(),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBillsTab() {
    final bill = _activeBill;
    if (bill == null) {
      return SkipQEmptyState(
        icon: Icons.receipt_long_outlined,
        title: 'No e-bills yet',
        subtitle: 'After paying via UPI, your rotating exit QR bill appears here.',
        ctaLabel: 'Start Shopping',
        onCta: () => setState(() => _navIndex = 0),
      );
    }
    final status = bill['status']?.toString() ?? 'PAID';
    final approved = status == 'EXIT_APPROVED';
    final flagged = status == 'FLAGGED';
    final items = ((bill['items'] as List?) ?? []).cast<Map<String, dynamic>>();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Status banner auto-updated by polling Guard approval!
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: (approved
                    ? SkipQColors.successGreen
                    : flagged
                        ? SkipQColors.error
                        : SkipQColors.primaryContainer)
                .withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Icon(
                approved ? Icons.verified_rounded : flagged ? Icons.warning_rounded : Icons.qr_code_rounded,
                color: approved ? SkipQColors.successGreen : flagged ? SkipQColors.error : SkipQColors.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  approved
                      ? 'BILL APPROVED — You may leave the mall!'
                      : flagged
                          ? 'Flagged during exit check — please speak with store staff.'
                          : 'Show this QR code to the exit guard for approval',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: approved ? SkipQColors.successGreen : flagged ? SkipQColors.error : SkipQColors.primary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // QR Code RIGHT AT THE TOP of the E-Bill!
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              children: [
                QrMatrix(seed: _activeQrToken ?? bill['billNumber'].toString(), size: 170),
                const SizedBox(height: 10),
                Text(bill['billNumber']?.toString() ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                Text('${bill['storeName']} • ₹${bill['totalAmount']} via ${bill['upiApp']}', style: const TextStyle(fontSize: 12, color: SkipQColors.textSecondary)),
                if (!approved)
                  Text('Live QR refreshes in ${_qrSecondsLeft}s', style: const TextStyle(fontSize: 11, color: SkipQColors.primary)),
                const Divider(height: 24),
                ...items.map((it) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(child: Text('${it['name']} × ${it['qty']}', style: const TextStyle(fontSize: 13))),
                          Text('₹${(it['price'] as num) * (it['qty'] as num)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                        ],
                      ),
                    )),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('All Previous Purchases (${_bills.length})', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            Text('Spent: ₹$_billsTotalSpend', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: SkipQColors.primary)),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _billSearchCtrl,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search_rounded),
            hintText: 'Search bill #, mall, or item...',
            suffixIcon: IconButton(
              icon: const Icon(Icons.arrow_forward_rounded),
              onPressed: () {
                _billQuery = _billSearchCtrl.text.trim();
                _fetchBills();
              },
            ),
          ),
          onSubmitted: (v) {
            _billQuery = v.trim();
            _fetchBills();
          },
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              ('ALL', 'All'),
              ('EXIT_APPROVED', 'Approved'),
              ('PAID', 'Pending'),
              ('FLAGGED', 'Flagged'),
            ].map((s) => Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(s.$2),
                    selected: _billStatus == s.$1,
                    onSelected: (_) {
                      setState(() => _billStatus = s.$1);
                      _fetchBills();
                    },
                  ),
                )).toList(),
          ),
        ),
        const SizedBox(height: 8),
        if (_bills.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(18),
              child: Center(child: Text('No bills match your filter.', style: TextStyle(color: SkipQColors.textSecondary))),
            ),
          )
        else
          ..._bills.map((b) {
            final st = b['status']?.toString() ?? 'PAID';
            final col = st == 'EXIT_APPROVED'
                ? SkipQColors.successGreen
                : st == 'FLAGGED'
                    ? SkipQColors.error
                    : SkipQColors.primary;
            final count = ((b['items'] as List?) ?? []).fold<int>(0, (s, i) => s + ((i as Map)['qty'] as num? ?? 0).toInt());
            final selected = _activeBill?['id'] == b['id'];
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: selected ? SkipQColors.primary : SkipQColors.borderSubtle, width: selected ? 1.5 : 1),
              ),
              child: ListTile(
                onTap: () {
                  setState(() => _activeBill = b);
                  _startBillPolling(b['id'].toString());
                },
                title: Text('${b['billNumber']} • ${b['storeName']}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                subtitle: Text('$count item(s) • ${b['upiApp']} • ${_fmtDate(b['createdAt'])}', style: const TextStyle(fontSize: 11)),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('₹${b['totalAmount']}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                    Text(st == 'EXIT_APPROVED' ? 'APPROVED' : st, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: col)),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  void _showLegalSheet({required bool isPrivacy}) {
    final title = isPrivacy ? 'Privacy Policy' : 'Terms & Conditions';
    final url = isPrivacy
        ? 'https://skipq-eight.vercel.app/privacy.html'
        : 'https://skipq-eight.vercel.app/terms.html';
    final sections = isPrivacy
        ? const [
            ('1. Data We Collect', 'Account info (name, email, optional phone with Argon2id password hashing), real-time camera access strictly for barcode/QR scanning (never recorded or uploaded), optional GPS location to sort nearby malls, purchase/e-bill history, and anonymized cross-store trust flag counts.'),
            ('2. How We Use Your Data', 'To sign you in, find participating SkipQ malls, generate e-bills, verify exits, send password-reset OTPs (via Brevo), and show personalized in-app offers and notifications.'),
            ('3. Data Security', 'Production traffic uses HTTPS/TLS. Passwords use Argon2id hashing, store API keys use AES-256-GCM encryption, and rotating e-bill QR codes use HMAC-SHA256 signatures.'),
            ('4. Account & Data Deletion', 'Delete your account anytime under Profile → Delete My Account & Data. Your personal profile is deleted immediately; past store invoice totals are anonymized for GST/tax compliance.'),
            ('5. Contact & Grievance Officer', 'For privacy requests or flag appeals: support@skipq.com'),
          ]
        : const [
            ('1. Using SkipQ', 'SkipQ enables self-checkout at participating supermarkets and malls. Product prices, taxes, stock availability, and fulfillment are provided directly by each store.'),
            ('2. Accurate Scanning & Exit Verification', 'Shoppers must scan every item placed in their bag/cart before leaving. Guards verify your rotating e-bill QR code at the exit. Discrepancies may trigger an anonymized account flag across participating stores, which you can appeal under Profile.'),
            ('3. Payments & Demo Mode', 'Live UPI payments are processed via authorized payment gateways (e.g., Razorpay). If a checkout is labeled Demo, no real funds are charged and the bill carries no monetary value.'),
            ('4. Store Accounts & Abuse', 'Mall admins manage store-scoped guard logins and inventory APIs. Attempting to bypass verification or tamper with QR codes may result in account suspension.'),
            ('5. Contact', 'Questions? Email support@skipq.com'),
          ];

    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        minChildSize: 0.45,
        maxChildSize: 0.92,
        builder: (context, scrollCtrl) => SafeArea(
          child: ListView(
            controller: scrollCtrl,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            children: [
              Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: SkipQColors.primary)),
              const SizedBox(height: 4),
              const Text('Effective Date: January 1, 2027 • DPDP Act, 2023 Aligned', style: TextStyle(fontSize: 12, color: SkipQColors.textSecondary)),
              const Divider(height: 24),
              ...sections.map((s) => Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.$1, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: SkipQColors.onSurface)),
                        const SizedBox(height: 4),
                        Text(s.$2, style: const TextStyle(fontSize: 13, height: 1.45, color: SkipQColors.onSurfaceVariant)),
                      ],
                    ),
                  )),
              const Divider(height: 20),
              Text('Web copy: $url', style: const TextStyle(fontSize: 11, color: SkipQColors.textSecondary)),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProfileTab() {
    final activeFlags = (_trust?['activeFlags'] as num?)?.toInt() ?? 0;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: ListTile(
            leading: const CircleAvatar(backgroundColor: SkipQColors.primary, child: Icon(Icons.person, color: Colors.white)),
            title: Text(_user?['name']?.toString() ?? 'Shopper', style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(_user?['email']?.toString() ?? ''),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: Icon(activeFlags == 0 ? Icons.verified_user_rounded : Icons.warning_amber_rounded,
                color: activeFlags == 0 ? SkipQColors.successGreen : SkipQColors.errorCoral),
            title: Text(activeFlags == 0 ? 'Trusted Account' : '$activeFlags Active Flag(s)', style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(activeFlags == 0 ? 'Eligible for fast exit spot-checks' : 'Visible to guards across participating malls'),
          ),
        ),
        ..._myFlags.map((fl) => Card(
              margin: const EdgeInsets.only(top: 8),
              child: ListTile(
                title: Text('${fl['storeName']} — ${fl['reason']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                subtitle: Text('${fl['status']}: ${fl['note']}', style: const TextStyle(fontSize: 11)),
                trailing: fl['status'] == 'ACTIVE'
                    ? TextButton(
                        onPressed: () async {
                          final ctrl = TextEditingController();
                          final ok = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Appeal Flag'),
                              content: TextField(controller: ctrl, maxLines: 2, decoration: const InputDecoration(hintText: 'Explain what happened...')),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Submit')),
                              ],
                            ),
                          );
                          if (ok == true && ctrl.text.trim().length >= 5) {
                            await _api.appealFlag(fl['id'].toString(), ctrl.text.trim());
                            await _fetchMyFlags();
                            _toast('Appeal submitted!');
                          }
                        },
                        child: const Text('Appeal'),
                      )
                    : null,
              ),
            )),
        const SizedBox(height: 18),
        const Padding(
          padding: EdgeInsets.only(left: 4, bottom: 8),
          child: Text('Settings & Legal', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: SkipQColors.textSecondary)),
        ),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.description_outlined, color: SkipQColors.primary),
                title: const Text('Terms & Conditions', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                trailing: const Icon(Icons.chevron_right_rounded, color: SkipQColors.textSecondary),
                onTap: () => _showLegalSheet(isPrivacy: false),
              ),
              const Divider(height: 1, indent: 56),
              ListTile(
                leading: const Icon(Icons.privacy_tip_outlined, color: SkipQColors.primary),
                title: const Text('Privacy Policy', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                trailing: const Icon(Icons.chevron_right_rounded, color: SkipQColors.textSecondary),
                onTap: () => _showLegalSheet(isPrivacy: true),
              ),
              const Divider(height: 1, indent: 56),
              ListTile(
                leading: const Icon(Icons.system_update_outlined, color: SkipQColors.primary),
                title: const Text('Check for Updates', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                subtitle: const Text('Version $_appVersion', style: TextStyle(fontSize: 11)),
                trailing: const Icon(Icons.chevron_right_rounded, color: SkipQColors.textSecondary),
                onTap: _checkRemoteUpdate,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(foregroundColor: SkipQColors.error, side: const BorderSide(color: SkipQColors.error)),
          icon: const Icon(Icons.logout_rounded),
          label: const Text('Sign Out'),
          onPressed: _logout,
        ),
        const SizedBox(height: 10),
        TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: SkipQColors.error),
          icon: const Icon(Icons.delete_forever_rounded, size: 18),
          label: const Text('Delete My Account & Data'),
          onPressed: () async {
            final confirm = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Delete Account Permanently?'),
                content: const Text(
                  'This deletes your SkipQ profile, email, phone, and login permanently. Past store invoices are anonymized for GST/legal compliance. This cannot be undone.',
                ),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: SkipQColors.error),
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Delete Permanently'),
                  ),
                ],
              ),
            );
            if (confirm == true) {
              try {
                await _api.deleteMyAccount();
                await _logout();
                _toast('Account permanently deleted.');
              } catch (e) {
                _toast(e.toString(), error: true);
              }
            }
          },
        ),
      ],
    );
  }
}

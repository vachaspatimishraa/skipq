import 'package:material_ui/material_ui.dart';
import '../services/api_client.dart';
import '../theme/skipq_theme.dart';
import '../widgets/forgot_password_dialog.dart';
import '../widgets/skipq_logo.dart';

/// STANDALONE REAL Super-Admin Console (Founder portal — zero hardcoded data).
/// Total Malls, Total Users, Ad Revenue, Personalized Broadcast (single/all {{name}}), Ad Network Config & Remote App Updates.
class AdminAppRoot extends StatefulWidget {
  const AdminAppRoot({super.key});

  @override
  State<AdminAppRoot> createState() => _AdminAppRootState();
}

class _AdminAppRootState extends State<AdminAppRoot> {
  final SkipQApiClient _api = SkipQApiClient();
  Map<String, dynamic>? _admin;
  Map<String, dynamic>? _overview;
  List<Map<String, dynamic>> _stores = [];
  List<Map<String, dynamic>> _customers = [];
  List<Map<String, dynamic>> _ads = [];
  List<Map<String, dynamic>> _notifications = [];
  String _adProvider = 'HYBRID';
  bool _adsEnabled = true;
  bool _busy = false;
  bool _showPassword = false;
  String? _error;

  final _emailCtrl = TextEditingController();
  final _pwCtrl = TextEditingController();
  final _msgTitleCtrl = TextEditingController();
  final _msgBodyCtrl = TextEditingController();
  String _targetUserId = 'ALL';
  final _adUnitCtrl = TextEditingController();
  final _adInterstitialCtrl = TextEditingController();
  final _adCpmCtrl = TextEditingController();
  final _verCtrl = TextEditingController();
  final _apkCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  bool _forceUpdate = false;

  @override
  void initState() {
    super.initState();
    _restoreSession();
  }

  Future<void> _restoreSession() async {
    final t = await _api.loadToken('skipq_admin_jwt');
    if (t == null || t.isEmpty) return;
    try {
      final me = await _api.me();
      final user = me['user'] as Map<String, dynamic>?;
      if (user != null && user['role'] == 'SUPER_ADMIN') {
        if (mounted) setState(() => _admin = user);
        await _refresh();
      }
    } catch (_) {
      await _api.saveToken('skipq_admin_jwt', null);
    }
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _pwCtrl.dispose();
    _msgTitleCtrl.dispose();
    _msgBodyCtrl.dispose();
    _adUnitCtrl.dispose();
    _adInterstitialCtrl.dispose();
    _adCpmCtrl.dispose();
    _verCtrl.dispose();
    _apkCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: error ? SkipQColors.error : SkipQColors.primary, behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _login() async {
    setState(() { _busy = true; _error = null; });
    try {
      final res = await _api.login(_emailCtrl.text.trim(), _pwCtrl.text, storageKey: 'skipq_admin_jwt');
      final user = res['user'] as Map<String, dynamic>;
      if (user['role'] != 'SUPER_ADMIN') throw const SkipQApiException(403, 'Super-Admin account required');
      setState(() => _admin = user);
      await _refresh();
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    try {
      final ov = await _api.fetchAdminOverview();
      final st = await _api.fetchAdminStores();
      final cu = await _api.fetchAdminCustomers();
      final ad = await _api.fetchAdminAds();
      final cfg = await _api.fetchAdConfig();
      final nf = await _api.fetchAdminNotifications();
      if (!mounted) return;
      final c = cfg['config'] as Map<String, dynamic>?;
      setState(() {
        _overview = ov;
        _stores = ((st['items'] as List?) ?? []).cast<Map<String, dynamic>>();
        _customers = ((cu['items'] as List?) ?? []).cast<Map<String, dynamic>>();
        _ads = ((ad['items'] as List?) ?? []).cast<Map<String, dynamic>>();
        _notifications = ((nf['items'] as List?) ?? []).cast<Map<String, dynamic>>();
        if (c != null) {
          _adProvider = c['provider']?.toString() ?? 'HYBRID';
          _adsEnabled = c['isEnabled'] != false;
          _adUnitCtrl.text = c['admobBannerUnitId']?.toString() ?? _adUnitCtrl.text;
          _adInterstitialCtrl.text = c['admobInterstitialUnitId']?.toString() ?? _adInterstitialCtrl.text;
          _adCpmCtrl.text = '${c['estimatedMonthlyCpmInr'] ?? 180}';
        }
      });
    } catch (e) {
      _toast(e.toString(), error: true);
    }
  }

  Future<void> _createSponsoredAdDialog() async {
    final tCtrl = TextEditingController();
    final sCtrl = TextEditingController();
    final cpmCtrl = TextEditingController(text: '180');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Sponsored Banner Ad'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: tCtrl, decoration: const InputDecoration(labelText: 'Ad Title')),
            const SizedBox(height: 8),
            TextField(controller: sCtrl, decoration: const InputDecoration(labelText: 'Ad Subtitle / Offer')),
            const SizedBox(height: 8),
            TextField(controller: cpmCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'CPM Rate (₹ / 1000 views)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Publish Ad')),
        ],
      ),
    );
    if (ok == true) {
      try {
        await _api.createAd({
          'title': tCtrl.text.trim(),
          'subtitle': sCtrl.text.trim(),
          'ctaLabel': 'View Offer',
          'targetUrl': 'https://skipq.com/offers',
          'cpmRate': int.tryParse(cpmCtrl.text.trim()) ?? 180,
        });
        _toast('Sponsored banner ad published!');
        await _refresh();
      } catch (e) {
        _toast(e.toString(), error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_admin == null) {
      return Scaffold(
        backgroundColor: SkipQColors.backgroundWarm,
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Card(
              margin: const EdgeInsets.all(20),
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SkipQLogo(size: 56),
                    const SizedBox(height: 8),
                    const Text('SkipQ Super-Admin', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 16),
                    TextField(controller: _emailCtrl, decoration: const InputDecoration(labelText: 'Super-Admin Email')),
                    const SizedBox(height: 10),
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
                    if (_error != null) ...[const SizedBox(height: 8), Text(_error!, style: const TextStyle(color: SkipQColors.error, fontSize: 12))],
                    const SizedBox(height: 14),
                    SizedBox(width: double.infinity, child: ElevatedButton(onPressed: _busy ? null : _login, child: const Text('Sign In'))),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            SkipQLogo(size: 28),
            SizedBox(width: 8),
            Text('SkipQ Super-Admin', style: TextStyle(fontWeight: FontWeight.w800)),
          ],
        ),
        actions: [
          IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _refresh),
          IconButton(icon: const Icon(Icons.logout_rounded), onPressed: () async { await _api.saveToken('skipq_admin_jwt', null); setState(() => _admin = null); }),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _kpi('Total Malls', '${_overview?['storesCount'] ?? 0}'),
              _kpi('Total Users', '${_overview?['customersCount'] ?? 0}'),
              _kpi('Ad Revenue', '₹${_overview?['adRevenue'] ?? 0}'),
              _kpi('UPI Revenue', '₹${_overview?['totalRevenue'] ?? 0}'),
            ],
          ),
          const SizedBox(height: 14),
          // Personalized Broadcast (Zomato/Swiggy style)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Personalized Broadcast (Single User or All)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  const Text('Supports {{name}} auto-personalization like Zomato & Swiggy', style: TextStyle(fontSize: 12, color: SkipQColors.textSecondary)),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: _targetUserId,
                    decoration: const InputDecoration(labelText: 'Target Audience'),
                    items: [
                      const DropdownMenuItem(value: 'ALL', child: Text('All Customers')),
                      ..._customers.map((c) => DropdownMenuItem(value: c['id'].toString(), child: Text('${c['name']} (${c['email']})'))),
                    ],
                    onChanged: (v) => setState(() => _targetUserId = v ?? 'ALL'),
                  ),
                  const SizedBox(height: 8),
                  TextField(controller: _msgTitleCtrl, decoration: const InputDecoration(labelText: 'Headline')),
                  const SizedBox(height: 8),
                  TextField(controller: _msgBodyCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Message')),
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    icon: const Icon(Icons.send_rounded, size: 17),
                    label: const Text('Send Broadcast'),
                    onPressed: () async {
                      try {
                        final res = await _api.broadcastNotification(
                          targetUserId: _targetUserId,
                          title: _msgTitleCtrl.text.trim(),
                          message: _msgBodyCtrl.text.trim(),
                        );
                        _toast('Sent to ${res['recipientCount']} customer(s)!');
                        await _refresh();
                      } catch (e) {
                        _toast(e.toString(), error: true);
                      }
                    },
                  ),
                  if (_notifications.isNotEmpty) ...[
                    const Divider(height: 20),
                    const Text('Recent Broadcasts', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: SkipQColors.textSecondary)),
                    const SizedBox(height: 6),
                    ..._notifications.take(3).map((n) => Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '• [${n['userId']}] ${n['title']} — ${n['message']}',
                            style: const TextStyle(fontSize: 11, color: SkipQColors.onSurfaceVariant),
                          ),
                        )),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Ad Network Configuration
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(child: Text('Ad Network & Monetization Config', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.add_rounded, size: 16),
                        label: const Text('New Ad'),
                        onPressed: _createSponsoredAdDialog,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _adsEnabled,
                    onChanged: (v) => setState(() => _adsEnabled = v),
                    title: const Text('Enable Monetization Ads in Customer App'),
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: _adProvider,
                    decoration: const InputDecoration(labelText: 'Ad Provider Mode'),
                    items: const [
                      DropdownMenuItem(value: 'HYBRID', child: Text('Hybrid (AdMob + Sponsored Banners)')),
                      DropdownMenuItem(value: 'ADMOB', child: Text('Google AdMob Only')),
                      DropdownMenuItem(value: 'SPONSORED', child: Text('Direct Sponsored Campaigns Only')),
                    ],
                    onChanged: (v) => setState(() => _adProvider = v ?? 'HYBRID'),
                  ),
                  const SizedBox(height: 8),
                  TextField(controller: _adUnitCtrl, decoration: const InputDecoration(labelText: 'AdMob Banner Unit ID')),
                  const SizedBox(height: 8),
                  TextField(controller: _adInterstitialCtrl, decoration: const InputDecoration(labelText: 'AdMob Interstitial Unit ID')),
                  const SizedBox(height: 8),
                  TextField(controller: _adCpmCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Target CPM Rate (₹ / 1000 views)')),
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    icon: const Icon(Icons.save_rounded, size: 17),
                    label: const Text('Save Ad Network Config'),
                    onPressed: () async {
                      try {
                        await _api.updateAdConfig({
                          'provider': _adProvider,
                          'isEnabled': _adsEnabled,
                          'admobBannerUnitId': _adUnitCtrl.text.trim(),
                          'admobInterstitialUnitId': _adInterstitialCtrl.text.trim(),
                          'estimatedMonthlyCpmInr': int.tryParse(_adCpmCtrl.text.trim()) ?? 180,
                        });
                        _toast('Ad network configuration saved!');
                        await _refresh();
                      } catch (e) {
                        _toast(e.toString(), error: true);
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  const Divider(),
                  const Text('Sponsored Campaigns', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: SkipQColors.textSecondary)),
                  ..._ads.map((a) => SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: a['isActive'] == true,
                        onChanged: (v) async {
                          await _api.setAdActive(a['id'].toString(), v);
                          await _refresh();
                        },
                        title: Text(a['title'].toString(), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                        subtitle: Text('Impressions: ${a['impressions']} • Clicks: ${a['clicks']} • ₹${a['cpmRate']}/1k CPM'),
                      )),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Remote App Update Popup
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Remote App Update Manager', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 10),
                  TextField(controller: _verCtrl, decoration: const InputDecoration(labelText: 'Latest Version (x.y.z)')),
                  const SizedBox(height: 8),
                  TextField(controller: _notesCtrl, decoration: const InputDecoration(labelText: 'Bug Fix / Release Notes')),
                  const SizedBox(height: 8),
                  TextField(controller: _apkCtrl, decoration: const InputDecoration(labelText: 'Direct Website APK URL')),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _forceUpdate,
                    onChanged: (v) => setState(() => _forceUpdate = v),
                    title: const Text('Force Update (blocking popup)'),
                  ),
                  ElevatedButton(
                    onPressed: () async {
                      try {
                        await _api.publishRelease({
                          'platform': 'android',
                          'latestVer': _verCtrl.text.trim(),
                          'minVer': _forceUpdate ? _verCtrl.text.trim() : '1.0.0',
                          'updateMode': _forceUpdate ? 'FORCE' : 'OPTIONAL',
                          'releaseNotes': _notesCtrl.text.trim(),
                          'playStoreUrl': 'https://play.google.com/store/apps/details?id=in.skipq.skipq',
                          'apkDirectUrl': _apkCtrl.text.trim(),
                        });
                        _toast('Published v${_verCtrl.text.trim()} update popup!');
                      } catch (e) {
                        _toast(e.toString(), error: true);
                      }
                    },
                    child: const Text('Push App Update'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('All Malls', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  ..._stores.map((st) => SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: st['isActive'] == true,
                        onChanged: (v) async { await _api.setStoreActive(st['id'].toString(), v); await _refresh(); },
                        title: Text('[${st['code']}] ${st['name']}'),
                        subtitle: Text('${st['adapterMode']} • ${st['breakerState']}'),
                      )),
                  const Divider(),
                  const Text('All Customers', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  ..._customers.map((c) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(c['name'].toString()),
                        subtitle: Text('${c['email']} • Flags: ${(c['trust'] as Map?)?['activeFlags'] ?? 0}'),
                        trailing: TextButton(
                          onPressed: () async { await _api.setCustomerBanned(c['id'].toString(), c['isBanned'] != true); await _refresh(); },
                          child: Text(c['isBanned'] == true ? 'Restore' : 'Suspend'),
                        ),
                      )),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _kpi(String label, String value) => SizedBox(
        width: 165,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(fontSize: 12, color: SkipQColors.textSecondary)),
              const SizedBox(height: 4),
              Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: SkipQColors.primary)),
            ]),
          ),
        ),
      );
}

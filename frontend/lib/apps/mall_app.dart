import 'package:material_ui/material_ui.dart';
import '../services/api_client.dart';
import '../theme/skipq_theme.dart';
import '../widgets/forgot_password_dialog.dart';
import '../widgets/skipq_logo.dart';

/// STANDALONE REAL Mall Backend Portal (Zero hardcoded data, 100% live API).
/// Features: Connect API, Inventory (view/add), Guard ID/PW (create/reset/toggle), Appeals, Logs.
class MallAppRoot extends StatefulWidget {
  const MallAppRoot({super.key});

  @override
  State<MallAppRoot> createState() => _MallAppRootState();
}

class _MallAppRootState extends State<MallAppRoot> {
  final SkipQApiClient _api = SkipQApiClient();
  Map<String, dynamic>? _admin;
  String _storeId = 'store-dm';
  String _tab = 'connect'; // connect | inventory | guards | appeals | logs
  bool _busy = false;
  bool _showPassword = false;
  String? _error;

  List<Map<String, dynamic>> _products = [];
  List<Map<String, dynamic>> _bills = [];
  int _billsRevenue = 0;
  String _billQuery = '';
  String _billStatus = 'ALL';
  List<Map<String, dynamic>> _guards = [];
  List<Map<String, dynamic>> _flags = [];
  List<Map<String, dynamic>> _logs = [];

  final _emailCtrl = TextEditingController();
  final _pwCtrl = TextEditingController();
  final _billSearchCtrl = TextEditingController();
  final _storeCodeCtrl = TextEditingController();
  final _storeNameCtrl = TextEditingController();
  final _branchCtrl = TextEditingController();
  final _endpointCtrl = TextEditingController();
  final _apiKeyCtrl = TextEditingController();
  String _adapterMode = 'REST_V2';

  @override
  void initState() {
    super.initState();
    _restoreSession();
  }

  Future<void> _restoreSession() async {
    final t = await _api.loadToken('skipq_mall_jwt');
    if (t == null || t.isEmpty) return;
    try {
      final me = await _api.me();
      final user = me['user'] as Map<String, dynamic>?;
      if (user != null && (user['role'] == 'MALL_ADMIN' || user['role'] == 'SUPER_ADMIN')) {
        _storeId = user['storeId']?.toString() ?? 'store-dm';
        if (mounted) setState(() => _admin = user);
        await _refreshAll();
      }
    } catch (_) {
      await _api.saveToken('skipq_mall_jwt', null);
    }
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _pwCtrl.dispose();
    _billSearchCtrl.dispose();
    _storeCodeCtrl.dispose();
    _storeNameCtrl.dispose();
    _branchCtrl.dispose();
    _endpointCtrl.dispose();
    _apiKeyCtrl.dispose();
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
      final res = await _api.login(_emailCtrl.text.trim(), _pwCtrl.text, storageKey: 'skipq_mall_jwt');
      final user = res['user'] as Map<String, dynamic>;
      if (user['role'] != 'MALL_ADMIN' && user['role'] != 'SUPER_ADMIN') {
        throw const SkipQApiException(403, 'Mall Admin account required');
      }
      _storeId = user['storeId']?.toString() ?? 'store-dm';
      setState(() => _admin = user);
      await _refreshAll();
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshBills() async {
    try {
      final b = await _api.fetchBills(query: _billQuery, status: _billStatus);
      if (!mounted) return;
      setState(() {
        _bills = ((b['items'] as List?) ?? []).cast<Map<String, dynamic>>();
        _billsRevenue = (b['totalRevenue'] as num?)?.toInt() ?? 0;
      });
    } catch (e) {
      _toast(e.toString(), error: true);
    }
  }

  Future<void> _refreshAll() async {
    try {
      final p = await _api.fetchProducts(_storeId);
      final b = await _api.fetchBills(query: _billQuery, status: _billStatus);
      final g = await _api.fetchMallGuards(_storeId);
      final f = await _api.fetchMallFlags();
      final l = await _api.fetchMallLogs(_storeId);
      if (!mounted) return;
      setState(() {
        _products = ((p['items'] as List?) ?? []).cast<Map<String, dynamic>>();
        _bills = ((b['items'] as List?) ?? []).cast<Map<String, dynamic>>();
        _billsRevenue = (b['totalRevenue'] as num?)?.toInt() ?? 0;
        _guards = ((g['items'] as List?) ?? []).cast<Map<String, dynamic>>();
        _flags = ((f['items'] as List?) ?? []).cast<Map<String, dynamic>>();
        _logs = ((l['items'] as List?) ?? []).cast<Map<String, dynamic>>();
      });
    } catch (e) {
      _toast(e.toString(), error: true);
    }
  }

  String _fmtDate(dynamic iso) {
    final dt = DateTime.tryParse(iso?.toString() ?? '')?.toLocal();
    if (dt == null) return '';
    String p(int v) => v.toString().padLeft(2, '0');
    return '${p(dt.day)}/${p(dt.month)}/${dt.year} ${p(dt.hour)}:${p(dt.minute)}';
  }

  void _showBillDetails(Map<String, dynamic> b) {
    final items = ((b['items'] as List?) ?? []).cast<Map<String, dynamic>>();
    final status = b['status']?.toString() ?? 'PAID';
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(b['billNumber']?.toString() ?? '', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  Chip(label: Text(status, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700))),
                ],
              ),
              Text('Customer: ${b['userName']} • ${_fmtDate(b['createdAt'])}', style: const TextStyle(fontSize: 12, color: SkipQColors.textSecondary)),
              Text('Payment: ${b['upiApp']} (${b['upiRef'] ?? '-'})', style: const TextStyle(fontSize: 12, color: SkipQColors.textSecondary)),
              if (b['exitGuardId'] != null)
                Text('Verified by Guard: ${b['exitGuardId']} at ${_fmtDate(b['exitApprovedAt'])}', style: const TextStyle(fontSize: 12, color: SkipQColors.successGreen, fontWeight: FontWeight.w600)),
              const Divider(height: 20),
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
              const Divider(height: 20),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text('GST incl.: ₹${b['gstAmount'] ?? 0}', style: const TextStyle(fontSize: 12, color: SkipQColors.textSecondary)),
                Text('Total: ₹${b['totalAmount']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: SkipQColors.primary)),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _createGuardDialog() async {
    final idCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final gateCtrl = TextEditingController(text: 'Exit Gate 1');
    final pwCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Create Guard ID & Password'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: idCtrl, decoration: const InputDecoration(labelText: 'Local Guard ID (e.g. G03)')),
          const SizedBox(height: 8),
          TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Full Name')),
          const SizedBox(height: 8),
          TextField(controller: gateCtrl, decoration: const InputDecoration(labelText: 'Exit Gate')),
          const SizedBox(height: 8),
          TextField(controller: pwCtrl, decoration: const InputDecoration(labelText: 'Temp Password (min 4 chars)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Create')),
        ],
      ),
    );
    if (ok == true) {
      try {
        final res = await _api.createGuard(_storeId, {
          'localId': idCtrl.text.trim(),
          'fullName': nameCtrl.text.trim(),
          'assignedGate': gateCtrl.text.trim(),
          'shift': 'Morning',
          'tempPassword': pwCtrl.text.trim(),
          'mustResetPassword': true,
        });
        _toast('Created ${(res['guard'] as Map)['displayId']}!');
        await _refreshAll();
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
                    const Text('SkipQ Mall Backend', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 16),
                    TextField(controller: _emailCtrl, decoration: const InputDecoration(labelText: 'Mall Admin Email')),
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
        title: Row(
          children: [
            const SkipQLogo(size: 28),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Mall Backend — ${_admin!['name']}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _refreshAll),
          IconButton(icon: const Icon(Icons.logout_rounded), onPressed: () async { await _api.saveToken('skipq_mall_jwt', null); setState(() => _admin = null); }),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ('connect', 'Connect API'),
              ('inventory', 'Inventory (${_products.length})'),
              ('bills', 'Bills (${_bills.length})'),
              ('guards', 'Guards (${_guards.length})'),
              ('appeals', 'Appeals (${_flags.length})'),
              ('logs', 'Logs (${_logs.length})'),
            ].map((t) => ChoiceChip(label: Text(t.$2), selected: _tab == t.$1, onSelected: (_) => setState(() => _tab = t.$1))).toList(),
          ),
          const SizedBox(height: 14),
          if (_tab == 'connect') Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Connect Inventory API', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 12),
                  TextField(controller: _storeCodeCtrl, decoration: const InputDecoration(labelText: 'Unique Store Code (e.g. RS)')),
                  const SizedBox(height: 10),
                  TextField(controller: _storeNameCtrl, decoration: const InputDecoration(labelText: 'Store Name')),
                  const SizedBox(height: 10),
                  TextField(controller: _branchCtrl, decoration: const InputDecoration(labelText: 'Branch / Area')),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: _adapterMode,
                    decoration: const InputDecoration(labelText: 'Adapter Mode'),
                    items: const [
                      DropdownMenuItem(value: 'REST_V2', child: Text('REST API v2')),
                      DropdownMenuItem(value: 'GRAPHQL', child: Text('GraphQL')),
                      DropdownMenuItem(value: 'CSV_FALLBACK', child: Text('CSV Fallback')),
                    ],
                    onChanged: (v) => setState(() => _adapterMode = v ?? 'REST_V2'),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: _endpointCtrl, decoration: const InputDecoration(labelText: 'Inventory API Endpoint URL')),
                  const SizedBox(height: 10),
                  TextField(controller: _apiKeyCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'API Secret Key (Encrypted server-side)')),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    children: [
                      OutlinedButton(
                        onPressed: () async {
                          try {
                            final r = await _api.testStoreConnection(_endpointCtrl.text.trim(), _apiKeyCtrl.text.trim(), {
                              'barcode': 'sku_ean13', 'name': 'item_title', 'price': 'sale_rate', 'mrp': 'mrp_rate', 'gstPct': 'gst_slab', 'stock': 'qty_on_hand',
                            });
                            _toast(r['ok'] == true ? 'Connected! Found ${r['sampleCount']} SKUs (${r['latencyMs']}ms)' : 'Failed: ${r['error']}', error: r['ok'] != true);
                          } catch (e) {
                            _toast(e.toString(), error: true);
                          }
                        },
                        child: const Text('Test Connection'),
                      ),
                      ElevatedButton(
                        onPressed: () async {
                          try {
                            await _api.createStore({
                              'code': _storeCodeCtrl.text.trim(),
                              'name': _storeNameCtrl.text.trim(),
                              'branch': _branchCtrl.text.trim(),
                              'category': 'Grocery',
                              'adapterMode': _adapterMode,
                              'apiEndpoint': _endpointCtrl.text.trim(),
                              'apiKey': _apiKeyCtrl.text.trim(),
                              'fieldMapping': {'barcode': 'sku_ean13', 'name': 'item_title', 'price': 'sale_rate', 'mrp': 'mrp_rate', 'gstPct': 'gst_slab', 'stock': 'qty_on_hand'},
                            });
                            _toast('Store connected & live on SkipQ!');
                          } catch (e) {
                            _toast(e.toString(), error: true);
                          }
                        },
                        child: const Text('Go Live'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ) else if (_tab == 'inventory') ...[
            ElevatedButton.icon(
              icon: const Icon(Icons.add_box_rounded),
              label: const Text('Add / Update Product'),
              onPressed: () async {
                final bcCtrl = TextEditingController();
                final nmCtrl = TextEditingController();
                final prCtrl = TextEditingController();
                final mrpCtrl = TextEditingController();
                final stCtrl = TextEditingController(text: '25');
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Add or Update Product'),
                    content: SingleChildScrollView(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        TextField(controller: bcCtrl, decoration: const InputDecoration(labelText: 'Barcode (EAN-13)')),
                        const SizedBox(height: 8),
                        TextField(controller: nmCtrl, decoration: const InputDecoration(labelText: 'Product Name')),
                        const SizedBox(height: 8),
                        TextField(controller: prCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Sale Price (₹)')),
                        const SizedBox(height: 8),
                        TextField(controller: mrpCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'MRP (₹)')),
                        const SizedBox(height: 8),
                        TextField(controller: stCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Stock Qty')),
                      ]),
                    ),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                      ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
                    ],
                  ),
                );
                if (ok == true) {
                  try {
                    await _api.upsertProduct(_storeId, {
                      'barcode': bcCtrl.text.trim(),
                      'name': nmCtrl.text.trim(),
                      'price': int.tryParse(prCtrl.text.trim()) ?? 0,
                      'mrp': int.tryParse(mrpCtrl.text.trim()) ?? 0,
                      'gstPct': 5,
                      'stock': int.tryParse(stCtrl.text.trim()) ?? 0,
                    });
                    _toast('Product saved to inventory!');
                    await _refreshAll();
                  } catch (e) {
                    _toast(e.toString(), error: true);
                  }
                }
              },
            ),
            const SizedBox(height: 10),
            ..._products.map((p) => Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    title: Text(p['name'].toString(), style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('${p['barcode']} • GST ${p['gstPct']}% • ₹${p['price']}'),
                    trailing: Chip(label: Text('${p['stock']} left')),
                  ),
                )),
          ] else if (_tab == 'bills') ...[
            Row(
              children: [
                Expanded(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('Total Bills', style: TextStyle(fontSize: 12, color: SkipQColors.textSecondary)),
                        Text('${_bills.length}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: SkipQColors.primary)),
                      ]),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('Filtered Sales', style: TextStyle(fontSize: 12, color: SkipQColors.textSecondary)),
                        Text('₹$_billsRevenue', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: SkipQColors.successGreen)),
                      ]),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _billSearchCtrl,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: 'Search bill #, customer, or item...',
                suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward_rounded), onPressed: () { _billQuery = _billSearchCtrl.text.trim(); _refreshBills(); }),
              ),
              onSubmitted: (v) { _billQuery = v.trim(); _refreshBills(); },
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                ('ALL', 'All'),
                ('EXIT_APPROVED', 'Approved'),
                ('PAID', 'Pending'),
                ('FLAGGED', 'Flagged'),
              ].map((s) => ChoiceChip(
                    label: Text(s.$2),
                    selected: _billStatus == s.$1,
                    onSelected: (_) {
                      setState(() => _billStatus = s.$1);
                      _refreshBills();
                    },
                  )).toList(),
            ),
            const SizedBox(height: 10),
            if (_bills.isEmpty)
              const Card(child: Padding(padding: EdgeInsets.all(20), child: Center(child: Text('No bills match this filter.', style: TextStyle(color: SkipQColors.textSecondary)))))
            else
              ..._bills.map((b) {
                final st = b['status']?.toString() ?? 'PAID';
                final col = st == 'EXIT_APPROVED'
                    ? SkipQColors.successGreen
                    : st == 'FLAGGED'
                        ? SkipQColors.error
                        : SkipQColors.primary;
                final count = ((b['items'] as List?) ?? []).fold<int>(0, (s, i) => s + ((i as Map)['qty'] as num? ?? 0).toInt());
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    onTap: () => _showBillDetails(b),
                    title: Text('${b['billNumber']} • ${b['userName']}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                    subtitle: Text('$count item(s) • ${b['upiApp']} • ${_fmtDate(b['createdAt'])}', style: const TextStyle(fontSize: 11)),
                    trailing: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text('₹${b['totalAmount']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                        Text(st == 'EXIT_APPROVED' ? 'APPROVED' : st, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: col)),
                      ],
                    ),
                  ),
                );
              }),
          ] else if (_tab == 'guards') ...[
            ElevatedButton.icon(onPressed: _createGuardDialog, icon: const Icon(Icons.person_add_rounded), label: const Text('Create Guard ID & PW')),
            const SizedBox(height: 10),
            ..._guards.map((g) => Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    title: Text('${g['displayId']} • ${g['fullName']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${g['assignedGate']} • ${g['shift']} • ${g['mustResetPassword'] == true ? 'Reset Req' : 'Active'}'),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      TextButton(
                        onPressed: () async {
                          final tmp = 'rst${DateTime.now().millisecond % 899 + 100}';
                          await _api.resetGuardTempPassword(_storeId, g['id'].toString(), tmp);
                          _toast('Temp PW for ${g['displayId']}: $tmp');
                          await _refreshAll();
                        },
                        child: const Text('Reset PW'),
                      ),
                      Switch(
                        value: g['isActive'] == true,
                        onChanged: (v) async {
                          await _api.setGuardActive(_storeId, g['id'].toString(), v);
                          await _refreshAll();
                        },
                      ),
                    ]),
                  ),
                )),
          ] else if (_tab == 'appeals') ...[
            ..._flags.map((fl) => Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    title: Text('${fl['id']} • ${fl['userName']} • ${fl['status']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${fl['reason']}: ${fl['note']}${fl['appealText'] != null ? '\nAppeal: ${fl['appealText']}' : ''}'),
                    trailing: (fl['status'] == 'ACTIVE' || fl['status'] == 'APPEALED')
                        ? Row(mainAxisSize: MainAxisSize.min, children: [
                            TextButton(onPressed: () async { await _api.resolveFlag(fl['id'].toString(), 'CLEARED'); await _refreshAll(); }, child: const Text('Clear')),
                            TextButton(onPressed: () async { await _api.resolveFlag(fl['id'].toString(), 'UPHELD'); await _refreshAll(); }, child: const Text('Uphold')),
                          ])
                        : null,
                  ),
                )),
          ] else ...[
            ..._logs.map((l) => Card(
                  margin: const EdgeInsets.only(bottom: 6),
                  child: ListTile(
                    title: Text('${l['event']} — ${l['status']}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                    subtitle: Text('${l['detail']} (${l['latencyMs']}ms)', style: const TextStyle(fontSize: 11)),
                  ),
                )),
          ],
        ],
      ),
    );
  }
}

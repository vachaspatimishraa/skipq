import 'package:material_ui/material_ui.dart';
import '../services/api_client.dart';
import '../theme/skipq_theme.dart';
import '../widgets/scanner_sheet.dart';
import '../widgets/skipq_logo.dart';

/// STANDALONE REAL Guard App (Zero prototype bar, 100% live API).
/// Store-scoped login -> change/reset password (current + new) -> scan QR -> view flags -> approve/flag.
class GuardAppRoot extends StatefulWidget {
  const GuardAppRoot({super.key});

  @override
  State<GuardAppRoot> createState() => _GuardAppRootState();
}

class _GuardAppRootState extends State<GuardAppRoot> {
  final SkipQApiClient _api = SkipQApiClient();
  Map<String, dynamic>? _guard;
  Map<String, dynamic>? _verifiedOrder;
  Map<String, dynamic>? _verifiedTrust;
  final Set<String> _checkedBarcodes = {};
  List<Map<String, dynamic>> _bills = [];
  bool _busy = false;
  bool _showPassword = false;
  String? _error;

  final _storeCodeCtrl = TextEditingController();
  final _localIdCtrl = TextEditingController();
  final _pwCtrl = TextEditingController();
  final _curPwCtrl = TextEditingController();
  final _newPwCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _restoreSession();
  }

  @override
  void dispose() {
    _storeCodeCtrl.dispose();
    _localIdCtrl.dispose();
    _pwCtrl.dispose();
    _curPwCtrl.dispose();
    _newPwCtrl.dispose();
    super.dispose();
  }

  Future<void> _restoreSession() async {
    final t = await _api.loadToken('skipq_guard_jwt');
    if (t == null || t.isEmpty) return;
    try {
      final me = await _api.me();
      if (me['role'] == 'GUARD' && me['guard'] is Map<String, dynamic>) {
        setState(() => _guard = me['guard'] as Map<String, dynamic>);
        await _loadBills();
      }
    } catch (_) {
      await _api.saveToken('skipq_guard_jwt', null);
    }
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
      final res = await _api.loginGuard(_storeCodeCtrl.text.trim(), _localIdCtrl.text.trim(), _pwCtrl.text);
      setState(() => _guard = res['guard'] as Map<String, dynamic>);
      if (_guard?['mustResetPassword'] != true) await _loadBills();
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadBills() async {
    try {
      final res = await _api.fetchBills();
      if (mounted) setState(() => _bills = ((res['items'] as List?) ?? []).cast<Map<String, dynamic>>());
    } catch (_) {}
  }

  Future<void> _resetPassword({required bool voluntary}) async {
    final curPw = _curPwCtrl.text;
    final newPw = _newPwCtrl.text.trim();
    if (voluntary && curPw.isEmpty) {
      _toast('Enter your current password first', error: true);
      return;
    }
    if (newPw.length < 4) {
      _toast('New password must be at least 4 characters', error: true);
      return;
    }
    try {
      await _api.resetGuardPassword(newPw, currentPassword: voluntary ? curPw : null);
      setState(() => _guard?['mustResetPassword'] = false);
      _curPwCtrl.clear();
      _newPwCtrl.clear();
      _toast('Password updated successfully!');
      if (!voluntary) await _loadBills();
    } catch (e) {
      _toast(e.toString(), error: true);
    }
  }

  Future<void> _scanAndVerify(String rawCode) async {
    try {
      final res = await _api.verifyQr(rawCode.trim());
      setState(() {
        _verifiedOrder = res['order'] as Map<String, dynamic>;
        _verifiedTrust = res['trust'] as Map<String, dynamic>;
        _checkedBarcodes.clear();
      });
    } catch (e) {
      _toast(e.toString(), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final guard = _guard;
    if (guard == null) {
      return Scaffold(
        backgroundColor: SkipQColors.backgroundWarm,
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SkipQLogo(size: 60),
                      const SizedBox(height: 12),
                      const Text('SkipQ Guard', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                      const Text('Sign in with credentials issued by your mall admin', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: SkipQColors.textSecondary)),
                      const SizedBox(height: 18),
                      TextField(controller: _storeCodeCtrl, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Mall Store Code (e.g. DM, VM)')),
                      const SizedBox(height: 12),
                      TextField(controller: _localIdCtrl, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Guard ID (e.g. G01)')),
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
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () => showDialog<void>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Forgot Guard Password?'),
                              content: const Text(
                                'For mall security, guard passwords are reset by your Mall Admin.\n\nAsk your store manager to tap "Reset PW" next to your Guard ID in the Mall Backend to issue a temporary password. You will then set a new private password on your next login.',
                                style: TextStyle(fontSize: 13),
                              ),
                              actions: [
                                ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Got it')),
                              ],
                            ),
                          ),
                          child: const Text('Forgot password?', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 10),
                        Text(_error!, style: const TextStyle(color: SkipQColors.error, fontSize: 12, fontWeight: FontWeight.w600)),
                      ],
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton(onPressed: _busy ? null : _login, child: _busy ? const CircularProgressIndicator(color: Colors.white) : const Text('Sign In')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    if (guard['mustResetPassword'] == true) {
      return Scaffold(
        backgroundColor: SkipQColors.backgroundWarm,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.lock_reset_rounded, size: 42, color: SkipQColors.errorCoral),
                    const SizedBox(height: 8),
                    const Text('Set Your New Password', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    Text('${guard['displayId']} • ${guard['storeName']}', style: const TextStyle(fontSize: 12, color: SkipQColors.textSecondary)),
                    const SizedBox(height: 14),
                    TextField(controller: _newPwCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'New password (min 4 chars)')),
                    const SizedBox(height: 14),
                    SizedBox(width: double.infinity, child: ElevatedButton(onPressed: () => _resetPassword(voluntary: false), child: const Text('Save & Continue'))),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final ord = _verifiedOrder;
    final trust = _verifiedTrust;
    final activeFlags = (trust?['activeFlags'] as num?)?.toInt() ?? 0;
    final items = ((ord?['items'] as List?) ?? []).cast<Map<String, dynamic>>();

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const SkipQLogo(size: 28),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${guard['displayId']} • ${guard['storeName']}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Change Password',
            icon: const Icon(Icons.password_rounded),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Change Password'),
                content: Column(mainAxisSize: MainAxisSize.min, children: [
                  TextField(controller: _curPwCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Current password')),
                  const SizedBox(height: 10),
                  TextField(controller: _newPwCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'New password')),
                ]),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                  ElevatedButton(onPressed: () { Navigator.pop(ctx); _resetPassword(voluntary: true); }, child: const Text('Update')),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: 'Sign Out',
            icon: const Icon(Icons.logout_rounded),
            onPressed: () async {
              await _api.saveToken('skipq_guard_jwt', null);
              setState(() { _guard = null; _verifiedOrder = null; });
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SizedBox(
            width: double.infinity,
            height: 52,
            child: ElevatedButton.icon(
              icon: const Icon(Icons.qr_code_scanner_rounded),
              label: const Text('Scan Customer E-Bill QR', style: TextStyle(fontWeight: FontWeight.w700)),
              onPressed: () async {
                final raw = await openSkipQCameraScanner(context, title: 'Scan Customer E-Bill', hint: 'Scan the rotating QR on the customer phone');
                if (raw != null) await _scanAndVerify(raw);
              },
            ),
          ),
          if (ord != null) ...[
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                      Text(ord['billNumber'].toString(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                      Chip(label: Text(ord['status'].toString(), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700))),
                    ]),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: (activeFlags == 0 ? SkipQColors.successGreen : SkipQColors.errorCoral).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        activeFlags == 0 ? 'Trusted Account (0 flags)' : 'ALERT: $activeFlags active flag(s) across stores!',
                        style: TextStyle(fontWeight: FontWeight.w700, color: activeFlags == 0 ? SkipQColors.successGreen : SkipQColors.error),
                      ),
                    ),
                    const SizedBox(height: 8),
                    ...items.map((it) {
                      final bc = it['barcode'].toString();
                      return CheckboxListTile(
                        value: _checkedBarcodes.contains(bc),
                        onChanged: (_) => setState(() => _checkedBarcodes.contains(bc) ? _checkedBarcodes.remove(bc) : _checkedBarcodes.add(bc)),
                        title: Text(it['name'].toString(), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                        subtitle: Text('Qty ${it['qty']} • ₹${(it['price'] as num) * (it['qty'] as num)}'),
                      );
                    }),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton(
                            onPressed: () async {
                              try {
                                await _api.approveBill(ord['id'].toString());
                                _toast('Exit Approved! Customer phone updated.');
                                await _scanAndVerify(ord['billNumber'].toString());
                                await _loadBills();
                              } catch (e) {
                                _toast(e.toString(), error: true);
                              }
                            },
                            child: const Text('Approve Exit'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(foregroundColor: SkipQColors.error, side: const BorderSide(color: SkipQColors.error)),
                            onPressed: () async {
                              final noteCtrl = TextEditingController();
                              final ok = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: const Text('Flag Customer'),
                                  content: TextField(controller: noteCtrl, decoration: const InputDecoration(hintText: 'Reason / unpaid item note...')),
                                  actions: [
                                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                    ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Flag')),
                                  ],
                                ),
                              );
                              if (ok == true) {
                                try {
                                  await _api.flagBill(ord['id'].toString(), 'Unpaid item at exit', noteCtrl.text.trim().isEmpty ? 'Discrepancy caught' : noteCtrl.text.trim());
                                  _toast('Customer flagged across SkipQ network.');
                                  await _scanAndVerify(ord['billNumber'].toString());
                                  await _loadBills();
                                } catch (e) {
                                  _toast(e.toString(), error: true);
                                }
                              }
                            },
                            child: const Text('Flag Account'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          const Text('Recent Bills (This Mall)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: SkipQColors.textSecondary)),
          const SizedBox(height: 8),
          ..._bills.map((b) => Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  onTap: () => _scanAndVerify(b['billNumber'].toString()),
                  title: Text('${b['billNumber']} • ${b['userName']}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  subtitle: Text('₹${b['totalAmount']} • ${b['status']}'),
                ),
              )),
        ],
      ),
    );
  }
}

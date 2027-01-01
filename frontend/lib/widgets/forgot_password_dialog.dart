import 'package:material_ui/material_ui.dart';
import '../services/api_client.dart';
import '../theme/skipq_theme.dart';

/// Reusable 2-step Forgot Password dialog (email -> 6-digit OTP -> new Argon2id password).
/// Used by Customer App, Mall Backend, and Super-Admin Portal.
Future<void> showSkipQForgotPasswordDialog(
  BuildContext context, {
  required SkipQApiClient api,
  String initialEmail = '',
  void Function(String message)? onSuccess,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => _ForgotPasswordDialog(
      api: api,
      initialEmail: initialEmail,
      onSuccess: onSuccess,
    ),
  );
}

class _ForgotPasswordDialog extends StatefulWidget {
  const _ForgotPasswordDialog({
    required this.api,
    required this.initialEmail,
    this.onSuccess,
  });

  final SkipQApiClient api;
  final String initialEmail;
  final void Function(String message)? onSuccess;

  @override
  State<_ForgotPasswordDialog> createState() => _ForgotPasswordDialogState();
}

class _ForgotPasswordDialogState extends State<_ForgotPasswordDialog> {
  late final _emailCtrl = TextEditingController(text: widget.initialEmail);
  final _codeCtrl = TextEditingController();
  final _newPwCtrl = TextEditingController();
  final _confirmPwCtrl = TextEditingController();

  bool _codeSent = false;
  bool _busy = false;
  bool _showNewPw = false;
  bool _showConfirmPw = false;
  String? _error;
  String? _info;
  String? _devCode;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _codeCtrl.dispose();
    _newPwCtrl.dispose();
    _confirmPwCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendCode() async {
    final email = _emailCtrl.text.trim();
    if (!email.contains('@')) {
      setState(() => _error = 'Please enter a valid email address');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      final res = await widget.api.requestPasswordReset(email);
      if (!mounted) return;
      final dev = res['devCode']?.toString();
      setState(() {
        _codeSent = true;
        _devCode = dev;
        _info = res['message']?.toString() ?? 'Reset code sent.';
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetPassword() async {
    final email = _emailCtrl.text.trim();
    final code = _codeCtrl.text.trim();
    final newPw = _newPwCtrl.text;
    final confirmPw = _confirmPwCtrl.text;

    if (code.length != 6) {
      setState(() => _error = 'Enter the 6-digit reset code');
      return;
    }
    if (newPw.length < 4) {
      setState(() => _error = 'New password must be at least 4 characters');
      return;
    }
    if (newPw != confirmPw) {
      setState(() => _error = 'Passwords do not match');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await widget.api.confirmPasswordReset(
        email: email,
        code: code,
        newPassword: newPw,
      );
      if (!mounted) return;
      Navigator.pop(context);
      widget.onSuccess?.call(res['message']?.toString() ?? 'Password reset successfully!');
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_codeSent ? 'Reset Password' : 'Forgot Password?'),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _codeSent
                    ? 'Enter the 6-digit code sent to your email and pick a new password.'
                    : 'Enter your registered email address to receive a 6-digit reset code.',
                style: const TextStyle(fontSize: 12, color: SkipQColors.textSecondary),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _emailCtrl,
                enabled: !_codeSent && !_busy,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email address'),
              ),
              if (_codeSent) ...[
                if (_info != null) ...[
                  const SizedBox(height: 10),
                  Text(_info!, style: const TextStyle(fontSize: 11, color: SkipQColors.successGreen, fontWeight: FontWeight.w600)),
                ],
                if (_devCode != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: SkipQColors.secondaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Local dev test code: $_devCode (email delivery connects in production)',
                      style: const TextStyle(fontSize: 11, color: SkipQColors.primary, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: _codeCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  decoration: const InputDecoration(labelText: '6-digit reset code', counterText: ''),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _newPwCtrl,
                  obscureText: !_showNewPw,
                  decoration: InputDecoration(
                    labelText: 'New password',
                    suffixIcon: IconButton(
                      icon: Icon(_showNewPw ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 20),
                      onPressed: () => setState(() => _showNewPw = !_showNewPw),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _confirmPwCtrl,
                  obscureText: !_showConfirmPw,
                  decoration: InputDecoration(
                    labelText: 'Confirm new password',
                    suffixIcon: IconButton(
                      icon: Icon(_showConfirmPw ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 20),
                      onPressed: () => setState(() => _showConfirmPw = !_showConfirmPw),
                    ),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!, style: const TextStyle(color: SkipQColors.error, fontSize: 12, fontWeight: FontWeight.w600)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if (_codeSent)
          TextButton(
            onPressed: _busy ? null : _sendCode,
            child: const Text('Resend'),
          ),
        ElevatedButton(
          onPressed: _busy ? null : (_codeSent ? _resetPassword : _sendCode),
          child: _busy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
              : Text(_codeSent ? 'Reset Password' : 'Send Code'),
        ),
      ],
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/application/auth_controller.dart';
import '../../../core/security/secure_input.dart';

/// Returns true if the login password / PIN was changed.
Future<bool> showChangeCredentialDialog(
  BuildContext context, {
  required bool isPin,
}) async {
  final changed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ChangeCredentialDialog(isPin: isPin),
  );
  return changed == true;
}

class _ChangeCredentialDialog extends ConsumerStatefulWidget {
  const _ChangeCredentialDialog({required this.isPin});
  final bool isPin;

  @override
  ConsumerState<_ChangeCredentialDialog> createState() =>
      _ChangeCredentialDialogState();
}

class _ChangeCredentialDialogState
    extends ConsumerState<_ChangeCredentialDialog> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_next.text != _confirm.text) {
      setState(() => _error =
          widget.isPin ? 'The PINs do not match.' : 'The passwords do not match.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final auth = ref.read(authControllerProvider.notifier);
    final err = widget.isPin
        ? await auth.changePin(_current.text, _next.text)
        : await auth.changePassword(_current.text, _next.text);
    if (!mounted) return;
    if (err == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _busy = false;
        _error = err;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final pin = widget.isPin;
    final digits = [FilteringTextInputFormatter.digitsOnly];
    return AlertDialog(
      title: Text(pin ? 'Change PIN' : 'Change password'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              contextMenuBuilder: secretFieldContextMenu,
              controller: _current,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Current password'),
            ),
            const SizedBox(height: 12),
            TextField(
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              contextMenuBuilder: secretFieldContextMenu,
              controller: _next,
              obscureText: true,
              keyboardType: pin ? TextInputType.number : TextInputType.text,
              maxLength: pin ? 6 : null,
              inputFormatters: pin ? digits : null,
              decoration: InputDecoration(
                  labelText: pin ? 'New PIN (6 digits)' : 'New password (10+ characters)'),
            ),
            TextField(
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              contextMenuBuilder: secretFieldContextMenu,
              controller: _confirm,
              obscureText: true,
              keyboardType: pin ? TextInputType.number : TextInputType.text,
              maxLength: pin ? 6 : null,
              inputFormatters: pin ? digits : null,
              decoration: InputDecoration(
                  labelText: pin ? 'Confirm new PIN' : 'Confirm new password'),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Change'),
        ),
      ],
    );
  }
}

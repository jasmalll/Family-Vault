import 'package:flutter/material.dart';
import '../../core/security/secure_input.dart';

const kMinPassphraseLength = 12;

/// Asks for a NEW backup passphrase (12+ characters, with confirmation).
Future<String?> showCreatePassphraseDialog(BuildContext context) =>
    showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _PassphraseDialog(create: true),
    );

/// Asks for the passphrase of an existing backup.
Future<String?> showEnterPassphraseDialog(BuildContext context) =>
    showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _PassphraseDialog(create: false),
    );

class _PassphraseDialog extends StatefulWidget {
  const _PassphraseDialog({required this.create});
  final bool create;

  @override
  State<_PassphraseDialog> createState() => _PassphraseDialogState();
}

class _PassphraseDialogState extends State<_PassphraseDialog> {
  final _pass = TextEditingController();
  final _confirm = TextEditingController();
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _pass.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    final p = _pass.text;
    if (widget.create) {
      if (p.length < kMinPassphraseLength) {
        setState(() => _error =
            'Use at least $kMinPassphraseLength characters. A few random words work well.');
        return;
      }
      if (p != _confirm.text) {
        setState(() => _error = 'The passphrases do not match.');
        return;
      }
    } else if (p.isEmpty) {
      setState(() => _error = 'Enter the backup passphrase.');
      return;
    }
    Navigator.of(context).pop(p);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return AlertDialog(
      title: Text(widget.create ? 'Backup passphrase' : 'Enter passphrase'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.create)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Text(
                  'This passphrase encrypts your backup. There is NO way to '
                  'recover it: without it the backup cannot be opened.',
                  style: t.bodySmall,
                ),
              ),
            TextField(
              enableIMEPersonalizedLearning: false,
              contextMenuBuilder: secretFieldContextMenu,
              controller: _pass,
              obscureText: _obscure,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: InputDecoration(
                labelText: 'Passphrase',
                suffixIcon: IconButton(
                  tooltip: _obscure ? 'Show' : 'Hide',
                  icon: Icon(_obscure
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ),
            if (widget.create) ...[
              const SizedBox(height: 12),
              TextField(
                enableIMEPersonalizedLearning: false,
                contextMenuBuilder: secretFieldContextMenu,
                controller: _confirm,
                obscureText: _obscure,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                decoration: const InputDecoration(labelText: 'Confirm passphrase'),
              ),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_error!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.create ? 'Continue' : 'Restore'),
        ),
      ],
    );
  }
}

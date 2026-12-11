import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../backup/backup_actions.dart';
import '../application/auth_controller.dart';
import '../../../core/security/secure_input.dart';

/// One-time provisioning. The router only shows this while no account exists;
/// the controller refuses to run it a second time.
class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});
  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  final _email = TextEditingController();
  final _pw = TextEditingController();
  final _pw2 = TextEditingController();
  final _pin = TextEditingController();
  final _pin2 = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_email, _pw, _pw2, _pin, _pin2]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_pw.text != _pw2.text) {
      setState(() => _error = 'Passwords do not match.');
      return;
    }
    if (_pin.text != _pin2.text) {
      setState(() => _error = 'PINs do not match.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await ref
        .read(authControllerProvider.notifier)
        .setup(_email.text, _pw.text, _pin.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = err;
    });
  }

  /// Fresh install on a new phone: create the account, but first restore the
  /// backup (it needs no login, only its passphrase). Credentials are never
  /// part of a backup, so this device always gets its own.
  Future<void> _restoreThenCreate() async {
    if (_pw.text != _pw2.text) {
      setState(() => _error = 'Passwords do not match.');
      return;
    }
    if (_pin.text != _pin2.text) {
      setState(() => _error = 'PINs do not match.');
      return;
    }
    final auth = ref.read(authControllerProvider.notifier);
    final problem = auth.validateSetupInput(_email.text, _pw.text, _pin.text);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final restored =
        await runRestoreFlow(context, ref, confirmReplace: false);
    if (!mounted) return;
    if (!restored) {
      setState(() => _busy = false);
      return;
    }
    final err = await auth.setup(_email.text, _pw.text, _pin.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    final digits = [FilteringTextInputFormatter.digitsOnly];
    return Scaffold(
      appBar: AppBar(title: const Text('Set up your vault')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                      'Create the one account for this device. There is no '
                      'recovery if you forget these, so store them safely.'),
                  const SizedBox(height: 16),
                  TextField(
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: 'Email'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    contextMenuBuilder: secretFieldContextMenu,
                    controller: _pw,
                    obscureText: true,
                    decoration: const InputDecoration(
                        labelText: 'Primary password (10+ characters)'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    contextMenuBuilder: secretFieldContextMenu,
                    controller: _pw2,
                    obscureText: true,
                    decoration:
                        const InputDecoration(labelText: 'Confirm password'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    contextMenuBuilder: secretFieldContextMenu,
                    controller: _pin,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    inputFormatters: digits,
                    decoration:
                        const InputDecoration(labelText: 'Secondary PIN (6 digits)'),
                  ),
                  TextField(
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    contextMenuBuilder: secretFieldContextMenu,
                    controller: _pin2,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    inputFormatters: digits,
                    decoration: const InputDecoration(labelText: 'Confirm PIN'),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(_error!,
                        style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ],
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('Create vault'),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _restoreThenCreate,
                    icon: const Icon(Icons.restore),
                    label: const Text('Create vault and restore a backup'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

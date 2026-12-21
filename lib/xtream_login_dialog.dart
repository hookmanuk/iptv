import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'xtream_api.dart';

/// The provider's server, filled in for the viewer so only a username and
/// password are needed. Empty leaves the field blank.
const defaultXtreamServer = 'https://risetoday.xyz';

class XtreamLoginDialog extends StatefulWidget {
  const XtreamLoginDialog({
    super.key,
    this.loader,
    this.server = defaultXtreamServer,
  });
  final XtreamLoader? loader;

  /// What the server field starts with; still editable.
  final String server;
  @override
  State<XtreamLoginDialog> createState() => _XtreamLoginDialogState();
}

class _XtreamLoginDialogState extends State<XtreamLoginDialog> {
  final _form = GlobalKey<FormState>();
  late final _server = TextEditingController(text: widget.server);
  final _username = TextEditingController();
  final _password = TextEditingController();
  http.Client? _client;
  bool _busy = false;
  bool _showPassword = false;
  String? _error;

  @override
  void dispose() {
    _client?.close();
    _server.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final client = http.Client();
    _client = client;
    try {
      final load = widget.loader ?? XtreamApi(client).importCatalogue;
      final result = await load(
        server: _server.text.trim(),
        username: _username.text.trim(),
        password: _password.text,
      );
      if (mounted) Navigator.of(context).pop(result);
    } on XtreamException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Unable to import channels. Please try again.');
      }
    } finally {
      client.close();
      if (_client == client) _client = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Xtream Codes login'),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Use the login details from your provider. Importing live channels, movies and series replaces your current library. Your login is saved on this device so series episodes can be loaded when you open them.',
              ),
              const SizedBox(height: 20),
              TextFormField(
                key: const Key('xtream-server'),
                controller: _server,
                enabled: !_busy,
                autofocus: widget.server.isEmpty,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Server URL',
                  hintText: 'http://provider.example:8080',
                ),
                validator: (value) {
                  try {
                    xtreamServerUri(value ?? '');
                    return null;
                  } on XtreamException catch (error) {
                    return error.message;
                  }
                },
              ),
              const SizedBox(height: 16),
              TextFormField(
                key: const Key('xtream-username'),
                controller: _username,
                enabled: !_busy,
                autofocus: widget.server.isNotEmpty,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'Username'),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter your username.'
                    : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                key: const Key('xtream-password'),
                controller: _password,
                enabled: !_busy,
                obscureText: !_showPassword,
                autocorrect: false,
                enableSuggestions: false,
                onFieldSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: 'Password',
                  suffixIcon: IconButton(
                    tooltip: _showPassword ? 'Hide password' : 'Show password',
                    onPressed: _busy
                        ? null
                        : () => setState(() => _showPassword = !_showPassword),
                    icon: Icon(
                      _showPassword ? Icons.visibility_off : Icons.visibility,
                    ),
                  ),
                ),
                validator: (value) => value == null || value.isEmpty
                    ? 'Enter your password.'
                    : null,
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(top: 16),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Signing in and loading channels, movies and '
                          'series...',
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
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      TextButton(
        onPressed: _busy ? null : _submit,
        child: const Text('Sign in and import'),
      ),
    ],
  );
}

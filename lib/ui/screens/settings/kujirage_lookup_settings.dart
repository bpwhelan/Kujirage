import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../widgets/playback/kujirage_lookup.dart';
import 'settings_app_bar.dart';

class KujirageLookupSettings extends StatefulWidget {
  const KujirageLookupSettings({super.key});
  static const title = 'Kujirage';
  @override
  State<KujirageLookupSettings> createState() => _LookupSettingsState();
}

class _LookupSettingsState extends State<KujirageLookupSettings> {
  Map<String, dynamic> _settings = {}, _dicts = {};
  Timer? _timer;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _reload();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final dicts = await lookupChannel.invokeMapMethod<String, dynamic>(
        'dictionaries',
      );
      if (mounted && dicts != null) setState(() => _dicts = dicts);
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _reload() async {
    final settings = await lookupChannel.invokeMapMethod<String, dynamic>(
      'settings',
    );
    if (mounted && settings != null) setState(() => _settings = settings);
    await _refresh();
  }

  Future<void> _call(String method, [Object? args]) async {
    try {
      await lookupChannel.invokeMethod<void>(method, args);
      if (!mounted) return;
      if (method == 'importNagare') {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Imported Anki settings')));
      }
      await _reload();
    } on PlatformException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message ?? 'Request failed')));
      }
    }
  }

  Future<String?> _prompt(String title, String value, {bool secret = false}) {
    var draft = value;
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextFormField(
          initialValue: value,
          autofocus: true,
          autocorrect: false,
          obscureText: secret,
          onChanged: (v) => draft = v,
          onFieldSubmitted: (v) => Navigator.pop(context, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, draft.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Widget _field(String key, String label, String hint) {
    final value = _settings[key] as String? ?? '';
    return ListTile(
      title: Text(label),
      subtitle: Text(
        value.isEmpty
            ? hint
            : key == 'ankiKey'
            ? '••••••'
            : value,
      ),
      onTap: () async {
        final text = await _prompt(label, value, secret: key == 'ankiKey');
        if (text != null) await _call('set', {'key': key, 'value': text});
      },
    );
  }

  Widget _heading(String name) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
    child: Text(name, style: Theme.of(context).textTheme.titleMedium),
  );

  @override
  Widget build(BuildContext context) {
    final installed = [
      for (final row in _dicts['installed'] as List? ?? [])
        Map<String, dynamic>.from(row as Map),
    ];
    return Scaffold(
      appBar: buildSettingsAppBar(
        context,
        const Text(KujirageLookupSettings.title),
      ),
      body: SafeArea(
        child: ListView(
          children: [
            SwitchListTile(
              title: const Text('Tap subtitles to look up Japanese'),
              value: _settings['enabled'] as bool? ?? true,
              onChanged: (v) => _call('enable', v),
            ),
            _heading('Dictionaries'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                _dicts['status'] as String? ?? 'Opening dictionaries…',
              ),
            ),
            for (final (index, entry) in installed.indexed)
              ListTile(
                title: Text(entry['name'] as String),
                leading: Checkbox(
                  value: entry['enabled'] as bool,
                  onChanged: (_) => _call('toggle', {'name': entry['name']}),
                ),
                trailing: PopupMenuButton<String>(
                  onSelected: (method) =>
                      _call(method, {'name': entry['name']}),
                  itemBuilder: (_) => [
                    if (index > 0)
                      const PopupMenuItem(
                        value: 'moveUp',
                        child: Text('Move up'),
                      ),
                    const PopupMenuItem(
                      value: 'remove',
                      child: Text('Remove dictionary'),
                    ),
                  ],
                ),
              ),
            for (final name in _settings['starters'] as List? ?? [])
              if (!installed.any((e) => e['source'] == name))
                ListTile(
                  title: Text(name as String),
                  leading: const Icon(Icons.download),
                  onTap: () => _call('download', {'source': name}),
                ),
            ListTile(
              title: const Text('Import Yomitan ZIP'),
              leading: const Icon(Icons.folder_open),
              onTap: () async {
                final result = await FilePicker.pickFiles(
                  type: FileType.custom,
                  allowedExtensions: ['zip'],
                );
                final path = result?.files.single.path;
                if (path != null) await _call('importFile', {'path': path});
              },
            ),
            ListTile(
              title: const Text('Import from URL'),
              leading: const Icon(Icons.link),
              onTap: () async {
                final url = await _prompt('Dictionary ZIP URL', '');
                if (url != null && url.isNotEmpty) {
                  await _call('download', {'source': url});
                }
              },
            ),
            _heading('Nagare'),
            _field('nagare', 'Nagare address', 'http://your-server:port'),
            ListTile(
              title: const Text('Import Anki settings'),
              subtitle: const Text(
                'Use the AnkiConnect address and sentence field from Nagare.',
              ),
              onTap: () => _call('importNagare'),
            ),
            _heading('AnkiConnect'),
            _field(
              'anki',
              'AnkiConnect address',
              'Leave blank to disable mining',
            ),
            _field('ankiKey', 'API key', 'Optional'),
            _field('deck', 'Deck', 'Automatic'),
            _field('model', 'Note type', 'Senren, Lapis, Kiku or Basic'),
            _field('tags', 'Tags', 'kujirage'),
            for (final key in ['word', 'meaning', 'reading', 'sentence'])
              _field(
                'field-$key',
                '${key[0].toUpperCase()}${key.substring(1)} field',
                key == 'sentence' &&
                        (_settings['sentenceHint'] as String? ?? '').isNotEmpty
                    ? _settings['sentenceHint'] as String
                    : 'Automatic',
              ),
          ],
        ),
      ),
    );
  }
}

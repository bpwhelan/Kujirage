import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';

import '../../../lookup/local_dictionaries.dart';
import '../../../lookup/lookup_channel.dart';
import '../../../preference/user_preferences.dart';
import '../../widgets/playback/kujirage_remote.dart';
import '../../widgets/overlay_sheet.dart' show showFocusRestoringDialog;
import '../../../util/focus/dpad_keys.dart';
import '../../../util/platform_detection.dart';
import 'settings_app_bar.dart';

class KujirageLookupSettings extends StatefulWidget {
  const KujirageLookupSettings({super.key});
  static const title = 'Kujirage';
  @override
  State<KujirageLookupSettings> createState() => _LookupSettingsState();
}

class _LookupSettingsState extends State<KujirageLookupSettings> {
  final _prefs = GetIt.instance<UserPreferences>();
  Map<String, dynamic> _settings = {};

  @override
  void initState() {
    super.initState();
    _reload();
    if (!_prefs.get(UserPreferences.useJellyfinDictionaries)) {
      unawaited(localDictionaries.open());
    }
  }

  Future<void> _reload() async {
    final settings = await lookupChannel.invokeMapMethod<String, dynamic>(
      'settings',
    );
    if (mounted && settings != null) setState(() => _settings = settings);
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

  Future<void> _importDictionaryFile() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['zip'],
      );
      final path = result?.files.single.path;
      if (path != null) await localDictionaries.importFile(path);
    } on PlatformException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.message ?? 'Could not open the file picker'),
        ),
      );
    }
  }

  List<Widget> _deviceDictionaries() {
    final catalog = localDictionaries;
    final available = !catalog.busy;
    return [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Text(catalog.status),
      ),
      for (final (index, entry) in catalog.installed.indexed)
        ListTile(
          title: Text(entry.name),
          leading: Checkbox(
            value: catalog.enabled(entry.name),
            onChanged: available ? (_) => catalog.toggle(entry.name) : null,
          ),
          trailing: PopupMenuButton<String>(
            enabled: available,
            onSelected: (action) => action == 'moveUp'
                ? catalog.moveUp(entry.name)
                : catalog.remove(entry.name),
            itemBuilder: (_) => [
              if (index > 0)
                const PopupMenuItem(value: 'moveUp', child: Text('Move up')),
              const PopupMenuItem(
                value: 'remove',
                child: Text('Remove dictionary'),
              ),
            ],
          ),
        ),
      ListTile(
        title: const Text('Import Yomitan ZIP'),
        leading: const Icon(Icons.folder_open),
        onTap: available ? _importDictionaryFile : null,
      ),
      ListTile(
        title: const Text('Import from URL'),
        leading: const Icon(Icons.link),
        onTap: !available
            ? null
            : () async {
                final url = await _prompt('Dictionary ZIP URL', '');
                if (url != null && url.isNotEmpty) await catalog.download(url);
              },
      ),
      for (final name in starterDictionaries.keys)
        if (!catalog.installed.any((entry) => entry.source == name))
          ListTile(
            title: Text(name),
            leading: const Icon(Icons.download),
            onTap: available ? () => catalog.download(name) : null,
          ),
    ];
  }

  Future<void> _bindButton(LookupRemote remote, LookupButton button) async {
    LogicalKeyboardKey? pressed;
    final chosen = await showFocusRestoringDialog<LogicalKeyboardKey>(
      context: context,
      builder: (dialogContext) => Focus(
        autofocus: true,
        onKeyEvent: (_, event) {
          final key = event.logicalKey;
          if (key.isBackKey) return KeyEventResult.ignored;
          if (event is KeyDownEvent) pressed = key;
          if (event is KeyUpEvent && pressed == key && !event.synthesized) {
            Navigator.pop(dialogContext, key);
          }
          return KeyEventResult.handled;
        },
        child: AlertDialog(
          title: Text(button.label),
          content: const Text(
            'Press a remote button to assign it. Back cancels.',
          ),
        ),
      ),
    );
    if (!mounted || chosen == null) return;
    if (button == LookupButton.exit &&
        remote.key(button).isBackKey &&
        remote.inPopup(chosen) != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Choose an unused button for Exit lookup.'),
        ),
      );
      return;
    }
    await _call('set', {
      'key': 'remoteKeys',
      'value': remote.bind(button, chosen).encode(),
    });
  }

  @override
  Widget build(BuildContext context) {
    final tv = PlatformDetection.isTV;
    final remote = LookupRemote.fromSettings(_settings);
    return Scaffold(
      appBar: buildSettingsAppBar(
        context,
        const Text(KujirageLookupSettings.title),
      ),
      body: SafeArea(
        child: ListView(
          children: [
            SwitchListTile(
              title: Text(
                tv
                    ? 'Japanese subtitle lookup'
                    : PlatformDetection.isWindows
                    ? 'Hover over subtitles to look up Japanese'
                    : 'Tap subtitles to look up Japanese',
              ),
              subtitle: tv
                  ? Text(
                      'Press ${remote.label(LookupButton.open)} with the controls hidden or the seek bar focused.',
                    )
                  : null,
              value: _settings['enabled'] as bool? ?? true,
              onChanged: (v) => _call('enable', v),
            ),
            if (tv) ...[
              ExpansionTile(
                title: const Text('Remote buttons'),
                children: [
                  for (final button in LookupButton.values)
                    ListTile(
                      title: Text(button.label),
                      subtitle: Text(remote.label(button)),
                      onTap: () => _bindButton(remote, button),
                    ),
                  ListTile(
                    title: const Text('Reset remote buttons'),
                    onTap: () =>
                        _call('set', {'key': 'remoteKeys', 'value': ''}),
                  ),
                ],
              ),
            ],
            _heading('Dictionaries'),
            ListenableBuilder(
              listenable: Listenable.merge([_prefs, localDictionaries]),
              builder: (context, _) {
                final useServer = _prefs.get(
                  UserPreferences.useJellyfinDictionaries,
                );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SwitchListTile(
                      title: const Text('Use Jellyfin dictionaries'),
                      subtitle: Text(
                        useServer
                            ? 'Manage dictionaries in Jellyfin Dashboard → Plugins → Kujirage Dictionaries.'
                            : 'Lookup uses dictionaries installed on this device.',
                      ),
                      value: useServer,
                      onChanged: (value) async {
                        if (!value) unawaited(localDictionaries.open());
                        await _prefs.set(
                          UserPreferences.useJellyfinDictionaries,
                          value,
                        );
                      },
                    ),
                    if (!useServer) ..._deviceDictionaries(),
                  ],
                );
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
            SwitchListTile(
              title: const Text('Allow duplicate Anki notes'),
              value: _settings['allowDuplicate'] as bool? ?? true,
              onChanged: (value) => _call('setAllowDuplicate', value),
            ),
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

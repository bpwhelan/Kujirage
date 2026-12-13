import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../../lookup/local_dictionaries.dart';
import '../../../lookup/lookup_channel.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/focus/dpad_keys.dart';
import '../../../util/platform_detection.dart';
import '../../widgets/adaptive/adaptive_dialog.dart';
import '../../widgets/adaptive/adaptive_list_section.dart';
import '../../widgets/focus/dpad_list_tile.dart';
import '../../widgets/overlay_sheet.dart' show showFocusRestoringDialog;
import '../../widgets/playback/kujirage_remote.dart';
import '../../widgets/settings/clean_settings_typography.dart';
import '../../widgets/settings/preference_tiles.dart';
import '../../widgets/settings/settings_preview_scope.dart';
import '../../widgets/settings/settings_section_header.dart';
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
  bool _remoteExpanded = false;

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

  Future<String?> _prompt(
    String title,
    String value, {
    String? hint,
    bool secret = false,
  }) => showFocusRestoringDialog<String>(
    context: context,
    builder: (_) => _KujirageTextPromptDialog(
      title: title,
      initialValue: value,
      hint: hint,
      secret: secret,
    ),
  );

  Widget _report(String title, String? description, Widget child) =>
      SettingsPreviewReporter(
        describe: () =>
            SettingsPreviewEntry(title: title, description: description),
        child: child,
      );

  Widget _switchTile({
    required String title,
    String? subtitle,
    required IconData icon,
    required bool value,
    required ValueChanged<bool>? onChanged,
    bool autofocus = false,
  }) => _report(
    title,
    subtitle,
    DpadSwitchListTile(
      autofocus: autofocus,
      useSettingsIconShell: true,
      secondary: Icon(icon),
      title: Text(title),
      subtitle: subtitle != null ? Text(subtitle) : null,
      value: value,
      onChanged: onChanged,
    ),
  );

  Widget _actionTile({
    required String title,
    String? subtitle,
    required IconData icon,
    Widget? trailing,
    bool enabled = true,
    VoidCallback? onTap,
  }) => _report(
    title,
    subtitle,
    DpadListTile(
      enabled: enabled,
      useSettingsIconShell: true,
      leading: Icon(icon),
      title: Text(title),
      subtitle: subtitle != null ? Text(subtitle) : null,
      trailing: trailing ?? (onTap != null ? const Icon(Icons.chevron_right) : null),
      onTap: onTap,
    ),
  );

  Widget _field(
    String key,
    String label,
    String hint, {
    required IconData icon,
  }) {
    final value = _settings[key] as String? ?? '';
    final subtitle = value.isEmpty
        ? hint
        : key == 'ankiKey'
        ? '••••••'
        : value;
    return _actionTile(
      title: label,
      subtitle: subtitle,
      icon: icon,
      onTap: () async {
        final text = await _prompt(
          label,
          value,
          hint: hint,
          secret: key == 'ankiKey',
        );
        if (text != null) await _call('set', {'key': key, 'value': text});
      },
    );
  }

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

  Future<void> _showDictionaryActions(
    int index,
    InstalledDictionary entry,
  ) async {
    final catalog = localDictionaries;
    final isEnabled = catalog.enabled(entry.name);
    final actions = <String>[
      'toggle',
      if (index > 0) 'moveUp',
      'remove',
    ];
    final choice = await showSettingsPicker<String>(
      context,
      title: entry.name,
      values: actions,
      current: 'toggle',
      labelOf: (action) => switch (action) {
        'toggle' => isEnabled ? 'Disable dictionary' : 'Enable dictionary',
        'moveUp' => 'Move up',
        'remove' => 'Remove dictionary',
        _ => action,
      },
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'toggle':
        await catalog.toggle(entry.name);
      case 'moveUp':
        await catalog.moveUp(entry.name);
      case 'remove':
        await catalog.remove(entry.name);
    }
  }

  Widget _installedDictionaryTile(
    int index,
    InstalledDictionary entry,
    bool available,
  ) {
    final catalog = localDictionaries;
    final isEnabled = catalog.enabled(entry.name);
    if (PlatformDetection.isTV) {
      return _actionTile(
        title: entry.name,
        subtitle: isEnabled
            ? 'Enabled · Select for options'
            : 'Disabled · Select for options',
        icon: isEnabled ? Icons.check_box : Icons.check_box_outline_blank,
        enabled: available,
        onTap: available ? () => _showDictionaryActions(index, entry) : null,
      );
    }
    return _report(
      entry.name,
      isEnabled ? 'Enabled' : 'Disabled',
      TvFocusHighlight(
        enabled: available,
        builder: (context, _) => ListTile(
          enabled: available,
          focusColor: Colors.transparent,
          hoverColor: Colors.transparent,
          title: Text(entry.name),
          leading: ExcludeFocus(
            child: Checkbox(
              value: isEnabled,
              onChanged: available ? (_) => catalog.toggle(entry.name) : null,
            ),
          ),
          onTap: available ? () => catalog.toggle(entry.name) : null,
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
      ),
    );
  }

  List<Widget> _deviceDictionaries() {
    final catalog = localDictionaries;
    final available = !catalog.busy;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Text(
          catalog.status,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: AppColorScheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
      ),
      for (final (index, entry) in catalog.installed.indexed)
        _installedDictionaryTile(index, entry, available),
      _actionTile(
        title: 'Import Yomitan ZIP',
        icon: Icons.folder_open,
        enabled: available,
        onTap: available ? _importDictionaryFile : null,
      ),
      _actionTile(
        title: 'Import from URL',
        icon: Icons.link,
        enabled: available,
        onTap: !available
            ? null
            : () async {
                final url = await _prompt(
                  'Dictionary ZIP URL',
                  '',
                  hint: 'https://example.com/dictionary.zip',
                );
                if (url != null && url.isNotEmpty) await catalog.download(url);
              },
      ),
      for (final name in starterDictionaries.keys)
        if (!catalog.installed.any((entry) => entry.source == name))
          _actionTile(
            title: name,
            icon: Icons.download,
            enabled: available,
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
    final bottomPad =
        (tv ? 96.0 : 24.0) + MediaQuery.paddingOf(context).bottom;
    return withCleanSettingsTypography(
      context,
      Scaffold(
        appBar: buildSettingsAppBar(
          context,
          const Text(KujirageLookupSettings.title),
        ),
        body: SafeArea(
          child: ListView(
            padding: EdgeInsets.only(bottom: bottomPad),
            children: [
              adaptiveListSection(
                children: [
                  _switchTile(
                    autofocus: true,
                    icon: Icons.translate,
                    title: tv
                        ? 'Japanese subtitle lookup'
                        : PlatformDetection.isWindows
                        ? 'Hover over subtitles to look up Japanese'
                        : 'Tap subtitles to look up Japanese',
                    subtitle: tv
                        ? 'Press ${remote.label(LookupButton.open)} with the controls hidden or the seek bar focused.'
                        : null,
                    value: _settings['enabled'] as bool? ?? true,
                    onChanged: (v) => _call('enable', v),
                  ),
                  if (tv) ...[
                    _actionTile(
                      title: 'Remote buttons',
                      subtitle: _remoteExpanded
                          ? 'Select a button to remap it'
                          : 'Customize lookup controls on your remote',
                      icon: Icons.settings_remote,
                      trailing: Icon(
                        _remoteExpanded
                            ? Icons.expand_less
                            : Icons.expand_more,
                      ),
                      onTap: () =>
                          setState(() => _remoteExpanded = !_remoteExpanded),
                    ),
                    if (_remoteExpanded) ...[
                      for (final button in LookupButton.values)
                        _actionTile(
                          title: button.label,
                          subtitle: remote.label(button),
                          icon: Icons.radio_button_checked,
                          onTap: () => _bindButton(remote, button),
                        ),
                      _actionTile(
                        title: 'Reset remote buttons',
                        icon: Icons.restore,
                        onTap: () =>
                            _call('set', {'key': 'remoteKeys', 'value': ''}),
                      ),
                    ],
                  ],
                ],
              ),
              const SettingsSectionHeader('Dictionaries'),
              ListenableBuilder(
                listenable: Listenable.merge([_prefs, localDictionaries]),
                builder: (context, _) {
                  final useServer = _prefs.get(
                    UserPreferences.useJellyfinDictionaries,
                  );
                  return adaptiveListSection(
                    children: [
                      _switchTile(
                        icon: Icons.cloud_outlined,
                        title: 'Use Jellyfin dictionaries',
                        subtitle: useServer
                            ? 'Managed in Jellyfin Dashboard → Plugins → Kujirage Dictionaries. Turn off to use on-device dictionaries.'
                            : 'Lookup uses dictionaries installed on this device.',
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
              const SettingsSectionHeader('AnkiConnect'),
              adaptiveListSection(
                children: [
                  _field(
                    'anki',
                    'AnkiConnect address',
                    'http://host:8765 · Leave blank to disable mining',
                    icon: Icons.link,
                  ),
                  _field(
                    'ankiKey',
                    'API key',
                    'Optional',
                    icon: Icons.key_outlined,
                  ),
                  _switchTile(
                    icon: Icons.copy_all_outlined,
                    title: 'Allow duplicate Anki notes',
                    value: _settings['allowDuplicate'] as bool? ?? true,
                    onChanged: (value) => _call('setAllowDuplicate', value),
                  ),
                  _field(
                    'deck',
                    'Deck',
                    'Automatic',
                    icon: Icons.layers_outlined,
                  ),
                  _field(
                    'model',
                    'Note type',
                    'Senren, Lapis, Kiku or Basic',
                    icon: Icons.style_outlined,
                  ),
                  _field(
                    'tags',
                    'Tags',
                    'kujirage',
                    icon: Icons.label_outline,
                  ),
                  for (final key in ['word', 'meaning', 'reading', 'sentence'])
                    _field(
                      'field-$key',
                      '${key[0].toUpperCase()}${key.substring(1)} field',
                      key == 'sentence' &&
                              (_settings['sentenceHint'] as String? ?? '')
                                  .isNotEmpty
                          ? _settings['sentenceHint'] as String
                          : 'Automatic',
                      icon: Icons.short_text,
                    ),
                ],
              ),
              const SettingsSectionHeader('Nagare import (optional)'),
              adaptiveListSection(
                children: [
                  _field(
                    'nagare',
                    'Nagare address',
                    'Optional · http://your-server:port',
                    icon: Icons.cloud_sync_outlined,
                  ),
                  _actionTile(
                    title: 'Import Anki settings from Nagare',
                    subtitle:
                        'Optional helper: copy the AnkiConnect address and sentence field from Nagare.',
                    icon: Icons.download_for_offline_outlined,
                    onTap: () => _call('importNagare'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _KujirageTextPromptDialog extends StatefulWidget {
  const _KujirageTextPromptDialog({
    required this.title,
    required this.initialValue,
    this.hint,
    this.secret = false,
  });

  final String title;
  final String initialValue;
  final String? hint;
  final bool secret;

  @override
  State<_KujirageTextPromptDialog> createState() =>
      _KujirageTextPromptDialogState();
}

class _KujirageTextPromptDialogState extends State<_KujirageTextPromptDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _controller.text.trim());

  @override
  Widget build(BuildContext context) {
    return AlertDialog.adaptive(
      title: Text(widget.title),
      content: Shortcuts(
        shortcuts: PlatformDetection.isTV
            ? const {
                SingleActivator(LogicalKeyboardKey.arrowDown):
                    DirectionalFocusIntent(
                      TraversalDirection.down,
                      ignoreTextFields: false,
                    ),
              }
            : const {},
        child: TextField(
          controller: _controller,
          autofocus: true,
          autocorrect: false,
          obscureText: widget.secret,
          decoration: InputDecoration(
            hintText: widget.hint,
            focusedBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: AppColorScheme.accent, width: 2),
            ),
          ),
          onSubmitted: (_) => _submit(),
        ),
      ),
      actions: [
        adaptiveDialogAction(
          onPressed: () => Navigator.pop(context),
          focusRingColor: AppColorScheme.accent,
          child: const Text('Cancel'),
        ),
        adaptiveDialogAction(
          onPressed: _submit,
          isDefault: true,
          focusRingColor: AppColorScheme.accent,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

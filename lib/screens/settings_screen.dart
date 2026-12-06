import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../brand.dart';
import '../services/theme_setting.dart';
import '../widgets/park_and_ride_mate_tile.dart';
import '../widgets/warnings.dart';

/// Where feedback is sent.
const feedbackEmail = 'feedback@parkandridemate.com';

/// Where the privacy policy is published (the page is `docs/privacy-policy.html`).
/// The store listings link to the same address.
const privacyPolicyUrl = 'https://parkandridemate.com/privacy-policy';

/// About the app, its version, the privacy policy, and a way to send feedback.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.themeSetting,
    this.openLink,
    this.packageInfo,
  });

  final ThemeSetting themeSetting;

  /// Opens a link, and says whether it could. Injectable for tests.
  final Future<bool> Function(Uri link)? openLink;

  /// Injectable for tests.
  final Future<PackageInfo>? packageInfo;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  // A failure is shown by the page, which may not be listening yet.
  late final Future<PackageInfo> _info = (widget.packageInfo ?? PackageInfo.fromPlatform())
    ..ignore();

  static String _describe(PackageInfo info) =>
      info.buildNumber.isEmpty ? info.version : '${info.version} (${info.buildNumber})';

  static Future<bool> _launch(Uri link) => launchUrl(link);

  /// In the order they are offered.
  static const _modes = [ThemeMode.light, ThemeMode.dark, ThemeMode.system];

  static String _modeLabel(ThemeMode mode) => switch (mode) {
        ThemeMode.light => 'Light mode',
        ThemeMode.dark => 'Dark mode',
        ThemeMode.system => 'System/Auto mode',
      };

  Future<void> _chooseMode() async {
    final messenger = ScaffoldMessenger.of(context);
    final setting = widget.themeSetting;
    final chosen = await showDialog<ThemeMode>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Dark mode'),
        children: [
          RadioGroup<ThemeMode>(
            groupValue: setting.mode,
            // Tapping the mode already chosen gives null, as the tiles toggle.
            onChanged: (mode) => Navigator.pop(context, mode ?? setting.mode),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final mode in _modes)
                  RadioListTile<ThemeMode>(
                    value: mode,
                    toggleable: true,
                    title: Text(_modeLabel(mode)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (chosen == null) return;
    final saved = await setting.select(chosen);
    if (saved || !messenger.mounted) return;
    showWarning(
      messenger,
      WarningTopic.savingTheme,
      'Could not save your choice. It may be lost when the app closes.',
    );
  }

  Future<void> _sendFeedback() async {
    final messenger = ScaffoldMessenger.of(context);
    final info = await _info.then<PackageInfo?>((info) => info, onError: (_) => null);
    final version = info == null ? 'unknown' : _describe(info);
    final subject = Uri.encodeComponent('$appName feedback');
    final body = Uri.encodeComponent('\n\n---\nApp version: $version');
    final link = Uri(scheme: 'mailto', path: feedbackEmail, query: 'subject=$subject&body=$body');

    // Without an email app, such as on an emulator, the address can still be used.
    await _openOrCopy(
      messenger,
      link,
      copy: feedbackEmail,
      topic: WarningTopic.feedback,
      message: 'No email app found. The address $feedbackEmail was copied.',
    );
  }

  Future<void> _openPrivacyPolicy() => _openOrCopy(
        ScaffoldMessenger.of(context),
        Uri.parse(privacyPolicyUrl),
        // Without a browser, the address can still be used.
        copy: privacyPolicyUrl,
        topic: WarningTopic.privacyPolicy,
        message: 'Could not open the privacy policy. The link $privacyPolicyUrl was copied.',
      );

  /// Opens [link]. If nothing can, or opening it fails, copies [copy] and says
  /// so under [topic]. The [messenger] is taken by the caller before any wait.
  Future<void> _openOrCopy(
    ScaffoldMessengerState messenger,
    Uri link, {
    required String copy,
    required WarningTopic topic,
    required String message,
  }) async {
    var opened = false;
    try {
      opened = await (widget.openLink ?? _launch)(link);
    } catch (_) {
      // Handled below, as when nothing can open it.
    }
    if (opened) return;
    await Clipboard.setData(ClipboardData(text: copy));
    if (!messenger.mounted) return;
    showWarning(messenger, topic, message);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: brandBlue,
        foregroundColor: Colors.white,
        title: const Text('Settings'),
      ),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
            child: Column(
              children: [
                const ParkAndRideMateTile(),
                const SizedBox(height: 16),
                Text(
                  'See how many spaces are free at Park&Ride car parks across '
                  'New South Wales.',
                  style: text.bodyMedium,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          ListenableBuilder(
            listenable: widget.themeSetting,
            builder: (context, _) => ListTile(
              leading: const Icon(Icons.dark_mode_outlined),
              title: const Text('Dark mode'),
              subtitle: Text(_modeLabel(widget.themeSetting.mode)),
              onTap: _chooseMode,
            ),
          ),
          FutureBuilder<PackageInfo>(
            future: _info,
            builder: (context, snapshot) => ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('Version'),
              subtitle: Text(switch (snapshot) {
                AsyncSnapshot(hasData: true, :final data?) => _describe(data),
                AsyncSnapshot(hasError: true) => 'Unavailable',
                _ => '',
              }),
            ),
          ),
          const ListTile(
            leading: Icon(Icons.public),
            title: Text('Data'),
            subtitle: Text(
              'Live car park data from Transport for NSW Open Data. Availability '
              'is an estimate and may differ from actual parking.',
            ),
          ),
          ListTile(
            leading: const Icon(Icons.privacy_tip_outlined),
            title: const Text('Privacy Policy'),
            trailing: const Icon(Icons.open_in_new, semanticLabel: 'Opens outside the app'),
            onTap: _openPrivacyPolicy,
          ),
          ListTile(
            leading: const Icon(Icons.mail_outline),
            title: const Text('Send feedback'),
            subtitle: const Text(feedbackEmail),
            trailing: const Icon(Icons.open_in_new, semanticLabel: 'Opens outside the app'),
            onTap: _sendFeedback,
          ),
        ],
      ),
    );
  }
}

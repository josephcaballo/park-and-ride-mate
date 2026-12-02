import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../brand.dart';
import '../widgets/park_and_ride_logo.dart';
import '../widgets/warnings.dart';

/// Where feedback is sent.
const feedbackEmail = 'feedback@peaktoparknride.com';

/// About the app, its version, and a way to send feedback.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.openLink, this.packageInfo});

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

  Future<void> _sendFeedback() async {
    final messenger = ScaffoldMessenger.of(context);
    final info = await _info.then<PackageInfo?>((info) => info, onError: (_) => null);
    final version = info == null ? 'unknown' : _describe(info);
    final subject = Uri.encodeComponent('Peak to Park & Ride feedback');
    final body = Uri.encodeComponent('\n\n---\nApp version: $version');
    final link = Uri(scheme: 'mailto', path: feedbackEmail, query: 'subject=$subject&body=$body');

    var opened = false;
    try {
      opened = await (widget.openLink ?? _launch)(link);
    } catch (_) {
      // Handled below, as when there is no email app.
    }
    if (opened) return;
    // Without an email app, such as on an emulator, the address can still be used.
    await Clipboard.setData(const ClipboardData(text: feedbackEmail));
    if (!messenger.mounted) return;
    showWarning(
      messenger,
      WarningTopic.feedback,
      'No email app found. The address $feedbackEmail was copied.',
    );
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
                // The logo is white, so it sits on a tile of the brand colour.
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: brandBlue,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: const ParkAndRideLogo(size: 64),
                ),
                const SizedBox(height: 16),
                Text(
                  'Peak to Park & Ride',
                  style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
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
            leading: const Icon(Icons.mail_outline),
            title: const Text('Send feedback'),
            subtitle: const Text(feedbackEmail),
            trailing: const Icon(Icons.open_in_new),
            onTap: _sendFeedback,
          ),
        ],
      ),
    );
  }
}

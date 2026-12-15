import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/theme.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../widgets/account_card.dart' show shortDeviceId;
import '../widgets/common.dart';

/// Settings > Kuhusu MixMax. Everything except the version and customer IDs comes from the
/// admin's About page, refreshed each time the screen opens.
class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key});
  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  final _version = PackageInfo.fromPlatform();

  @override
  void initState() {
    super.initState();
    // Pick up the admin's latest text without restarting the app.
    context.read<AppState>().refreshConfig();
  }

  static const _icons = <String, (IconData, Color)>{
    'link': (Icons.link_rounded, MX.orange),
    'web': (Icons.language_rounded, Color(0xFF42A5F5)),
    'whatsapp': (Icons.chat_rounded, Color(0xFF25D366)),
    'facebook': (Icons.facebook_rounded, Color(0xFF1877F2)),
    'instagram': (Icons.camera_alt_rounded, Color(0xFFE1306C)),
    'x': (Icons.tag_rounded, Colors.white),
    'youtube': (Icons.smart_display_rounded, Color(0xFFFF0000)),
    'tiktok': (Icons.music_note_rounded, Color(0xFF25F4EE)),
    'telegram': (Icons.send_rounded, Color(0xFF29B6F6)),
    'email': (Icons.email_rounded, MX.gold),
    'phone': (Icons.phone_rounded, Color(0xFF66BB6A)),
    'document': (Icons.description_rounded, MX.orange),
    'privacy': (Icons.privacy_tip_rounded, MX.orange),
    'help': (Icons.help_rounded, MX.orange),
    'star': (Icons.star_rounded, MX.gold),
  };

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final a = s.config.about;
    return Scaffold(
      appBar: AppBar(title: const Text('Kuhusu MixMax')),
      body: RefreshIndicator(
        color: MX.orange,
        onRefresh: () => s.refreshConfig(),
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 28), children: [
          _hero(a),
          if (a.intro.trim().isNotEmpty) ...[
            const SizedBox(height: 14),
            _card(child: _RichBody(a.intro)),
          ],
          for (final sec in a.sections) ...[
            const SizedBox(height: 14),
            _card(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (sec.title.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(children: [
                      Container(width: 4, height: 18, decoration: BoxDecoration(color: MX.orange, borderRadius: BorderRadius.circular(2))),
                      const SizedBox(width: 8),
                      Expanded(child: Text(sec.title.trim(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
                    ]),
                  ),
                if (sec.body.trim().isNotEmpty) _RichBody(sec.body),
              ]),
            ),
          ],
          if (a.links.isNotEmpty) ...[
            const SizedBox(height: 18),
            const _Label('Viungo'),
            _card(
              padding: EdgeInsets.zero,
              child: Column(children: [
                for (var i = 0; i < a.links.length; i++) ...[
                  if (i > 0) const Divider(height: 1, indent: 64, color: MX.border),
                  _linkTile(a.links[i]),
                ],
              ]),
            ),
          ],
          const SizedBox(height: 18),
          const _Label('Akaunti Yako'),
          _card(
            padding: EdgeInsets.zero,
            child: Column(children: [
              if (s.user != null) _idTile(Icons.badge_rounded, 'Namba ya Mteja', 'MX-${s.user!.id.toString().padLeft(6, '0')}'),
              if (s.user != null) const Divider(height: 1, indent: 64, color: MX.border),
              _idTile(Icons.fingerprint_rounded, 'Device ID', shortDeviceId(s.deviceId)),
            ]),
          ),
          if (a.footer.trim().isNotEmpty) ...[
            const SizedBox(height: 22),
            Text(a.footer.trim(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: MX.textDim, height: 1.4)),
          ],
        ]),
      ),
    );
  }

  Widget _hero(AboutInfo a) => Container(
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 18),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF2A1A0B), Color(0xFF17171A), Color(0xFF1F1408)],
          ),
          border: Border.all(color: MX.orange.withAlpha(90)),
          boxShadow: [BoxShadow(color: MX.orange.withAlpha(30), blurRadius: 20, offset: const Offset(0, 6))],
        ),
        child: Column(children: [
          Container(
            width: 64,
            height: 64,
            decoration: const BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [MX.orange, MX.orangeDeep])),
            child: const Icon(Icons.play_arrow_rounded, size: 42),
          ),
          const SizedBox(height: 10),
          const MixMaxLogo(size: 32),
          if (a.tagline.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(a.tagline.trim(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 13.5, color: MX.textDim)),
          ],
          const SizedBox(height: 12),
          FutureBuilder<PackageInfo>(
            future: _version,
            builder: (_, snap) => snap.hasData
                ? Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    decoration: BoxDecoration(color: const Color(0x1AFFFFFF), borderRadius: BorderRadius.circular(20)),
                    child: Text('Toleo ${snap.data!.version} (${snap.data!.buildNumber})',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  )
                : const SizedBox(height: 24),
          ),
        ]),
      );

  Widget _card({required Widget child, EdgeInsets padding = const EdgeInsets.all(16)}) => Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(color: MX.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: MX.border)),
        clipBehavior: Clip.antiAlias,
        child: child,
      );

  Widget _leading(IconData icon, Color color) => Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(color: color.withAlpha(30), borderRadius: BorderRadius.circular(11)),
        child: Icon(icon, size: 20, color: color),
      );

  Widget _linkTile(({String label, String url, String icon}) l) {
    final (icon, color) = _icons[l.icon] ?? _icons['link']!;
    final uri = Uri.tryParse(l.url);
    final sub = switch (uri?.scheme) {
      'mailto' => uri!.path,
      'tel' => uri!.path,
      _ => uri?.host.replaceFirst('www.', '') ?? l.url,
    };
    return ListTile(
      leading: _leading(icon, color),
      title: Text(l.label, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
      subtitle: sub.isEmpty ? null : Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: MX.textDim)),
      trailing: const Icon(Icons.open_in_new_rounded, size: 18, color: MX.textDim),
      onTap: () async {
        final ok = uri != null && await launchUrl(uri, mode: LaunchMode.externalApplication);
        if (!ok && mounted) showSnack(context, 'Imeshindikana kufungua');
      },
    );
  }

  Widget _idTile(IconData icon, String label, String value) => ListTile(
        leading: _leading(icon, MX.orange),
        title: Text(label, style: const TextStyle(fontSize: 12.5, color: MX.textDim)),
        subtitle: Text(value.isEmpty ? '—' : value,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white, fontFamily: 'monospace', letterSpacing: 1)),
        trailing: value.isEmpty
            ? null
            : IconButton(
                tooltip: 'Nakili',
                icon: const Icon(Icons.copy_rounded, size: 19, color: MX.orange),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: value));
                  HapticFeedback.selectionClick();
                  showSnack(context, '$label imenakiliwa');
                },
              ),
      );
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text(text.toUpperCase(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: MX.textDim, letterSpacing: 1)),
      );
}

/// Admin text: blank lines split paragraphs, lines starting with "- ", "* " or "• " are bullets.
class _RichBody extends StatelessWidget {
  const _RichBody(this.text);
  final String text;

  static final _bullet = RegExp(r'^\s*([-*•])\s+');

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(fontSize: 14, height: 1.55, color: Color(0xFFE2E2E8));
    final blocks = <Widget>[];
    final para = <String>[];
    void flush() {
      if (para.isEmpty) return;
      blocks.add(Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(para.join('\n'), style: style)));
      para.clear();
    }

    for (final line in text.trim().split('\n')) {
      if (line.trim().isEmpty) {
        flush();
      } else if (_bullet.hasMatch(line)) {
        flush();
        blocks.add(Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              margin: const EdgeInsets.only(top: 8, right: 10, left: 2),
              width: 6,
              height: 6,
              decoration: const BoxDecoration(color: MX.orange, shape: BoxShape.circle),
            ),
            Expanded(child: Text(line.replaceFirst(_bullet, ''), style: style)),
          ]),
        ));
      } else {
        para.add(line.trim());
      }
    }
    flush();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: blocks);
  }
}

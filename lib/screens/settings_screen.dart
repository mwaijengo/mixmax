import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return SafeArea(
      bottom: false,
      child: ListView(padding: const EdgeInsets.fromLTRB(14, 0, 14, 20), children: [
        _header(),
        _subscriptionCard(context, s),
        const SizedBox(height: 12),
        _Tile(
          leading: _circleIcon(Icons.play_arrow_rounded),
          title: 'Set Player',
          subtitle: s.playerMode == PlayerMode.internal ? 'MixMax Player (ndani ya app)' : 'Player ya nje (VLC, MX...)',
          trailing: const Icon(Icons.chevron_right, size: 18, color: MX.textDim),
          onTap: () => _choosePlayer(context, s),
        ),
        _Tile(
          leading: _circleIcon(Icons.high_quality_rounded),
          title: 'Ubora wa Picha',
          subtitle: '${s.quality.label} · unaweza kubadilisha ukiwa unatazama',
          trailing: const Icon(Icons.chevron_right, size: 18, color: MX.textDim),
          onTap: () => _chooseQuality(context, s),
        ),
        _Tile(
          leading: _tintedIcon(Icons.chat_rounded, const Color(0xFF25D366)),
          title: 'Msaada wa WhatsApp',
          subtitle: 'Tuwasiliane kwa msaada wowote',
          onTap: () => _open(context, Uri.parse('https://wa.me/${s.config.whatsapp.replaceAll(RegExp(r'\D'), '')}?text=${Uri.encodeComponent('Habari MixMax, naomba msaada.')}')),
        ),
        _Tile(
          leading: _tintedIcon(Icons.price_change_outlined, MX.orange),
          title: 'Badilisha Namba ya Malipo',
          subtitle: s.user?.phone == null ? 'Weka namba mpya ya malipo' : 'Sasa: ${s.user!.localPhone}',
          onTap: () => _changePhone(context, s),
        ),
        _Tile(
          leading: _tintedIcon(Icons.sync_rounded, MX.orange),
          title: 'Refresh App',
          subtitle: 'Sasisha upya programu',
          onTap: () async {
            await s.refreshAll();
            if (context.mounted) showSnack(context, s.error ?? 'Programu imesasishwa');
          },
        ),
        _Tile(
          leading: _tintedIcon(Icons.download_rounded, Colors.white),
          title: 'Update App',
          subtitle: 'Pata toleo jipya la app',
          onTap: () => checkForUpdate(context, manual: true),
        ),
        _Tile(
          leading: _tintedIcon(Icons.info_outline_rounded, MX.orange),
          title: 'Kuhusu MixMax',
          subtitle: 'Toleo, taarifa na sheria',
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AboutScreen())),
        ),
        const SizedBox(height: 4),
        Material(
          color: MX.danger,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _confirmExit(context),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(children: [
                SizedBox(
                  width: 36,
                  height: 36,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: Color(0x33000000), borderRadius: BorderRadius.all(Radius.circular(10))),
                    child: Icon(Icons.power_settings_new_rounded, size: 20),
                  ),
                ),
                SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Funga Programu', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                    Text('Toka kwenye app', style: TextStyle(fontSize: 12, color: Color(0xDDFFFFFF))),
                  ]),
                ),
                Icon(Icons.chevron_right, size: 18),
              ]),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _header() => const Padding(
        padding: EdgeInsets.fromLTRB(2, 10, 2, 10),
        child: Row(children: [
          Icon(Icons.play_arrow_rounded, color: MX.orange, size: 32),
          SizedBox(width: 4),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              MixMaxLogo(size: 26),
              SizedBox(height: 2),
              Text('Burudani Isiyoisha', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: MX.textDim)),
            ]),
          ),
          Icon(Icons.connected_tv_rounded, size: 30, color: MX.orange),
        ]),
      );

  Widget _circleIcon(IconData i) => Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(color: MX.orange, borderRadius: BorderRadius.circular(10)),
        child: Icon(i, size: 22, color: Colors.white),
      );

  Widget _tintedIcon(IconData i, Color color) => Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(color: color.withAlpha(28), borderRadius: BorderRadius.circular(10)),
        child: Icon(i, size: 20, color: color),
      );

  Widget _subscriptionCard(BuildContext context, AppState s) {
    final sub = s.subscription;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
      decoration: BoxDecoration(
        color: MX.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: MX.orange.withAlpha(180), width: 1.5),
      ),
      child: Row(children: [
        const Icon(Icons.workspace_premium_rounded, color: MX.gold, size: 28),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Hali ya Akaunti', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: MX.textDim)),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(sub?.planName ?? 'Hakuna kifurushi', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: MX.gold)),
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                sub == null ? 'Lipia upate vituo vyote' : 'Muda unaoisha: ${Fmt.date(sub.expiresAt)}',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w400, color: MX.textDim),
              ),
            ),
          ]),
        ),
        Container(width: 1, height: 42, color: MX.border, margin: const EdgeInsets.symmetric(horizontal: 8)),
        ElevatedButton.icon(
          onPressed: () => sub == null ? s.goToPayments() : _showDetails(context, s),
          icon: const Icon(Icons.calendar_month_rounded, size: 15),
          label: Text(sub == null ? 'Lipia Sasa' : 'Maelezo', style: const TextStyle(fontSize: 12)),
          style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10), minimumSize: Size.zero),
        ),
      ]),
    );
  }

  void _showDetails(BuildContext context, AppState s) {
    final sub = s.subscription!;
    final history = s.paymentHistory();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (_, scroll) => ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), children: [
          const Text('Maelezo ya Kifurushi', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          _kv('Kifurushi', sub.planName),
          _kv('Bei', 'Tsh ${Fmt.money(sub.price)}'),
          _kv('Kilianza', Fmt.date(sub.startsAt)),
          _kv('Kinaisha', Fmt.date(sub.expiresAt)),
          _kv('Siku zilizobaki', '${sub.daysLeft}'),
          const SizedBox(height: 10),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              s.goToPayments();
            },
            child: const Text('Ongeza Muda'),
          ),
          const SizedBox(height: 18),
          const Text('Historia ya Malipo', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          FutureBuilder<List<Payment>>(
            future: history,
            builder: (_, snap) {
              if (!snap.hasData) {
                return const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator(color: MX.orange)));
              }
              if (snap.data!.isEmpty) return const Text('Hakuna malipo bado', style: TextStyle(color: MX.textDim));
              return Column(children: [
                for (final p in snap.data!)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      p.isSuccess ? Icons.check_circle : (p.isPending ? Icons.schedule : Icons.cancel),
                      color: p.isSuccess ? Colors.green : (p.isPending ? MX.gold : MX.live),
                    ),
                    title: Text('Tsh ${Fmt.money(p.amount)} • ${NetworkTile.names[p.network] ?? p.network}'),
                    subtitle: Text('${p.createdAt == null ? '' : Fmt.date(p.createdAt!)} • ${p.reference}', style: const TextStyle(color: MX.textDim)),
                  ),
              ]);
            },
          ),
        ]),
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Expanded(child: Text(k, style: const TextStyle(color: MX.textDim, fontSize: 13.5))),
          Text(v, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
        ]),
      );

  void _choosePlayer(BuildContext context, AppState s) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Chagua Player', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          for (final m in PlayerMode.values)
            ListTile(
              leading: Icon(s.playerMode == m ? Icons.radio_button_checked : Icons.radio_button_off, color: MX.orange, size: 20),
              title: Text(m == PlayerMode.internal ? 'MixMax Player' : 'Player ya Nje',
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500)),
              subtitle: Text(
                m == PlayerMode.internal
                    ? 'Inapendekezwa: kufuli, ubora wa picha na alama za mechi'
                    : 'Fungua vituo kwa VLC, MX Player au nyingine',
                style: const TextStyle(fontSize: 12, color: MX.textDim),
              ),
              onTap: () {
                s.setPlayerMode(m);
                Navigator.pop(ctx);
              },
            ),
          const SizedBox(height: 10),
        ]),
      ),
    );
  }

  void _chooseQuality(BuildContext context, AppState s) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Ubora wa Picha', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 4, 24, 6),
            child: Text('Kila kituo kitaanza kwa ubora huu', textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: MX.textDim)),
          ),
          for (final q in QualityPref.values)
            ListTile(
              leading: Icon(s.quality == q ? Icons.radio_button_checked : Icons.radio_button_off, color: MX.orange, size: 20),
              title: Text(q.label, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500)),
              subtitle: Text(q.hint, style: const TextStyle(fontSize: 12, color: MX.textDim)),
              onTap: () {
                s.setQuality(q);
                Navigator.pop(ctx);
              },
            ),
          const SizedBox(height: 10),
        ]),
      ),
    );
  }

  Future<void> _changePhone(BuildContext context, AppState s) async {
    final c = TextEditingController(text: s.user?.localPhone ?? '');
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MX.surface,
        title: const Text('Namba ya Malipo'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.phone,
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]'))],
          decoration: const InputDecoration(hintText: '0754123456', prefixIcon: Icon(Icons.phone)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Ghairi', style: TextStyle(color: MX.textDim))),
          TextButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Hifadhi', style: TextStyle(color: MX.orange))),
        ],
      ),
    );
    c.dispose();
    if (value == null || !context.mounted) return;
    try {
      await s.updateProfile(phone: value);
      if (context.mounted) showSnack(context, 'Namba ya malipo imebadilishwa');
    } on ApiException catch (e) {
      if (context.mounted) showSnack(context, e.message);
    }
  }

  void _confirmExit(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MX.surface,
        title: const Text('Funga Programu?'),
        content: const Text('Una uhakika unataka kutoka kwenye MixMax?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Hapana', style: TextStyle(color: MX.textDim))),
          TextButton(onPressed: () => SystemNavigator.pop(), child: const Text('Ndiyo, Funga', style: TextStyle(color: MX.live))),
        ],
      ),
    );
  }
}

Future<void> _open(BuildContext context, Uri uri) async {
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) showSnack(context, 'Imeshindikana kufungua');
}

/// Compares installed version with backend config. With [manual] it also reports "up to date".
/// When the installed version is below `minVersion`, the dialog cannot be dismissed.
Future<void> checkForUpdate(BuildContext context, {bool manual = false}) async {
  final s = context.read<AppState>();
  final info = await PackageInfo.fromPlatform();
  final current = info.version;
  final latest = s.config.latestVersion;
  final forced = Fmt.compareVersions(current, s.config.minVersion) < 0;
  if (Fmt.compareVersions(current, latest) >= 0 && !forced) {
    if (manual && context.mounted) showSnack(context, 'Una toleo jipya zaidi ($current)');
    return;
  }
  if (!context.mounted) return;
  await showDialog(
    context: context,
    barrierDismissible: !forced,
    builder: (ctx) => PopScope(
      canPop: !forced,
      child: AlertDialog(
        backgroundColor: MX.surface,
        icon: const Icon(Icons.system_update_rounded, color: MX.orange, size: 52),
        title: Text('Toleo Jipya $latest'),
        content: Text(
          '${s.config.updateNotes}\n\n${forced ? 'Toleo hili linahitajika ili kuendelea kutumia MixMax.' : 'Una toleo $current.'}',
          textAlign: TextAlign.center,
        ),
        actions: [
          if (!forced) TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Baadaye', style: TextStyle(color: MX.textDim))),
          ElevatedButton(
            onPressed: () => launchUrl(Uri.parse(s.config.updateUrl), mode: LaunchMode.externalApplication),
            child: const Text('Pakua Sasa'),
          ),
        ],
      ),
    ),
  );
}

class _Tile extends StatelessWidget {
  const _Tile({required this.leading, required this.title, required this.subtitle, required this.onTap, this.trailing});
  final Widget leading;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: MX.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: MX.border)),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(children: [
              leading,
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
                  const SizedBox(height: 1),
                  Text(subtitle, style: const TextStyle(fontSize: 12, color: MX.textDim)),
                ]),
              ),
              trailing ?? const Icon(Icons.chevron_right, size: 18, color: MX.textDim),
            ]),
          ),
        ),
      ),
    );
  }
}

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final s = context.read<AppState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Kuhusu MixMax')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        const Center(child: MixMaxLogo(size: 36)),
        const SizedBox(height: 4),
        const Center(child: Text('Burudani Isiyoisha', style: TextStyle(fontSize: 13.5, color: MX.textDim))),
        const SizedBox(height: 8),
        FutureBuilder<PackageInfo>(
          future: PackageInfo.fromPlatform(),
          builder: (_, snap) => Center(
            child: Text(snap.hasData ? 'Toleo ${snap.data!.version} (${snap.data!.buildNumber})' : '',
                style: const TextStyle(fontSize: 12.5, color: MX.textDim)),
          ),
        ),
        const SizedBox(height: 18),
        Text(s.config.aboutText, style: const TextStyle(fontSize: 14, height: 1.5)),
        const SizedBox(height: 18),
        if (s.config.termsUrl.isNotEmpty)
          ListTile(
            leading: const Icon(Icons.description_outlined, color: MX.orange, size: 20),
            title: const Text('Vigezo na Masharti', style: TextStyle(fontSize: 14)),
            trailing: const Icon(Icons.open_in_new, size: 18),
            onTap: () => _open(context, Uri.parse(s.config.termsUrl)),
          ),
        if (s.config.privacyUrl.isNotEmpty)
          ListTile(
            leading: const Icon(Icons.privacy_tip_outlined, color: MX.orange, size: 20),
            title: const Text('Sera ya Faragha', style: TextStyle(fontSize: 14)),
            trailing: const Icon(Icons.open_in_new, size: 18),
            onTap: () => _open(context, Uri.parse(s.config.privacyUrl)),
          ),
        if (s.user != null)
          ListTile(
            leading: const Icon(Icons.badge_outlined, color: MX.orange, size: 20),
            title: const Text('Namba ya Mteja', style: TextStyle(fontSize: 14)),
            subtitle: Text('MX-${s.user!.id.toString().padLeft(6, '0')}', style: const TextStyle(fontSize: 12.5)),
          ),
      ]),
    );
  }
}

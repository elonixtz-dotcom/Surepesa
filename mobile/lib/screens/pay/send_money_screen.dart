import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../state/app_state.dart';
import '../../state/networks.dart';
import '../../state/payment_models.dart';
import '../../widgets/common.dart';
import '../bills/bill_pay_screen.dart';
import '../borderless/borderless_screen.dart';
import 'pay_form_screen.dart';
import 'pay_widgets.dart';

void openSendMoney(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SendMoneyScreen()));

/// Every way to send money from one place: another SurePesa account, any mobile network,
/// a bank account, a government (GePG) control number, and abroad when that module is on.
class SendMoneyScreen extends StatefulWidget {
  const SendMoneyScreen({super.key});

  @override
  State<SendMoneyScreen> createState() => _SendMoneyScreenState();
}

class _SendMoneyScreenState extends State<SendMoneyScreen> {
  bool _networksOpen = true;
  bool _openingGepg = false;

  void _push(Widget screen) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

  Future<void> _gepg() async {
    if (_openingGepg) return;
    setState(() => _openingGepg = true);
    try {
      final billers = await AppScope.read(context).bills.billers();
      if (!mounted) return;
      final gepg = billers.where((b) => b.code == 'GEPG').firstOrNull;
      if (gepg == null) {
        showComingSoon(context, 'GePG payments');
      } else {
        _push(BillPayScreen(biller: gepg));
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _openingGepg = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final features = AppScope.of(context).features;
    return PayScaffold(
      title: 'Send money',
      children: [
        const Text('Where is the money going?',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: SpColors.ink, letterSpacing: -0.4)),
        const SizedBox(height: 4),
        const Text('Pick a destination. We check every number before any money moves.',
            style: TextStyle(color: SpColors.inkMuted, fontSize: 13)),
        const SizedBox(height: 18),
        _Option(
          index: 0,
          icon: Icons.account_balance_wallet_rounded,
          title: 'SurePesa account',
          subtitle: 'Instant and free, to any SurePesa number',
          badge: 'Free',
          onTap: () => openPayFlow(context, PayFlow.send),
        ),
        _Option(
          index: 1,
          icon: Icons.cell_tower_rounded,
          title: 'Mobile networks',
          subtitle: 'M-Pesa, Mixx by Yas, Airtel Money, HaloPesa',
          trailing: AnimatedRotation(
            turns: _networksOpen ? 0.25 : 0,
            duration: const Duration(milliseconds: 200),
            child: const Icon(Icons.chevron_right_rounded, color: SpColors.inkMuted),
          ),
          onTap: () => setState(() => _networksOpen = !_networksOpen),
          below: AnimatedSize(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: _networksOpen ? const NetworkPicker() : const SizedBox(width: double.infinity),
          ),
        ),
        _Option(
          index: 2,
          icon: Icons.account_balance_rounded,
          title: 'Bank account',
          subtitle: 'Any Tanzanian bank, by account number',
          badge: 'Soon',
          onTap: () => showComingSoon(context, 'Bank transfers'),
        ),
        _Option(
          index: 3,
          icon: Icons.gavel_rounded,
          title: 'GePG government payment',
          subtitle: 'Pay a control number: taxes, fees, permits',
          trailing: _openingGepg ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : null,
          onTap: _gepg,
        ),
        if (features.borderless)
          _Option(
            index: 4,
            icon: Icons.public_rounded,
            title: 'Send abroad',
            subtitle: 'Kenya, Uganda and more, with the rate shown first',
            onTap: () => _push(const BorderlessScreen()),
          ),
      ],
    );
  }
}

/// One destination: a glass row with an icon chip, and optionally something opened below it.
class _Option extends StatelessWidget {
  const _Option({
    required this.index,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.badge,
    this.trailing,
    this.below,
  });

  final int index;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final String? badge;
  final Widget? trailing;
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 380 + index * 70),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(opacity: t, child: Transform.translate(offset: Offset(0, 16 * (1 - t)), child: child)),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: SpCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
                  child: Row(children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        gradient: const LinearGradient(colors: [SpColors.teal, SpColors.tealDark]),
                      ),
                      child: Icon(icon, color: Colors.white, size: 22),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Flexible(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
                          if (badge != null) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: SpColors.teal.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child:
                                  Text(badge!, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: SpColors.tealDark)),
                            ),
                          ],
                        ]),
                        const SizedBox(height: 2),
                        Text(subtitle, style: const TextStyle(fontSize: 12.5, color: SpColors.inkMuted)),
                      ]),
                    ),
                    trailing ?? const Icon(Icons.chevron_right_rounded, color: SpColors.inkMuted),
                  ]),
                ),
              ),
              if (below != null) below!,
            ],
          ),
        ),
      ),
    );
  }
}

/// The networks to pick from. Logos are placeholders until licensed artwork is added.
class NetworkPicker extends StatelessWidget {
  const NetworkPicker({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 14),
      child: Row(children: [
        for (final (i, n) in mobileNetworks.indexed)
          Expanded(
            child: Semantics(
              button: true,
              label: 'Send to ${n.wallet} on ${n.name}',
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => PayFormScreen(flow: PayFlow.mobileSend, network: n)),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0.6, end: 1),
                    duration: Duration(milliseconds: 420 + i * 80),
                    curve: Curves.elasticOut,
                    builder: (context, s, child) => Transform.scale(scale: s, child: child),
                    child: Column(children: [
                      NetworkBadge(network: n, size: 48),
                      const SizedBox(height: 8),
                      Text(n.name,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                      Text(n.wallet,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10.5, color: SpColors.inkMuted)),
                    ]),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

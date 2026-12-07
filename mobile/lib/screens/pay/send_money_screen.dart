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
        OptionTile(
          index: 0,
          icon: Icons.account_balance_wallet_rounded,
          title: 'SurePesa account',
          subtitle: 'Instant and free, to any SurePesa number',
          badge: 'Free',
          onTap: () => openPayFlow(context, PayFlow.send),
        ),
        OptionTile(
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
        OptionTile(
          index: 2,
          icon: Icons.account_balance_rounded,
          title: 'Bank account',
          subtitle: 'Any Tanzanian bank, by account number',
          badge: 'Soon',
          onTap: () => showComingSoon(context, 'Bank transfers'),
        ),
        OptionTile(
          index: 3,
          icon: Icons.gavel_rounded,
          title: 'GePG government payment',
          subtitle: 'Pay a control number: taxes, fees, permits',
          trailing: _openingGepg ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : null,
          onTap: _gepg,
        ),
        if (features.borderless)
          OptionTile(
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

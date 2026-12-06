import 'package:flutter/material.dart';

import '../state/app_state.dart';
import '../state/models.dart';
import '../core/theme.dart';
import '../state/payment_models.dart';
import '../widgets/common.dart';
import '../widgets/motion_tile.dart';
import '../widgets/solara.dart';
import 'bills_screen.dart';
import 'cards/cards_screen.dart';
import 'circles/circles_screen.dart';
import 'escrow/escrow_screen.dart';
import 'home_shell.dart';
import 'linked_accounts_screen.dart';
import 'my_qr_screen.dart';
import 'pay/scan_qr_screen.dart';
import 'pay/pay_form_screen.dart';
import 'pushbill/pushbill_list_screen.dart';
import 'borderless/borderless_screen.dart';
import 'airtime_screen.dart';

class ServicesScreen extends StatefulWidget {
  const ServicesScreen({super.key});

  @override
  State<ServicesScreen> createState() => _ServicesScreenState();
}

class _ServicesScreenState extends State<ServicesScreen> {
  final _search = TextEditingController();
  String _query = '';

  static const _groups = <_ServiceGroup>[
    _ServiceGroup('Pay and transfer', [
      _Service('Send to mobile money', Icons.send_rounded, 'Send to M-Pesa, Airtel Money and more', 'mobileSend'),
      _Service('Send to SurePesa', Icons.people_alt_rounded, 'Send to another SurePesa account', 'send'),
      _Service('Scan to pay', Icons.qr_code_scanner_rounded, 'Scan a shop, till or friend’s QR code', 'scan'),
      _Service('Pay merchant', Icons.storefront_rounded, 'Pay with a merchant code', 'merchant'),
      _Service('Receive money', Icons.call_received_rounded, 'Show your personal QR', 'receive'),
      _Service('Add money', Icons.add_card_rounded, 'Request a mobile money payment', 'deposit'),
      _Service('Withdraw', Icons.account_balance_wallet_rounded, 'Withdraw to mobile money', 'withdraw'),
      _Service('Mobile money', Icons.phone_android_rounded, 'Manage linked numbers', 'mobile'),
      _Service('PushBill', Icons.phone_forwarded_rounded, 'Ask someone to pay a merchant', 'pushbill'),
    ]),
    _ServiceGroup('Bills and services', [
      _Service('Pay bills', Icons.receipt_long_rounded, 'Utilities, government and TV', 'bills'),
      _Service('Airtime top-up', Icons.phone_iphone_rounded, 'Buy airtime for you or someone else', 'airtime'),
    ]),
    _ServiceGroup('Manage and grow', [
      _Service('Virtual cards', Icons.credit_card_rounded, 'Create and control online cards', 'cards'),
      _Service('Circles', Icons.groups_rounded, 'Track a shared savings goal', 'circles'),
      _Service('Escrow', Icons.verified_user_rounded, 'Protect a buyer and seller deal', 'escrow'),
      _Service('Cross-border', Icons.public_rounded, 'Try simulated corridor transfers', 'crossborder'),
      _Service('Exchange', Icons.currency_exchange_rounded, 'Explore simulated FX corridors', 'exchange'),
      _Service('Activity and receipts', Icons.receipt_long_rounded, 'Review transaction history', 'activity'),
    ]),
  ];

  static const _upcoming = <_Service>[
    _Service('Loans', Icons.account_balance_rounded, 'Partner credit products', 'soon'),
    _Service('Scheduled payments', Icons.event_repeat_rounded, 'Standing orders and recurring payments', 'soon'),
    _Service('Agent cash-out', Icons.atm_rounded, 'Cash out through approved partners', 'soon'),
    _Service('Partner services', Icons.widgets_rounded, 'More local services in one place', 'soon'),
  ];

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Optional modules (cards, escrow, cross-border/FX) are only listed when the API serves them.
  static bool _enabled(_Service service, AppFeatures features) => switch (service.action) {
        'cards' => features.cards,
        'escrow' => features.escrow,
        'crossborder' || 'exchange' => features.borderless,
        _ => true,
      };

  bool _matches(_Service service) =>
      _enabled(service, AppScope.of(context).features) &&
      (_query.isEmpty || '${service.title} ${service.subtitle}'.toLowerCase().contains(_query));

  void _open(_Service service) {
    switch (service.action) {
      case 'send':
        openPayFlow(context, PayFlow.send);
      case 'mobileSend':
        openPayFlow(context, PayFlow.mobileSend);
      case 'scan':
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ScanQrScreen()));
      case 'merchant':
        openPayFlow(context, PayFlow.merchant);
      case 'receive':
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MyQrScreen()));
      case 'deposit':
        openPayFlow(context, PayFlow.deposit);
      case 'withdraw':
        openPayFlow(context, PayFlow.withdraw);
      case 'mobile':
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LinkedAccountsScreen()));
      case 'pushbill':
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PushBillListScreen()));
      case 'cards':
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CardsScreen()));
      case 'circles':
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CirclesScreen()));
      case 'escrow':
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const EscrowScreen()));
      case 'crossborder':
      case 'exchange':
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const BorderlessScreen()));
      case 'activity':
        ShellNav.go(context, ShellTab.activity);
      case 'bills':
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const BillsScreen()));
      case 'airtime':
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AirtimeScreen()));
      case 'soon':
        showComingSoon(context, service.title);
    }
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups
        .map((group) => (group: group, items: group.items.where(_matches).toList()))
        .where((result) => result.items.isNotEmpty)
        .toList();
    final upcoming = _upcoming.where(_matches).toList();

    return SafeArea(
      bottom: false,
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          const SolaraHero(
            title: 'Services',
            child: Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Everyday money tools, together in one place.', style: TextStyle(color: SpColors.onNightSoft, fontSize: 13)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 120),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _search,
                  onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Search payments and services',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            onPressed: () {
                              _search.clear();
                              setState(() => _query = '');
                            },
                            icon: const Icon(Icons.close_rounded),
                          ),
                  ),
                ),
                const SizedBox(height: 22),
                for (final result in groups) ...[
                  _GroupTitle(result.group.title),
                  const SizedBox(height: 10),
                  _ServiceGrid(items: result.items, onTap: _open),
                  const SizedBox(height: 24),
                ],
                if (upcoming.isNotEmpty) ...[
                  const SectionHeader(title: 'Coming soon'),
                  const SizedBox(height: 4),
                  const Text('We will add these as partner integrations become available.',
                      style: TextStyle(fontSize: 12, color: SpColors.inkMuted)),
                  const SizedBox(height: 10),
                  SpCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (var i = 0; i < upcoming.length; i++) ...[
                          if (i > 0) const Divider(height: 1, indent: 64),
                          ListTile(
                            onTap: () => _open(upcoming[i]),
                            leading: IconChip(icon: upcoming[i].icon, color: SpColors.ink2, background: SpColors.line),
                            title: Text(upcoming[i].title),
                            subtitle: Text(upcoming[i].subtitle),
                            trailing: const StatusPill(label: 'Soon', tone: PillTone.warning),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                if (groups.isEmpty && upcoming.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 36),
                    child: Center(child: Text('No matching services. Try another search.')),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ServiceGroup {
  const _ServiceGroup(this.title, this.items);
  final String title;
  final List<_Service> items;
}

class _Service {
  const _Service(this.title, this.icon, this.subtitle, this.action);
  final String title;
  final IconData icon;
  final String subtitle;
  final String action;
}

class _ServiceGrid extends StatelessWidget {
  const _ServiceGrid({required this.items, required this.onTap});
  final List<_Service> items;
  final ValueChanged<_Service> onTap;

  /// Four across, icon over label, inside one card per group.
  @override
  Widget build(BuildContext context) => SpCard(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: GridView.builder(
          itemCount: items.length,
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 4, mainAxisExtent: 104),
          itemBuilder: (context, index) {
            final service = items[index];
            return MotionTile(
              key: ValueKey(service.action + service.title),
              index: index,
              icon: service.icon,
              label: service.title,
              motion: _motionFor(service.action),
              card: false,
              chipSize: 50,
              labelSize: 11,
              onTap: () => onTap(service),
            );
          },
        ),
      );
}

/// A group heading with a short accent bar before it.
class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Container(
            width: 4,
            height: 18,
            decoration: BoxDecoration(gradient: SpColors.brandGradient, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(width: 10),
          Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, letterSpacing: -0.2)),
        ],
      );
}

/// Each service's icon acts out what it does when tapped.
TileMotion _motionFor(String action) => switch (action) {
      'mobileSend' || 'withdraw' => TileMotion.dash,
      'send' => TileMotion.nudge,
      'scan' => TileMotion.scan,
      'merchant' || 'bills' || 'activity' => TileMotion.wiggle,
      'receive' => TileMotion.drop,
      'deposit' => TileMotion.rise,
      'mobile' || 'pushbill' || 'airtime' => TileMotion.ring,
      'crossborder' || 'exchange' => TileMotion.spin,
      _ => TileMotion.pop,
    };

import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../state/app_state.dart';
import '../state/card_models.dart';
import '../state/payment_models.dart';
import '../widgets/aurora_balance_card.dart';
import '../widgets/common.dart';
import '../widgets/motion_tile.dart';
import '../widgets/receipt_tile.dart';
import 'home_shell.dart';
import 'airtime_screen.dart';
import 'bills_screen.dart';
import 'circles/circles_screen.dart';
import 'notifications_screen.dart';
import 'pushbill/pushbill_list_screen.dart';
import 'pay/pay_form_screen.dart';
import 'pay/send_money_screen.dart';
import 'pay/scan_qr_screen.dart';
import 'verify_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final me = app.me!;

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        color: SpColors.teal,
        onRefresh: () async {
          try {
            await app.paymentMade();
          } catch (e) {
            if (context.mounted) showError(context, e);
          }
        },
        child: ListView(
          padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom), // clear the glass tab bar
          children: [
            // "Solara" hero: a dark, immersive zone — aurora glass balance card and frosted
            // quick actions — melting into the warm Ledger content below.
            Container(
              decoration: const BoxDecoration(
                gradient: SpColors.nightGradient,
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(32)),
              ),
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
              child: Column(
                children: [
                  Row(
                    children: [
                      // Profile lives behind the avatar, so the tab bar keeps room for Scan.
                      Semantics(
                        button: true,
                        label: 'Profile and settings',
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => ShellNav.go(context, ShellTab.profile),
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              InitialsAvatar(name: me.displayName, size: 42, onDark: true),
                              Positioned(
                                right: -3,
                                bottom: -3,
                                child: Container(
                                  padding: const EdgeInsets.all(3),
                                  decoration: BoxDecoration(
                                    color: SpColors.night,
                                    shape: BoxShape.circle,
                                    border: Border.all(color: SpColors.glassBorder),
                                  ),
                                  child: const Icon(Icons.settings_rounded, size: 11, color: SpColors.tealLight),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(greetingFor(DateTime.now()), style: const TextStyle(fontSize: 13, color: Color(0xB3FFE6D6))),
                            Text(me.displayName, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Colors.white)),
                          ],
                        ),
                      ),
                      CircleIconButton(
                        icon: Icons.notifications_none_rounded,
                        tooltip: 'Notifications',
                        onDark: true,
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const NotificationsScreen())),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  AuroraBalanceCard(me: me, wallet: me.walletIn('TZS')),
                  const SizedBox(height: 14),
                  const _QuickActions(),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
              child: Column(
                children: [
                  if (!me.isVerified) ...[
                    _VerifyBanner(kycStatus: me.kycStatus),
                    const SizedBox(height: 14),
                  ],
                  const _Shortcuts(),
                  const SizedBox(height: 14),
                  if (AppScope.of(context).features.cards) const _CardStrip(),
                  const _RecentActivity(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions();

  @override
  Widget build(BuildContext context) {
    const actions = [
      (Icons.north_east_rounded, 'Send', PayFlow.mobileSend, TileMotion.nudge),
      (Icons.qr_code_scanner_rounded, 'Pay', PayFlow.merchant, TileMotion.scan),
      (Icons.add_rounded, 'Add money', PayFlow.deposit, TileMotion.rise),
      (Icons.account_balance_outlined, 'Withdraw', PayFlow.withdraw, TileMotion.sink),
    ];
    return Row(
      children: [
        for (final (i, (icon, label, flow, motion)) in actions.indexed)
          Expanded(
            child: MotionTile(
              index: i,
              icon: icon,
              label: label,
              motion: motion,
              card: false,
              dark: true,
              featured: i == 0,
              chipSize: 50,
              labelSize: 12,
              maxLines: 1,
              onTap: () => switch (flow) {
                // Send opens every way to send; Pay opens the camera, the quickest way to pay a shop.
                PayFlow.mobileSend => openSendMoney(context),
                PayFlow.merchant => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ScanQrScreen())),
                _ => openPayFlow(context, flow),
              },
            ),
          ),
      ],
    );
  }
}

/// Local payments beyond the four money moves: bills, PushBill, Circles and airtime.
class _Shortcuts extends StatelessWidget {
  const _Shortcuts();

  @override
  Widget build(BuildContext context) {
    final items = <(IconData, String, TileMotion, Widget Function())>[
      (Icons.receipt_long_rounded, 'Pay bills', TileMotion.wiggle, () => const BillsScreen()),
      (Icons.call_split_rounded, 'PushBill', TileMotion.ring, () => const PushBillListScreen()),
      (Icons.groups_rounded, 'Circles', TileMotion.pop, () => const CirclesScreen()),
      (Icons.phone_iphone_rounded, 'Airtime', TileMotion.ring, () => const AirtimeScreen()),
    ];
    return SpCard(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      child: Row(
        children: [
          for (final (i, (icon, label, motion, screen)) in items.indexed)
            Expanded(
              child: MotionTile(
                index: i + 4, // after the four money moves above
                icon: icon,
                label: label,
                motion: motion,
                card: false,
                chipSize: 44,
                labelSize: 12,
                maxLines: 1,
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen())),
              ),
            ),
        ],
      ),
    );
  }
}

class _VerifyBanner extends StatelessWidget {
  const _VerifyBanner({required this.kycStatus});

  final String kycStatus;

  @override
  Widget build(BuildContext context) {
    final pending = kycStatus == 'PENDING';
    return SpCard(
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const VerifyScreen())),
      child: Row(
        children: [
          IconChip(
            icon: pending ? Icons.schedule_rounded : Icons.badge_outlined,
            color: pending ? SpColors.warning : SpColors.teal,
            background: pending ? SpColors.warningSoft : SpColors.mint,
            size: 42,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(pending ? 'Verification in review' : 'Verify your identity',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                const SizedBox(height: 2),
                Text(
                  pending ? 'We review within one working day.' : 'Needed before you can send money.',
                  style: const TextStyle(color: SpColors.inkMuted, fontSize: 12),
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, color: SpColors.inkMuted),
        ],
      ),
    );
  }
}

/// The customer's first open virtual card, if any; opens the Cards tab.
class _CardStrip extends StatefulWidget {
  const _CardStrip();

  @override
  State<_CardStrip> createState() => _CardStripState();
}

class _CardStripState extends State<_CardStrip> {
  VirtualCard? _card;
  int? _version;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final version = AppScope.of(context).activityVersion;
    if (version != _version) {
      _version = version;
      Future.microtask(_load);
    }
  }

  Future<void> _load() async {
    try {
      final (cards, _) = await AppScope.read(context).cards.list();
      final open = cards.where((c) => c.isOpen).toList();
      if (mounted) setState(() => _card = open.isEmpty ? null : open.first);
    } catch (_) {
      // Optional on Home.
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _card;
    if (c == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: SpCard(
        padding: const EdgeInsets.all(14),
        onTap: () => ShellNav.go(context, ShellTab.cards),
        child: Row(
          children: [
            // A small rendering of the card itself: same espresso face and brand glow.
            Container(
              width: 56,
              height: 36,
              padding: const EdgeInsets.fromLTRB(6, 5, 6, 4),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF5A2410), Color(0xFF1D0E06)],
                ),
                borderRadius: BorderRadius.circular(7),
                boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 6, offset: Offset(0, 2))],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      width: 9,
                      height: 7,
                      decoration: BoxDecoration(color: const Color(0xFFE8C27A), borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  const Spacer(),
                  const Text('VISA',
                      textAlign: TextAlign.right,
                      style: TextStyle(color: Colors.white, fontSize: 8, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic)),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${c.nickname} · ${c.masked}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                  Text(c.isFrozen ? 'Frozen' : 'Card balance ${compactMoney(c.balance.formatted)}',
                      style: TextStyle(fontSize: 12, color: c.isFrozen ? SpColors.info : SpColors.inkMuted)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: SpColors.inkMuted),
          ],
        ),
      ),
    );
  }
}

/// The latest few receipts; reloads whenever money moves.
class _RecentActivity extends StatefulWidget {
  const _RecentActivity();

  @override
  State<_RecentActivity> createState() => _RecentActivityState();
}

class _RecentActivityState extends State<_RecentActivity> {
  List<Receipt>? _items;
  int? _version;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final version = AppScope.of(context).activityVersion;
    if (version != _version) {
      _version = version;
      Future.microtask(_load);
    }
  }

  Future<void> _load() async {
    try {
      final page = await AppScope.read(context).payments.history(limit: 4);
      if (mounted) setState(() => _items = page.items);
    } catch (_) {
      // Home still works without it; Activity shows the error.
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return SpCard(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 6, 0),
            child: SectionHeader(title: 'Recent activity', action: 'See all', onAction: () => ShellNav.go(context, ShellTab.activity)),
          ),
          if (items == null)
            const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
          else if (items.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 20),
              child: Text('No activity yet. Add money or receive a payment to get started.',
                  style: TextStyle(color: SpColors.inkMuted, fontSize: 13)),
            )
          else
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const Divider(indent: 66, endIndent: 16),
              ReceiptTile(receipt: items[i], dense: true),
            ],
        ],
      ),
    );
  }
}

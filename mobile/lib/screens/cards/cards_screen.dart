import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../services/api_client.dart';
import '../../state/app_state.dart';
import '../../state/card_models.dart';
import '../../widgets/common.dart';
import '../../widgets/solara.dart';
import '../../widgets/card_back.dart';
import '../../widgets/card_palette.dart';
import '../../widgets/card_stage.dart';
import '../../widgets/virtual_card_face.dart';
import '../pay/pay_widgets.dart';
import 'card_detail_screen.dart';
import 'create_card_screen.dart';

/// "My cards": every virtual card, newest first, with a way to create one.
class CardsScreen extends StatefulWidget {
  const CardsScreen({super.key, this.asTab = false});

  /// Shown as a main tab: the shared tab header instead of a back-arrow page.
  final bool asTab;

  @override
  State<CardsScreen> createState() => _CardsScreenState();
}

class _CardsScreenState extends State<CardsScreen> {
  List<VirtualCard>? _cards;
  int _max = 3;
  String? _error;

  /// Which way up each card is (tap a card to turn it over).
  final _flipped = <String, ValueNotifier<bool>>{};
  ValueNotifier<bool> _side(String id) => _flipped.putIfAbsent(id, () => ValueNotifier(false));

  @override
  void dispose() {
    for (final n in _flipped.values) {
      n.dispose();
    }
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final (cards, max) = await AppScope.read(context).cards.list();
      if (mounted) {
        setState(() {
          _cards = cards;
          _max = max;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final cards = _cards;
    final open = cards?.where((c) => c.isOpen || c.status == 'REQUESTED').length ?? 0;
    final canCreate = cards != null && open < _max;
    final create = cards == null
        ? null
        : FilledButton.icon(
            onPressed: canCreate ? () => _open(const CreateCardScreen()) : null,
            icon: const Icon(Icons.add_card_rounded),
            label: Text(canCreate ? 'Create a virtual card' : 'You have $_max cards (the maximum)'),
          );
    final content = <Widget>[
      if (_error != null) NoticeBox(text: _error!, warning: true),
      if (cards == null && _error == null) const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())),
      if (cards != null && cards.isEmpty) const _Empty(),
      if (cards != null)
        for (final c in cards)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  button: true,
                  label: '${c.nickname}, card ending ${c.last4}. Turn the card over',
                  child: GestureDetector(
                    onTap: () => _side(c.id).value = !_side(c.id).value,
                    child: CardStage(
                      muted: c.isClosed || c.status == 'FAILED',
                      glow: CardPalette.of(c.colour).lights[0],
                      child: FlipCard(
                        flipped: _side(c.id),
                        front: VirtualCardFace(card: c),
                        back: CardBack(
                          card: c,
                          holderName: AppScope.of(context).me?.displayName ?? '',
                          phone: AppScope.of(context).me?.phoneNumber,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                const Text('Tap the card to turn it over',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: SpColors.inkMuted)),
                const SizedBox(height: 6),
                Semantics(
                  button: true,
                  label: '${c.nickname} details, balance ${c.balance.formatted}',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _open(CardDetailScreen(cardId: c.id)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(children: [
                        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Text('Card balance', style: TextStyle(fontSize: 12, color: SpColors.inkMuted)),
                          Text(c.isClosed ? '—' : compactMoney(c.balance.formatted), style: moneyStyle(size: 16)),
                        ]),
                        const Spacer(),
                        StatusPill(
                          label: c.isFrozen
                              ? 'Frozen'
                              : c.isClosed
                                  ? 'Closed'
                                  : c.status == 'REQUESTED'
                                      ? 'Being issued'
                                      : c.isOpen
                                          ? 'Active'
                                          : 'Failed',
                          tone: c.isFrozen
                              ? PillTone.info
                              : c.isClosed
                                  ? PillTone.neutral
                                  : c.status == 'REQUESTED'
                                      ? PillTone.warning
                                      : c.isOpen
                                          ? PillTone.positive
                                          : PillTone.negative,
                        ),
                        const SizedBox(width: 4),
                        const Icon(Icons.chevron_right_rounded, color: SpColors.inkMuted),
                      ]),
                    ),
                  ),
                ),
              ],
            ),
          ),
    ];

    if (!widget.asTab) return PayScaffold(title: 'Cards', bottom: create, children: content);
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Expanded(
            child: RefreshIndicator(
              color: SpColors.teal,
              onRefresh: _load,
              child: ListView(
                padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom), // clear the glass tab bar
                children: [
                  SolaraHero(
                    title: 'Cards',
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'Virtual Visa cards for paying online, loaded from your wallet.',
                        style: TextStyle(color: SpColors.onNight.withValues(alpha: 0.72), fontSize: 14),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: content),
                  ),
                ],
              ),
            ),
          ),
          if (create != null) Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 12), child: create),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(children: [
          const IconChip(icon: Icons.credit_card_rounded, size: 64),
          const SizedBox(height: 12),
          Text('Pay online with a virtual Visa', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          const Text(
            'Create a card in seconds, load it from your SurePesa balance, and use it for Netflix, Spotify, shopping and subscriptions. Freeze it any time.',
            textAlign: TextAlign.center,
            style: TextStyle(color: SpColors.ink2, height: 1.5),
          ),
        ]),
      );
}

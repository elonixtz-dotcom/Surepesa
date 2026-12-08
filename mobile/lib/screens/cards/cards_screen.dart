import 'package:flutter/gestures.dart';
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

  /// Cards sit side by side, like pages of apps on a phone: swipe between them, with the
  /// neighbours peeking in at the edges.
  final _pages = PageController(viewportFraction: 0.86);
  final _single = PageController();
  int _page = 0;

  @override
  void dispose() {
    _pages.dispose();
    _single.dispose();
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

  Widget _carousel(List<VirtualCard> cards) {
    return LayoutBuilder(builder: (context, box) {
      // One card takes the full width; several sit side by side with the neighbours peeking in.
      final single = cards.length == 1;
      final pageWidth = single ? box.maxWidth : box.maxWidth * 0.86 - 12;
      final cardWidth = (pageWidth - 48).clamp(0.0, 340.0);
      final height = cardWidth / 1.586 + 150;
      return SizedBox(
        height: height,
        child: PageView.builder(
          controller: single ? _single : _pages,
          // Swipe with a mouse or trackpad too, not only a finger.
          scrollBehavior: ScrollConfiguration.of(context).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
          clipBehavior: Clip.none, // let the neighbours show past the page padding
          itemCount: cards.length,
          onPageChanged: (i) => setState(() => _page = i),
          itemBuilder: (context, i) {
            final c = cards[i];
            return AnimatedBuilder(
              animation: _pages,
              builder: (context, child) {
                // How far this card is from the centre: 0 in focus, 1 one page away.
                final pos = _pages.hasClients && _pages.position.haveDimensions ? (_pages.page ?? 0) : _page.toDouble();
                final d = (pos - i).abs().clamp(0.0, 1.0);
                return Opacity(
                  opacity: 1 - d * 0.45,
                  child: Transform.scale(scale: 1 - d * 0.1, child: child),
                );
              },
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: single ? 0 : 6),
                child: Semantics(
                  button: true,
                  label: '${c.nickname}, card ending ${c.last4}, ${i + 1} of ${cards.length}. Turn the card over',
                  child: GestureDetector(
                    onTap: () {
                      if (i != _page) {
                        _pages.animateToPage(i, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
                      } else {
                        _side(c.id).value = !_side(c.id).value;
                      }
                    },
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
              ),
            );
          },
        ),
      );
    });
  }

  /// Balance, status and the way into the card's details, for the card in focus.
  Widget _details(VirtualCard c) {
    return Semantics(
      button: true,
      label: '${c.nickname} details, balance ${c.balance.formatted}',
      child: SpCard(
        onTap: () => _open(CardDetailScreen(cardId: c.id)),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c.nickname, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(c.isClosed ? '—' : compactMoney(c.balance.formatted), style: moneyStyle(size: 18)),
              const Text('Card balance', style: TextStyle(fontSize: 12, color: SpColors.inkMuted)),
            ]),
          ),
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
    );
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
      if (cards != null && cards.isNotEmpty) ...[
        _carousel(cards),
        const SizedBox(height: 10),
        _Dots(count: cards.length, page: _page.clamp(0, cards.length - 1)),
        const SizedBox(height: 6),
        Text(cards.length > 1 ? 'Swipe to see your other cards. Tap a card to turn it over.' : 'Tap the card to turn it over',
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: SpColors.inkMuted)),
        const SizedBox(height: 10),
        _details(cards[_page.clamp(0, cards.length - 1)]),
      ],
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
                padding: EdgeInsets.only(bottom: create == null ? MediaQuery.paddingOf(context).bottom : 0), // clear the glass tab bar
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
          // Above the glass tab bar, which the page extends under.
          if (create != null) Padding(padding: EdgeInsets.fromLTRB(20, 0, 20, 12 + MediaQuery.paddingOf(context).bottom), child: create),
        ],
      ),
    );
  }
}

/// Which card is in focus: a short pill for the current one, dots for the rest.
class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.page});

  final int count;
  final int page;

  @override
  Widget build(BuildContext context) {
    if (count < 2) return const SizedBox.shrink();
    return ExcludeSemantics(
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        for (var i = 0; i < count; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: i == page ? 20 : 7,
            height: 7,
            decoration: BoxDecoration(
              color: i == page ? SpColors.teal : SpColors.inkMuted.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
      ]),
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

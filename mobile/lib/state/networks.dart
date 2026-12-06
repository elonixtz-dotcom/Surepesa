import 'package:flutter/material.dart';

/// Tanzanian mobile networks and their money services. The ids are the API's provider codes.
/// Logos are placeholders (a coloured badge with an initial) until licensed artwork is added
/// under assets/networks/.
class MobileNetwork {
  const MobileNetwork(this.id, this.name, this.wallet, this.initial, this.color, this.prefixes);

  final String id;
  final String name;
  final String wallet;
  final String initial;
  final Color color;

  /// The two digits after +255 that numbers on this network start with.
  final List<String> prefixes;
}

const mobileNetworks = <MobileNetwork>[
  MobileNetwork('MPESA_TZ', 'Vodacom', 'M-Pesa', 'V', Color(0xFFE60000), ['74', '75', '76']),
  MobileNetwork('YAS_TZ', 'Yas (Tigo)', 'Mixx by Yas', 'Y', Color(0xFF1B3A8A), ['65', '67', '71', '77']),
  MobileNetwork('AIRTEL_TZ', 'Airtel', 'Airtel Money', 'A', Color(0xFFB0102A), ['68', '69', '78']),
  MobileNetwork('HALOPESA', 'Halotel', 'HaloPesa', 'H', Color(0xFFF08A00), ['61', '62']),
];

/// The network a +255 number belongs to, from its prefix; null when it is not one we know.
MobileNetwork? networkForPhone(String e164) {
  final d = e164.replaceAll(RegExp(r'\D'), '');
  if (!d.startsWith('255') || d.length < 5) return null;
  final prefix = d.substring(3, 5);
  for (final n in mobileNetworks) {
    if (n.prefixes.contains(prefix)) return n;
  }
  return null;
}

/// The placeholder logo: the network's colour with its initial.
class NetworkBadge extends StatelessWidget {
  const NetworkBadge({super.key, required this.network, this.size = 44});

  final MobileNetwork network;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color.lerp(network.color, Colors.white, 0.18)!, network.color],
          ),
          border: Border.all(color: Colors.white, width: 2),
          boxShadow: [BoxShadow(color: network.color.withValues(alpha: 0.35), blurRadius: 10, offset: const Offset(0, 4))],
        ),
        child: Text(network.initial, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: size * 0.42)),
      );
}

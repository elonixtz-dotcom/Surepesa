import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../services/device_integrity.dart';
import '../widgets/common.dart';

/// Shown instead of the whole app while the device is not safe for payments. There is no way
/// past it except fixing the device: it replaces the app's home and has nothing to go back to.
class DeviceBlockedScreen extends StatelessWidget {
  const DeviceBlockedScreen({super.key, required this.risks, required this.onCheckAgain, this.checking = false});

  final List<DeviceRisk> risks;
  final VoidCallback onCheckAgain;
  final bool checking;

  bool get _android => defaultTargetPlatform == TargetPlatform.android;
  bool get _devSettings => risks.contains(DeviceRisk.developerOptions) || risks.contains(DeviceRisk.usbDebugging);

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: GradientBackground(
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 48, 24, 32),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Center(child: SurePesaLogo(size: 30)),
                const SizedBox(height: 40),
                const Center(child: IconChip(icon: Icons.gpp_bad_rounded, size: 64)),
                const SizedBox(height: 20),
                const Text(
                  'SurePesa can’t run on this phone right now',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: SpColors.ink),
                ),
                const SizedBox(height: 10),
                const Text(
                  'To keep your money safe, SurePesa only opens on a phone that other apps or a connected '
                  'computer can’t control.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: SpColors.ink2),
                ),
                const SizedBox(height: 24),
                SpCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    for (final r in risks)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(children: [
                          const Icon(Icons.error_outline_rounded, color: SpColors.teal, size: 20),
                          const SizedBox(width: 10),
                          Expanded(child: Text(r.label, style: const TextStyle(fontWeight: FontWeight.w700))),
                        ]),
                      ),
                  ]),
                ),
                const SizedBox(height: 16),
                Text(_howToFix(), style: const TextStyle(color: SpColors.ink2, height: 1.4)),
                const SizedBox(height: 28),
                if (_devSettings)
                  FilledButton.icon(
                    onPressed: DeviceIntegrity.openSettings,
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    icon: const Icon(Icons.settings_rounded),
                    label: Text(_android ? 'Open Developer options' : 'Open Settings'),
                  ),
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: checking ? null : onCheckAgain,
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  child: Text(checking ? 'Checking…' : 'I’ve fixed it, check again'),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  String _howToFix() {
    if (_devSettings) {
      return 'Turn off Developer options: open Settings, then System (or Additional settings), then '
          'Developer options, and switch it off at the top. This also turns off USB debugging. '
          'Then come back to SurePesa.';
    }
    if (risks.contains(DeviceRisk.jailbroken)) {
      return 'SurePesa does not run on jailbroken iPhones. Restore the iPhone to standard iOS to use it.';
    }
    return 'Close SurePesa, disconnect any debugging tools, and open it again.';
  }
}

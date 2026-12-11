import 'package:flutter/material.dart';
import 'core/theme.dart';
import 'operations/workspace.dart';
import 'operations/preview.dart';
import 'widgets/common.dart';
import 'widgets/intro_splash.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const OperationsPreviewApp());
}

class OperationsPreviewApp extends StatefulWidget {
  const OperationsPreviewApp({super.key});
  @override
  State<OperationsPreviewApp> createState() => _OperationsPreviewAppState();
}

class _OperationsPreviewAppState extends State<OperationsPreviewApp> {
  bool _introFinished = false;
  WorkspaceType? _workspace;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'SurePesa',
    debugShowCheckedModeBanner: false,
    theme: buildTheme(),
    home: !_introFinished
      ? IntroSplash(onFinished: () {
          if (mounted) setState(() => _introFinished = true);
        })
      : _workspace == null
        ? _Welcome(onChoose: (value) => setState(() => _workspace = value))
        : OperationsWorkspace(workspace: _workspace!),
  );
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.onChoose});
  final ValueChanged<WorkspaceType> onChoose;
  @override
  Widget build(BuildContext context) => GradientBackground(child: Scaffold(
    body: SafeArea(child: Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: ListView(padding: const EdgeInsets.fromLTRB(24, 44, 24, 24), children: [
        const SurePesaLogo(size: 30),
        const SizedBox(height: 36),
        Text('Welcome to SurePesa', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 12),
        const Text('All your business payments and agency operations in one place.', style: TextStyle(color: SpColors.ink2, fontSize: 16, height: 1.5)),
        const SizedBox(height: 32),
        SpCard(onTap: () => onChoose(WorkspaceType.business), child: const ListTile(
          leading: Icon(Icons.storefront_rounded), title: Text('I run a business'),
          subtitle: Text('Payment requests, collections and connected financial services'),
          trailing: Icon(Icons.chevron_right_rounded),
        )),
        const SizedBox(height: 14),
        SpCard(onTap: () => onChoose(WorkspaceType.wakala), child: const ListTile(
          leading: Icon(Icons.point_of_sale_rounded), title: Text('I am a Wakala'),
          subtitle: Text('Cash services, float, bills and agency operations'),
          trailing: Icon(Icons.chevron_right_rounded),
        )),
        const SizedBox(height: 14),
        SpCard(onTap: () => onChoose(WorkspaceType.both), child: const ListTile(
          leading: Icon(Icons.dashboard_rounded), title: Text('I do both'),
          subtitle: Text('Separate Business and Wakala workspaces in one app'),
          trailing: Icon(Icons.chevron_right_rounded),
        )),
        const SizedBox(height: 24),
        const Text('SANDBOX PREVIEW. Choose a sample workspace. Real registration, sign-in and provider authorization are not connected; do not enter real credentials.',
          style: TextStyle(color: SpColors.warning, fontSize: 13, height: 1.4)),
      ]),
    ))),
  ));
}

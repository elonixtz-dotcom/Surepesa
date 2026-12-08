import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/config.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../services/contacts/contact_picker.dart';
import '../state/app_state.dart';

/// A contact with a Tanzanian mobile number, ready to pay or request from.
class ContactChoice {
  const ContactChoice(this.name, this.phone);

  final String name;

  /// +2557XXXXXXXX or +2556XXXXXXXX.
  final String phone;
}

const _consentKey = 'contacts_consent_v1';
const _storage = FlutterSecureStorage();

/// Lets the customer pick someone from their phone contacts, after asking once in SurePesa's
/// own words. Only the contact they pick is read, and it stays on the phone: nothing is uploaded.
/// Returns null if they decline, cancel, or the contact has no Tanzanian mobile number.
Future<ContactChoice?> chooseFromContacts(BuildContext context) async {
  final consented = await _storage.read(key: _consentKey) == 'yes';
  if (!consented) {
    if (!context.mounted) return null;
    final allow = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, builder: (_) => const _ConsentSheet());
    if (allow != true) return null;
    await _storage.write(key: _consentKey, value: 'yes');
  }
  if (!context.mounted) return null;

  PickedContact? picked;
  if (AppConfig.demo && !contactPickerSupported) {
    picked = await showModalBottomSheet<PickedContact>(context: context, isScrollControlled: true, builder: (_) => const _DemoContacts());
  } else if (contactPickerSupported) {
    try {
      picked = await AppScope.read(context).whileAway(pickContact);
    } catch (_) {
      picked = null; // the user closed the picker or the browser refused
    }
  } else {
    await showModalBottomSheet<void>(context: context, builder: (_) => const _Unsupported());
    return null;
  }
  if (picked == null || !context.mounted) return null;

  final numbers = picked.phones.map(toE164).where(isTzMobile).toSet().toList();
  if (numbers.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${picked.name.isEmpty ? 'This contact' : picked.name} has no Tanzanian mobile number.')),
    );
    return null;
  }
  var phone = numbers.first;
  if (numbers.length > 1) {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(picked!.name, style: const TextStyle(fontWeight: FontWeight.w800)), subtitle: const Text('Which number?')),
          for (final n in numbers)
            ListTile(leading: const Icon(Icons.phone_iphone_rounded), title: Text(n), onTap: () => Navigator.pop(context, n)),
        ]),
      ),
    );
    if (chosen == null) return null;
    phone = chosen;
  }
  return ContactChoice(picked.name.trim().isEmpty ? phone : picked.name.trim(), phone);
}

class _ConsentSheet extends StatelessWidget {
  const _ConsentSheet();

  @override
  Widget build(BuildContext context) {
    Widget point(IconData icon, String text) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 20, color: SpColors.positive),
            const SizedBox(width: 12),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 14, height: 1.35))),
          ]),
        );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Center(
            child: Container(
              width: 72,
              height: 72,
              decoration: const BoxDecoration(shape: BoxShape.circle, gradient: SpColors.brandGradient),
              child: const Icon(Icons.contacts_rounded, color: Colors.white, size: 34),
            ),
          ),
          const SizedBox(height: 16),
          const Text('Allow SurePesa to use your contacts?',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: SpColors.ink)),
          const SizedBox(height: 6),
          const Text('Send money, PushBill requests and Circle invites without typing numbers.',
              textAlign: TextAlign.center, style: TextStyle(color: SpColors.inkMuted)),
          const SizedBox(height: 20),
          point(Icons.touch_app_rounded, 'You pick one person at a time. SurePesa only sees the contact you choose.'),
          point(Icons.cloud_off_rounded, 'Your address book is never uploaded or stored by SurePesa.'),
          point(Icons.settings_rounded, 'You can turn this off any time in your phone settings.'),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: const Text('Allow access to contacts'),
          ),
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not now')),
        ]),
      ),
    );
  }
}

class _Unsupported extends StatelessWidget {
  const _Unsupported();

  @override
  Widget build(BuildContext context) => const SafeArea(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.contacts_outlined, size: 40, color: SpColors.inkMuted),
            SizedBox(height: 12),
            Text('Contacts are not available here', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
            SizedBox(height: 6),
            Text('This browser cannot share contacts. Open SurePesa in Chrome on your Android phone, or type the number.',
                textAlign: TextAlign.center, style: TextStyle(color: SpColors.inkMuted)),
          ]),
        ),
      );
}

/// Demo mode on a computer: a few synthetic contacts in place of the phone's picker.
class _DemoContacts extends StatelessWidget {
  const _DemoContacts();

  static const _people = [
    PickedContact(name: 'Baba (Dad)', phones: ['0712 345 610']),
    PickedContact(name: 'Mama (Mum)', phones: ['+255 754 000 221']),
    PickedContact(name: 'Kaka Juma', phones: ['0683 220 114', '0765 000 314']),
    PickedContact(name: 'Dada Neema', phones: ['0621 880 402']),
    PickedContact(name: 'Office landline', phones: ['022 211 0000']),
  ];

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const ListTile(
            title: Text('Choose a contact', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('Demo contacts (on a phone this is your own contacts list)'),
          ),
          for (final p in _people)
            ListTile(
              leading: CircleAvatar(child: Text(p.name[0])),
              title: Text(p.name),
              subtitle: Text(p.phones.join(' · ')),
              onTap: () => Navigator.pop(context, p),
            ),
        ]),
      );
}

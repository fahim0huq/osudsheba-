import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/services/mock_data_service.dart';
import '../../../../core/services/phone_link_service.dart';

/// Top of the subscribe screen: for people who already subscribed on the website, by SMS or
/// by USSD. Verifying the number links that subscription to this account, with no new charge.
class VerifyNumberCard extends ConsumerWidget {
  const VerifyNumberCard({super.key, required this.onVerified});

  /// Called after the number was added to the account; the screen then re-checks the plan.
  final ValueChanged<String> onVerified;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bn = ref.watch(appSettingsProvider).language == 'bn';
    return Material(
      color: AppColors.primaryLight,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppColors.softGreen),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Row(children: [
          const Icon(Icons.verified_user_rounded, color: AppColors.primary, size: 28),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(bn ? 'আগেই সাবস্ক্রাইব করেছেন?' : 'Already subscribed?',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.primaryDark)),
              const SizedBox(height: 2),
              Text(
                bn
                    ? 'ওয়েবসাইট, SMS বা USSD-তে করলে নম্বরটি যাচাই করুন। নতুন করে টাকা কাটবে না।'
                    : 'On the website, by SMS or USSD? Verify your number. No new charge.',
                style: const TextStyle(fontSize: 13.5, height: 1.3, color: AppColors.textSecondary),
              ),
            ]),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: () async {
              final phone = await showVerifyNumberSheet(context);
              if (phone != null) onVerified(phone);
            },
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primary,
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 14),
            ),
            child: Text(bn ? 'যাচাই করুন' : 'Verify', style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ]),
      ),
    );
  }
}

/// Asks for the number, texts a code and adds the verified number to the account. Returns the
/// number once it is added, or null if the person closed the sheet.
Future<String?> showVerifyNumberSheet(BuildContext context, {String initialPhone = ''}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: _VerifyNumberSheet(initialPhone: initialPhone),
    ),
  );
}

class _VerifyNumberSheet extends ConsumerStatefulWidget {
  const _VerifyNumberSheet({required this.initialPhone});
  final String initialPhone;

  @override
  ConsumerState<_VerifyNumberSheet> createState() => _VerifyNumberSheetState();
}

class _VerifyNumberSheetState extends ConsumerState<_VerifyNumberSheet> {
  late final _phone = TextEditingController(text: widget.initialPhone);
  final _code = TextEditingController();
  bool _codeSent = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  String _message(PhoneLinkError reason, bool bn) => switch (reason) {
        PhoneLinkError.invalidNumber =>
          bn ? 'রবি (০১৮) বা এয়ারটেল (০১৬) নম্বর দিন।' : 'Enter a Robi (018) or Airtel (016) number.',
        PhoneLinkError.wrongCode => bn ? 'কোডটি ভুল বা পুরনো। আবার চেষ্টা করুন।' : 'Wrong or expired code. Try again.',
        PhoneLinkError.usedByAnotherAccount => bn
            ? 'এই নম্বর দিয়ে আরেকটি অ্যাকাউন্ট আছে। লগআউট করে "ফোন নম্বর দিয়ে লগইন" করুন।'
            : 'This number already has its own account. Log out and sign in with this phone number instead.',
        PhoneLinkError.tooManyTries =>
          bn ? 'অনেকবার চেষ্টা হয়েছে। কিছুক্ষণ পরে আবার করুন।' : 'Too many tries. Please wait and try again.',
        PhoneLinkError.network => bn ? 'ইন্টারনেট সংযোগ দেখুন।' : 'Check your internet connection.',
        PhoneLinkError.other => bn ? 'যাচাই করা যায়নি। আবার চেষ্টা করুন।' : 'Could not verify. Please try again.',
      };

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on PhoneLinkException catch (e) {
      if (mounted) setState(() => _error = _message(e.reason, ref.read(appSettingsProvider).language == 'bn'));
    } catch (_) {
      if (mounted) setState(() => _error = _message(PhoneLinkError.other, ref.read(appSettingsProvider).language == 'bn'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() => _run(() async {
        final linked = await ref.read(phoneLinkServiceProvider).sendCode(_phone.text);
        if (!mounted) return;
        if (linked) {
          Navigator.of(context).pop(_phone.text.trim()); // Android read the SMS itself
        } else {
          setState(() => _codeSent = true);
        }
      });

  Future<void> _confirm() => _run(() async {
        await ref.read(phoneLinkServiceProvider).confirmCode(_code.text);
        if (mounted) Navigator.of(context).pop(_phone.text.trim());
      });

  @override
  Widget build(BuildContext context) {
    final bn = ref.watch(appSettingsProvider).language == 'bn';
    final field = InputDecoration(
      filled: true,
      fillColor: AppColors.surface,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
    );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(bn ? 'আপনার নম্বর যাচাই করুন' : 'Verify your number',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Text(
            bn
                ? 'যে নম্বরে সাবস্ক্রাইব করেছেন সেটি দিন। ওই নম্বরে একটি কোড SMS করা হবে।'
                : 'Enter the number you subscribed with. A code will be texted to it.',
            style: const TextStyle(fontSize: 15, color: AppColors.textSecondary, height: 1.35),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _phone,
            enabled: !_codeSent && !_busy,
            keyboardType: TextInputType.phone,
            style: const TextStyle(fontSize: 18),
            decoration: field.copyWith(hintText: '01XXXXXXXXX', prefixIcon: const Icon(Icons.phone_rounded)),
          ),
          if (_codeSent) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _code,
              enabled: !_busy,
              autofocus: true,
              keyboardType: TextInputType.number,
              maxLength: 6,
              style: const TextStyle(fontSize: 22, letterSpacing: 6, fontWeight: FontWeight.bold),
              decoration: field.copyWith(hintText: '••••••', counterText: '', labelText: bn ? 'SMS কোড' : 'SMS code'),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: AppColors.error, fontSize: 14.5, height: 1.3)),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : (_codeSent ? _confirm : _send),
            style: FilledButton.styleFrom(backgroundColor: AppColors.primary, minimumSize: const Size.fromHeight(52)),
            child: _busy
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                : Text(
                    _codeSent ? (bn ? 'যাচাই করুন' : 'Verify') : (bn ? 'কোড পাঠান' : 'Send code'),
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
          ),
          if (_codeSent)
            TextButton(
              onPressed: _busy ? null : () => setState(() {
                _codeSent = false;
                _code.clear();
              }),
              child: Text(bn ? 'নম্বর বদলান বা আবার কোড পাঠান' : 'Change number or resend code'),
            ),
        ]),
      ),
    );
  }
}

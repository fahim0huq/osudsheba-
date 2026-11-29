import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Why a number could not be added to the account.
enum PhoneLinkError { invalidNumber, wrongCode, usedByAnotherAccount, tooManyTries, network, other }

class PhoneLinkException implements Exception {
  final PhoneLinkError reason;
  const PhoneLinkException(this.reason);
  @override
  String toString() => 'PhoneLinkException($reason)';
}

/// Adds a verified phone number to the signed-in account (Google, email or phone).
///
/// Firebase texts a code to the number; entering it proves the person owns the number. The
/// server then trusts that number and links a subscription made with it on the website, by
/// SMS or USSD, without charging again.
class PhoneLinkService {
  PhoneLinkService(this._auth);
  final FirebaseAuth _auth;
  String? _verificationId;

  /// "01812345678", "8801812345678" or "+880 1812-345678" -> "+8801812345678"; null if not
  /// a Robi (018) or Airtel (016) number.
  static String? toInternational(String input) {
    var digits = input.replaceAll(RegExp(r'\D'), '');
    if (digits.startsWith('880')) digits = digits.substring(3);
    if (digits.startsWith('0')) digits = digits.substring(1);
    if (digits.length != 10 || !(digits.startsWith('18') || digits.startsWith('16'))) return null;
    return '+880$digits';
  }

  /// Texts a code to [phone]. Completes when the code is sent, or when Android read the SMS
  /// itself and the number is already added ([linkedAutomatically] true).
  Future<bool> sendCode(String phone) async {
    final number = toInternational(phone);
    if (number == null) throw const PhoneLinkException(PhoneLinkError.invalidNumber);
    final done = Completer<bool>();
    await _auth.verifyPhoneNumber(
      phoneNumber: number,
      verificationCompleted: (credential) async {
        try {
          await _link(credential);
          if (!done.isCompleted) done.complete(true);
        } catch (e) {
          if (!done.isCompleted) done.completeError(e);
        }
      },
      verificationFailed: (e) {
        if (!done.isCompleted) done.completeError(_map(e));
      },
      codeSent: (id, _) {
        _verificationId = id;
        if (!done.isCompleted) done.complete(false);
      },
      codeAutoRetrievalTimeout: (id) => _verificationId = id,
    );
    return done.future;
  }

  /// Checks the code the person typed and adds the number to their account.
  Future<void> confirmCode(String code) async {
    final id = _verificationId;
    if (id == null) throw const PhoneLinkException(PhoneLinkError.wrongCode);
    await _link(PhoneAuthProvider.credential(verificationId: id, smsCode: code.trim()));
  }

  Future<void> _link(PhoneAuthCredential credential) async {
    final user = _auth.currentUser;
    if (user == null) throw const PhoneLinkException(PhoneLinkError.other);
    try {
      if (user.phoneNumber == null || user.phoneNumber!.isEmpty) {
        await user.linkWithCredential(credential);
      } else {
        await user.updatePhoneNumber(credential); // replaces the number already on the account
      }
      // Fresh sign-in token, so the server sees the new number straight away.
      await user.getIdToken(true);
    } on FirebaseAuthException catch (e) {
      throw _map(e);
    }
  }

  PhoneLinkException _map(FirebaseAuthException e) {
    switch (e.code) {
      case 'invalid-phone-number':
        return const PhoneLinkException(PhoneLinkError.invalidNumber);
      case 'invalid-verification-code':
      case 'invalid-verification-id':
      case 'session-expired':
        return const PhoneLinkException(PhoneLinkError.wrongCode);
      case 'credential-already-in-use':
      case 'account-exists-with-different-credential':
        return const PhoneLinkException(PhoneLinkError.usedByAnotherAccount);
      case 'too-many-requests':
      case 'quota-exceeded':
        return const PhoneLinkException(PhoneLinkError.tooManyTries);
      case 'network-request-failed':
        return const PhoneLinkException(PhoneLinkError.network);
      default:
        return const PhoneLinkException(PhoneLinkError.other);
    }
  }
}

final phoneLinkServiceProvider = Provider<PhoneLinkService>((ref) => PhoneLinkService(FirebaseAuth.instance));

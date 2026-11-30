import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'subscription_service.dart';

/// How the number is confirmed (server's /auth/phone/start answer).
sealed class PhoneSignInStart {
  const PhoneSignInStart();
}

/// Not subscribed yet: the operator texted its subscription code. Entering it subscribes AND
/// signs in, in one step.
class OperatorCode extends PhoneSignInStart {
  const OperatorCode(this.referenceNo);
  final String referenceNo;
}

/// Already subscribed (website, SMS, USSD): confirm the number with a Firebase SMS code; the
/// subscription is then found by the number.
class FirebaseCode extends PhoneSignInStart {
  const FirebaseCode();
}

/// A refusal from the server, by its error code (WRONG_CODE, CODE_EXPIRED, TOO_MANY_TRIES,
/// TOO_MANY_CODES, DAILY_CAP, UNSUPPORTED_NUMBER, NOT_SUBSCRIBED, CODE_NOT_SENT, ...).
class PhoneSignInException implements Exception {
  const PhoneSignInException(this.code, [this.message]);
  final String code;
  final String? message;
  @override
  String toString() => 'PhoneSignInException($code)';
}

/// Phone sign-in = subscription (see server/routes/phone-auth.routes.js).
class PhoneSignInService {
  PhoneSignInService({http.Client? client, this.auth}) : _client = client ?? http.Client();
  final http.Client _client;

  /// Firebase Auth to sign in to (tests pass a fake); the app's default when null.
  final FirebaseAuth? auth;

  Future<Map<String, dynamic>> _post(String path, Map<String, String> body) async {
    final http.Response res;
    try {
      res = await _client
          .post(Uri.parse('${SubscriptionService.baseUrl}/auth/phone/$path'),
              headers: {'Content-Type': 'application/json'}, body: jsonEncode(body))
          .timeout(const Duration(seconds: 30));
    } catch (_) {
      throw const PhoneSignInException('NETWORK');
    }
    Map<String, dynamic> data;
    try {
      data = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {
      throw PhoneSignInException('SERVER_${res.statusCode}');
    }
    if (res.statusCode != 200 || data['success'] != true) {
      throw PhoneSignInException('${data['error'] ?? 'SERVER_${res.statusCode}'}', data['message'] as String?);
    }
    return data;
  }

  Future<PhoneSignInStart> start(String phone) async {
    final data = await _post('start', {'phone': phone});
    if (data['mode'] == 'operator' && data['referenceNo'] is String) return OperatorCode(data['referenceNo'] as String);
    return const FirebaseCode();
  }

  /// Checks the operator code; on success the app is signed in to the account for the number.
  Future<void> verifyOperatorCode(String referenceNo, String code) async {
    final data = await _post('verify', {'referenceNo': referenceNo, 'otp': code});
    final token = data['token'];
    if (token is! String || token.isEmpty) throw const PhoneSignInException('SIGN_IN_FAILED');
    await (auth ?? FirebaseAuth.instance).signInWithCustomToken(token);
  }
}

final phoneSignInServiceProvider = Provider<PhoneSignInService>((ref) => PhoneSignInService());

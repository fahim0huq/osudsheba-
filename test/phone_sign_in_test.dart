// Phone sign-in = subscription: the app asks the server how to confirm the number, and shows
// clear errors. The server's side is tested in server/test/phone_auth.test.js.
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:osudsheba/core/services/phone_sign_in_service.dart';

PhoneSignInService serviceReplying(int status, Map<String, dynamic> body, {List<http.Request>? seen}) =>
    PhoneSignInService(
      client: MockClient((req) async {
        seen?.add(req);
        return http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});
      }),
    );

void main() {
  test('new subscriber: operator code with its reference', () async {
    final seen = <http.Request>[];
    final how = await serviceReplying(200, {'success': true, 'mode': 'operator', 'referenceNo': 'ref_9'}, seen: seen)
        .start('+8801811112222');
    expect(how, isA<OperatorCode>());
    expect((how as OperatorCode).referenceNo, 'ref_9');
    expect(seen.single.url.path, '/auth/phone/start');
    expect(jsonDecode(seen.single.body), {'phone': '+8801811112222'});
  });

  test('already subscribed: Firebase code', () async {
    final how = await serviceReplying(200, {'success': true, 'mode': 'firebase'}).start('+8801811112222');
    expect(how, isA<FirebaseCode>());
  });

  test('server refusals come back as their error code', () async {
    for (final code in ['WRONG_CODE', 'CODE_EXPIRED', 'TOO_MANY_TRIES', 'DAILY_CAP', 'UNSUPPORTED_NUMBER']) {
      expect(
        () => serviceReplying(400, {'success': false, 'error': code}).verifyOperatorCode('ref', '123456'),
        throwsA(isA<PhoneSignInException>().having((e) => e.code, 'code', code)),
      );
    }
  });

  test('a reply without a sign-in token is refused, never half signed in', () async {
    expect(
      () => serviceReplying(200, {'success': true}).verifyOperatorCode('ref', '123456'),
      throwsA(isA<PhoneSignInException>().having((e) => e.code, 'code', 'SIGN_IN_FAILED')),
    );
  });

  test('no connection: NETWORK', () async {
    final offline = PhoneSignInService(client: MockClient((_) async => throw Exception('offline')));
    expect(() => offline.start('+8801811112222'), throwsA(isA<PhoneSignInException>().having((e) => e.code, 'code', 'NETWORK')));
  });
}

// "Already subscribed? Verify": only Robi (018) and Cirkle (016) numbers, written any common way.
import 'package:flutter_test/flutter_test.dart';
import 'package:osudsheba/core/services/phone_link_service.dart';

void main() {
  test('Robi and Cirkle numbers in any common form become +880 numbers', () {
    for (final input in ['01812345678', '8801812345678', '+880 1812-345678', '1812345678']) {
      expect(PhoneLinkService.toInternational(input), '+8801812345678', reason: input);
    }
    expect(PhoneLinkService.toInternational('01612345678'), '+8801612345678');
  });

  test('other operators and broken numbers are refused', () {
    for (final input in ['01712345678', '01912345678', '0181234567', '', 'abc']) {
      expect(PhoneLinkService.toInternational(input), isNull, reason: input);
    }
  });
}

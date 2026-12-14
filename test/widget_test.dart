import 'package:flutter_test/flutter_test.dart';
import 'package:mixmax/core/format.dart';

void main() {
  test('money formatting', () {
    expect(Fmt.money(3000), '3,000');
    expect(Fmt.money(25000), '25,000');
    expect(Fmt.money(500), '500');
  });

  test('version compare', () {
    expect(Fmt.compareVersions('1.0.0', '1.0.1') < 0, true);
    expect(Fmt.compareVersions('1.2.0', '1.1.9') > 0, true);
    expect(Fmt.compareVersions('1.0', '1.0.0'), 0);
  });

  test('clock', () {
    expect(Fmt.clock(const Duration(minutes: 34, seconds: 27)), '34:27');
    expect(Fmt.clock(const Duration(minutes: 90)), '90:00');
  });
}

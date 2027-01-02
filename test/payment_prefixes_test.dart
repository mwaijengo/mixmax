import 'package:flutter_test/flutter_test.dart';
import 'package:mixmax/models/models.dart';

void main() {
  group('PaymentSettings prefix & phone handling', () {
    final ps = PaymentSettings.fromJson({
      'enabled': true,
      'networks': [
        {'id': 'mpesa', 'name': 'M-Pesa', 'enabled': true, 'prefixes': ['074', '75', '+25576', '079']},
        {'id': 'airtel', 'name': 'Airtel Money', 'enabled': true, 'prefixes': '068, 069, 078'},
        {'id': 'tigo', 'name': 'Mixx by Yas', 'enabled': true, 'prefixes': ['065', '067', '071', '077', '0742']},
        {'id': 'halopesa', 'name': 'HaloPesa', 'enabled': true, 'prefixes': ['061', '062']},
        {'id': 'custom', 'name': 'Custom', 'enabled': true, 'prefixes': ['051']},
        {'id': 'disabled_net', 'name': 'Disabled', 'enabled': false, 'prefixes': ['073']},
      ],
    });

    test('normalizes various prefix formats from server JSON', () {
      final mpesa = ps.networks.firstWhere((n) => n.id == 'mpesa');
      expect(mpesa.prefixes, ['074', '075', '076', '079']);
      final airtel = ps.networks.firstWhere((n) => n.id == 'airtel');
      expect(airtel.prefixes, ['068', '069', '078']);
      expect(ps.networks.any((n) => n.id == 'disabled_net'), isFalse);
    });

    test('normalizes all Tanzanian phone input styles to local 0XXXXXXXXX', () {
      expect(ps.normalizeLocalPhone('0754 123 456'), '0754123456');
      expect(ps.normalizeLocalPhone('+255 754 123 456'), '0754123456');
      expect(ps.normalizeLocalPhone('+255 0754 123 456'), '0754123456');
      expect(ps.normalizeLocalPhone('00255 754 123 456'), '0754123456');
      expect(ps.normalizeLocalPhone('754123456'), '0754123456');
    });

    test('matches longest prefix and handles 9-digit input without leading 0', () {
      expect(ps.networkFor('0754123456'), 'mpesa');
      expect(ps.networkFor('754123456'), 'mpesa');
      expect(ps.networkFor('+255 0791 000 111'), 'mpesa');
      expect(ps.networkFor('0682000111'), 'airtel');
      expect(ps.networkFor('0615000111'), 'halopesa');
      // 4-digit prefix 0742 overrides 3-digit 074
      expect(ps.networkFor('0742123456'), 'tigo');
      expect(ps.networkFor('0741123456'), 'mpesa');
      expect(ps.networkFor('0511234567'), 'custom');
    });

    test('validates standard 06/07 numbers and admin-configured custom prefixes', () {
      expect(ps.isValidPhone('0754 123 456'), isTrue);
      expect(ps.isValidPhone('+255 0754 123 456'), isTrue);
      expect(ps.isValidPhone('754123456'), isTrue);
      expect(ps.isValidPhone('0511234567'), isTrue);
      expect(ps.isValidPhone('0123456789'), isFalse);
      expect(ps.isValidPhone('0754123'), isFalse);
    });
  });
}

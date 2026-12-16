import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixmax/core/api.dart';
import 'package:mixmax/core/theme.dart';
import 'package:mixmax/models/models.dart';
import 'package:mixmax/state/app_state.dart';
import 'package:mixmax/widgets/offer_popup.dart';
import 'package:provider/provider.dart';

void main() {
  group('Offer model', () {
    test('parses free offer and formats Swahili durations', () {
      final future = DateTime.now().add(const Duration(hours: 4)).toUtc().toIso8601String();
      final o1 = Offer.fromJson({
        'id': 1,
        'name': 'Ofa ya Saa 1',
        'description': 'Tazama mechi bure',
        'durationValue': 1,
        'durationUnit': 'hours',
        'isFree': true,
        'price': 0,
        'originalPrice': null,
        'maxClaims': 30,
        'claimedCount': 5,
        'remaining': 25,
        'expiresAt': future,
        'isActive': true,
      });
      expect(o1.isFree, isTrue);
      expect(o1.isAvailable, isTrue);
      expect(o1.isExpired, isFalse);
      expect(o1.durationLabel, 'Saa 1');
      expect(o1.discountPercent, isNull);
      expect(o1.remaining, 25);
      expect(o1.remainingFraction, closeTo(25 / 30, 0.001));

      expect(Offer.fromJson({..._base(future), 'durationValue': 6, 'durationUnit': 'hours'}).durationLabel, 'Masaa 6');
      expect(Offer.fromJson({..._base(future), 'durationValue': 3, 'durationUnit': 'days'}).durationLabel, 'Siku 3');
      expect(Offer.fromJson({..._base(future), 'durationValue': 2, 'durationUnit': 'weeks'}).durationLabel, 'Wiki 2');
      expect(Offer.fromJson({..._base(future), 'durationValue': 1, 'durationUnit': 'months'}).durationLabel, 'Mwezi 1');
      expect(Offer.fromJson({..._base(future), 'durationValue': 3, 'durationUnit': 'months'}).durationLabel, 'Miezi 3');
    });

    test('computes discountPercent and availability states', () {
      final future = DateTime.now().add(const Duration(days: 1)).toUtc().toIso8601String();
      final past = DateTime.now().subtract(const Duration(minutes: 5)).toUtc().toIso8601String();

      final paid = Offer.fromJson({
        ..._base(future),
        'isFree': false,
        'price': 1500,
        'originalPrice': 3000,
        'maxClaims': 1000,
        'claimedCount': 250,
        'remaining': 750,
      });
      expect(paid.discountPercent, 50);
      expect(paid.isAvailable, isTrue);

      final soldOut = Offer.fromJson({
        ..._base(future),
        'maxClaims': 30,
        'claimedCount': 30,
        'remaining': 0,
      });
      expect(soldOut.isAvailable, isFalse);

      final expired = Offer.fromJson(_base(past));
      expect(expired.isExpired, isTrue);
      expect(expired.isAvailable, isFalse);
      expect(expired.timeLeft, Duration.zero);
    });
  });

  group('Offer UI widgets', () {
    testWidgets('OfferPopupDialog & HangingOfferBadge render cleanly without overflow', (tester) async {
      final app = AppState(Api());
      final offer = Offer(
        id: 7,
        name: 'Ofa ya Sikukuu VIP',
        description: 'Tazama mechi zote live bila kikomo',
        durationValue: 3,
        durationUnit: 'days',
        isFree: false,
        price: 1500,
        originalPrice: 3000,
        maxClaims: 100,
        claimedCount: 42,
        remaining: 58,
        expiresAt: DateTime.now().add(const Duration(hours: 5, minutes: 20)),
      );
      app.activeOffers = [offer];
      app.subscription = Subscription(
        planId: 'week',
        planName: 'Wiki 1',
        price: 3000,
        startsAt: DateTime.now().subtract(const Duration(days: 1)),
        expiresAt: DateTime.now().add(const Duration(days: 6)),
        daysLeft: 6,
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: app,
          child: MaterialApp(
            theme: MX.theme(),
            home: Scaffold(
              body: Stack(
                children: [
                  OfferPopupDialog(initialOffer: offer),
                  Positioned(
                    right: 12,
                    bottom: 14,
                    child: HangingOfferBadge(offer: offer, onTap: () {}),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Ofa ya Sikukuu VIP'), findsOneWidget);
      expect(find.text('-50% PUNGUZO'), findsOneWidget);
      expect(find.text('+ Siku 3'), findsOneWidget);
      expect(find.text('OFA -50%'), findsOneWidget);
      expect(find.text('58 zimebaki'), findsOneWidget);
      expect(find.textContaining('itaongezwa juu ya kifurushi chako'), findsOneWidget);
    });
  });
}

Map<String, dynamic> _base(String expiresAt) => {
      'id': 2,
      'name': 'Ofa',
      'description': '',
      'durationValue': 1,
      'durationUnit': 'days',
      'isFree': true,
      'price': 0,
      'maxClaims': 100,
      'claimedCount': 0,
      'remaining': 100,
      'expiresAt': expiresAt,
      'isActive': true,
    };

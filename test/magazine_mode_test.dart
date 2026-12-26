import 'package:flutter_test/flutter_test.dart';
import 'package:mixmax/core/wallpaper_service.dart';
import 'package:mixmax/models/models.dart';

void main() {
  group('RemoteConfig.magazineMode', () {
    test('defaults to false when missing', () {
      expect(RemoteConfig(const {}).magazineMode, isFalse);
    });

    test('reads ui.magazineMode true and false', () {
      expect(
        RemoteConfig(const {'ui': {'magazineMode': true}}).magazineMode,
        isTrue,
      );
      expect(
        RemoteConfig(const {'ui': {'magazineMode': false}, 'magazineMode': true}).magazineMode,
        isFalse,
      );
    });

    test('falls back to top-level magazineMode', () {
      expect(RemoteConfig(const {'magazineMode': true}).magazineMode, isTrue);
    });
  });

  group('WallpaperItem & WallpaperCatalog', () {
    test('serializes and computes quality badges accurately', () {
      const uhd = WallpaperItem(
        id: 'wh_abc123',
        thumbUrl: 'https://example.com/t.jpg',
        fullUrl: 'https://example.com/f.jpg',
        title: 'AMOLED #ABC123',
        category: 'AMOLED Dark',
        resolution: '2160x3840',
        width: 2160,
        height: 3840,
        colors: ['#000000', '#ff7a00'],
        views: 1500,
        favorites: 420,
      );
      expect(uhd.qualityBadge, '4K');
      final roundTrip = WallpaperItem.fromJson(uhd.toJson());
      expect(roundTrip.id, uhd.id);
      expect(roundTrip.fullUrl, uhd.fullUrl);
      expect(roundTrip.colors, uhd.colors);
      expect(roundTrip.qualityBadge, '4K');

      const hd = WallpaperItem(
        id: 'ps_1',
        thumbUrl: 'https://example.com/t.jpg',
        fullUrl: 'https://example.com/f.jpg',
        title: 'Nature',
        category: 'Nature',
        resolution: '1080x1920',
        width: 1080,
        height: 1920,
      );
      expect(hd.qualityBadge, 'HD');
    });

    test('catalog includes rich categories and color swatches', () {
      expect(WallpaperCatalog.categories.length, greaterThanOrEqualTo(12));
      expect(WallpaperCatalog.colorSwatches.length, greaterThanOrEqualTo(8));
      expect(WallpaperCatalog.trendingTags, isNotEmpty);
    });
  });
}

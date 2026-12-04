import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/district_projection.dart';
import 'package:memowe/planet_projection.dart';

void main() {
  test(
    'GPS selects this city’s saved memories and does not unlock a place',
    () {
      const shanghai = GeoPoint(31.2389, 121.4890);
      const hangzhou = GeoPoint(30.25, 120.15);
      const away = GeoPoint(39.9042, 116.4074);
      const memories = {
        '我们看落日的长椅': shanghai,
        '桂花面馆': GeoPoint(30.249314, 120.171483),
        '青禾公园': GeoPoint(30.273676, 120.137489),
        '家的厨房': GeoPoint(30.25164, 120.13971),
        '月光影院': GeoPoint(30.27042, 120.16879),
        '南岸车站': GeoPoint(30.26069, 120.15143),
      };
      final hangzhouScene = DistrictLayout.near(hangzhou, memories);
      expect(
        hangzhouScene.positions.keys.toSet(),
        memories.keys.toSet()..remove('我们看落日的长椅'),
      );
      final shanghaiScene = DistrictLayout.near(shanghai, memories);
      expect(shanghaiScene.positions.keys, ['我们看落日的长椅']);
      expect(shanghaiScene.nearbyCount, 1);
      expect(shanghaiScene.positions.values.single.x, 0);
      expect(shanghaiScene.positions.values.single.z, 0);
      expect(DistrictLayout.near(away, memories).positions, isEmpty);
      expect(DistrictLayout.near(shanghai, const {}).positions, isEmpty);
    },
  );

  test(
    'a phone position leaves all 24 slots available for the nearest saved places',
    () {
      const gps = GeoPoint(0, 0);
      final saved = {
        for (var i = 31; i >= 0; i--) 'place-$i': GeoPoint((i + 1) * .0001, 0),
        'another city': const GeoPoint(2, 0),
      };
      final result = DistrictLayout.near(gps, saved);
      expect(result.nearbyCount, 32);
      expect(result.positions.keys, [for (var i = 0; i < 24; i++) 'place-$i']);
      expect(result.positions.values.every((point) => point.z < 0), isTrue);
      expect(saved.length, 33);
    },
  );
  test(
    'both phones keep the plaza fixed and retain geographic separations',
    () {
      for (final sites in [
        [const GroundPoint(0, 0), const GroundPoint(4, 8)],
        [const GroundPoint(-13, 3), const GroundPoint(19, 37)],
        <GroundPoint>[],
      ]) {
        final offset = districtStreetOffset(sites);
        final street = [
          for (final site in sites)
            GroundPoint(site.x + offset.x, site.z + offset.z),
        ];
        expect(street.every((p) => p.x.abs() > 17 || p.z.abs() > 16), isTrue);
        if (sites.length == 2) {
          expect(street.last.x - street.first.x, sites.last.x - sites.first.x);
          expect(street.last.z - street.first.z, sites.last.z - sites.first.z);
        }
      }
    },
  );
  test(
    'ground positions use one scale, north is -Z, and the dateline is continuous',
    () {
      const origin = GeoPoint(0, 179.985);
      final layout = DistrictLayout.around('door', {
        'door': origin,
        'east': const GeoPoint(0, -179.995),
        'north': const GeoPoint(.01, 179.985),
        'another floor': origin,
        'another city': const GeoPoint(1, 179.985),
      });
      final east = layout.positions['east']!,
          north = layout.positions['north']!;
      expect(east.z, closeTo(0, 1e-7));
      expect(north.x, closeTo(0, 1e-7));
      expect(east.x / -north.z, closeTo(2, 1e-6));
      expect(
        east.x * layout.metersPerUnit,
        closeTo(
          greatCircleKm(origin, const GeoPoint(0, -179.995)) * 1000,
          .001,
        ),
      );
      expect(layout.positions['another floor']!.x, 0);
      expect(layout.positions.containsKey('another city'), isFalse);
    },
  );
  test(
    'entering from either end preserves the real separation between the two demo landmarks',
    () {
      final points = {
        'noodles': const GeoPoint(30.249314, 120.171483),
        'park': const GeoPoint(30.273676, 120.137489),
        'home': const GeoPoint(30.25164, 120.13971),
      };
      for (final id in ['noodles', 'park']) {
        final layout = DistrictLayout.around(id, points);
        final other = layout.positions[id == 'park' ? 'noodles' : 'park']!;
        expect(
          math.sqrt(other.x * other.x + other.z * other.z) *
              layout.metersPerUnit,
          closeTo(
            greatCircleKm(points['noodles']!, points['park']!) * 1000,
            1e-6,
          ),
        );
        expect(other.x.isNegative, id == 'noodles');
        expect(other.z.isNegative, id == 'noodles');
      }
    },
  );
  test('unlocking a distant place leaves both existing positions intact', () {
    const anchor = GeoPoint(30.25, 120.17);
    const near = GeoPoint(30.251, 120.172);
    final before = DistrictLayout.around('a', {'a': anchor, 'b': near});
    final after = DistrictLayout.around('a', {
      'a': anchor,
      'b': near,
      'c': const GeoPoint(30.29, 120.20),
    });
    expect(after.positions['b']!.x, before.positions['b']!.x);
    expect(after.positions['b']!.z, before.positions['b']!.z);
  });
  test(
    'the entry stays present in a densely co-located neighborhood near the pole',
    () {
      final points = {
        for (var i = 0; i < 40; i++) 'site-$i': const GeoPoint(89.99999999, 23),
      };
      final scene = DistrictLayout.around('site-39', points);
      expect(scene.positions.keys.first, 'site-39');
      expect(scene.nearbyCount, 40);
      expect(scene.positions.length, DistrictLayout.maxLandmarks);
      expect(scene.positions.values.every((p) => p.x == 0 && p.z == 0), isTrue);
    },
  );
}

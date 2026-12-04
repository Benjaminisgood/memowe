import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/planet_projection.dart';

void main() {
  test(
    'orthographic camera hides the far side and handles antimeridian and poles',
    () {
      final center = projectGlobe(
        const GeoPoint(36, 179.95),
        const GeoPoint(36, 179.95),
      );
      expect(center.x, closeTo(0, 1e-9));
      expect(center.y, closeTo(0, 1e-9));
      expect(center.depth, closeTo(1, 1e-9));
      final nearby = projectGlobe(
        const GeoPoint(36, -179.95),
        const GeoPoint(36, 179.95),
      );
      expect(nearby.visible, isTrue);
      expect(nearby.x, inExclusiveRange(0, 0.002));
      expect(
        projectGlobe(const GeoPoint(0, 180), const GeoPoint(0, 0)).visible,
        isFalse,
      );
      final north = projectGlobe(
        const GeoPoint(90, 45),
        const GeoPoint(90, -135),
      );
      expect(north.depth, closeTo(1, 1e-9));
      expect(north.y.abs(), lessThan(1e-9));
    },
  );

  test('geographic distances handle the date line and polar neighbors', () {
    const west = GeoPoint(35, 179.995), east = GeoPoint(35, -179.995);
    expect(greatCircleKm(west, east), closeTo(.911, .01));
    const north = GeoPoint(89.9999, 40), across = GeoPoint(89.9999, -140);
    expect(greatCircleKm(north, north), 0);
    expect(greatCircleKm(north, across), inExclusiveRange(0, .03));
  });

  test('a new remembered place expands the physical drawing radius', () {
    expect(planetRadiusFraction(0), lessThan(planetRadiusFraction(1)));
    expect(planetRadiusFraction(2), lessThan(planetRadiusFraction(3)));
    expect(planetRadiusFraction(50), lessThan(.4));
    expect(
      planetRadiusFraction(5),
      greaterThan(planetRadiusFraction(1) * 1.20),
    );
  });
}

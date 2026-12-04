import 'dart:math' as math;

/// Geographic degrees in WGS84. Camera angles use the same convention.
class GeoPoint {
  const GeoPoint(this.latitude, this.longitude);
  final double latitude;
  final double longitude;
}

class SpherePoint {
  const SpherePoint(this.x, this.y, this.depth);
  final double x;
  final double y;
  final double depth;
  bool get visible => depth > 0.035;
}

const _rad = math.pi / 180;
const _earthRadiusKm = 6371.0088;

double wrapLongitude(double degrees) => (degrees + 180) % 360 - 180;

/// Orthographic globe, with north up and east right at the origin.
/// The shader uses the inverse of this transform to shade the same surface.
SpherePoint projectGlobe(GeoPoint point, GeoPoint camera) {
  final lat = point.latitude * _rad;
  final tilt = camera.latitude * _rad;
  final delta = wrapLongitude(point.longitude - camera.longitude) * _rad;
  final east = math.cos(lat) * math.sin(delta);
  final toward = math.cos(lat) * math.cos(delta);
  return SpherePoint(
    east,
    -(math.cos(tilt) * math.sin(lat) - math.sin(tilt) * toward),
    math.sin(tilt) * math.sin(lat) + math.cos(tilt) * toward,
  );
}

double greatCircleKm(GeoPoint a, GeoPoint b) {
  final dlat = (b.latitude - a.latitude) * _rad;
  final dlon = wrapLongitude(b.longitude - a.longitude) * _rad;
  final halfLat = math.sin(dlat / 2);
  final halfLon = math.sin(dlon / 2);
  final hav =
      (halfLat * halfLat +
              math.cos(a.latitude * _rad) *
                  math.cos(b.latitude * _rad) *
                  halfLon *
                  halfLon)
          .clamp(0.0, 1.0);
  return 2 * _earthRadiusKm * math.asin(math.sqrt(hav));
}

/// Surface area grows with each distinct remembered place. The asymptote
/// keeps the whole toy visible on small phones without a hard unlock cap.
double planetRadiusFraction(int remembered) =>
    0.242 + 0.145 * (1 - math.exp(-math.max(0, remembered) / 4.0));

import 'dart:math' as math;

import 'planet_projection.dart';

/// Local azimuthal equidistant projection. In Three.js +X is east and -Z is north.
class GroundPoint {
  const GroundPoint(this.x, this.z);
  final double x;
  final double z;
}

class DistrictLayout {
  const DistrictLayout._(this.positions, this.metersPerUnit, this.nearbyCount);

  const DistrictLayout.empty() : this._(const {}, realMetersPerGameMeter, 0);

  final Map<String, GroundPoint> positions;
  final double metersPerUnit;
  final int nearbyCount;

  // A single phone scene covers a walkable neighborhood around the entry point.
  // Another landmark on the globe can be used as the center of the next scene.
  static const radiusMeters = 8000.0;
  // One scale across neighborhoods keeps existing streets the same length when
  // a couple adds another destination or enters through a different doorway.
  static const realMetersPerGameMeter = 60.0;
  static const maxLandmarks = 24;

  factory DistrictLayout.around(String originId, Map<String, GeoPoint> points) {
    final origin = points[originId];
    if (origin == null) throw ArgumentError.value(originId, 'originId');
    return DistrictLayout._project(origin, points, originId: originId);
  }

  /// GPS selects among the couple's saved landmarks without becoming a landmark.
  factory DistrictLayout.near(GeoPoint position, Map<String, GeoPoint> saved) =>
      DistrictLayout._project(position, saved);

  factory DistrictLayout._project(
    GeoPoint origin,
    Map<String, GeoPoint> points, {
    String? originId,
  }) {
    final local = <({String id, double distance, GroundPoint meters})>[];
    const radians = math.pi / 180;
    final lat0 = origin.latitude * radians;
    for (final entry in points.entries) {
      final p = entry.value;
      final distance = greatCircleKm(origin, p) * 1000;
      if (!distance.isFinite || distance > radiusMeters) continue;
      final lat = p.latitude * radians;
      final lon = wrapLongitude(p.longitude - origin.longitude) * radians;
      final bearing = math.atan2(
        math.sin(lon) * math.cos(lat),
        math.cos(lat0) * math.sin(lat) -
            math.sin(lat0) * math.cos(lat) * math.cos(lon),
      );
      local.add((
        id: entry.key,
        distance: distance,
        meters: GroundPoint(
          distance * math.sin(bearing),
          -distance * math.cos(bearing),
        ),
      ));
    }
    local.sort((a, b) {
      if (a.id == b.id) return 0;
      if (a.id == originId) return -1;
      if (b.id == originId) return 1;
      final byDistance = a.distance.compareTo(b.distance);
      return byDistance == 0 ? a.id.compareTo(b.id) : byDistance;
    });
    final visible = local.take(maxLandmarks).toList();
    // Use one scale across both axes. Nearby points never get fabricated offsets,
    // even when two floors in the same building share identical coordinates.
    const scale = realMetersPerGameMeter;
    return DistrictLayout._(
      {
        for (final place in visible)
          place.id: GroundPoint(place.meters.x / scale, place.meters.z / scale),
      },
      scale,
      local.length,
    );
  }
}

/// Translate the geographic layer as one piece to leave the fixed square clear.
/// Directions and distances between real-world places are preserved.
GroundPoint districtStreetOffset(Iterable<GroundPoint> points) {
  final positions = points.toList();
  for (var ring = 0; ; ring++) {
    for (var dz = -ring; dz <= ring; dz++) {
      for (var dx = -ring; dx <= ring; dx++) {
        if (math.max(dx.abs(), dz.abs()) != ring) continue;
        final x = dx * 19.0, z = dz * 19.0;
        if (positions.every(
          (p) => (p.x + x).abs() > 17 || (p.z + z).abs() > 16,
        )) {
          return GroundPoint(x, z);
        }
      }
    }
  }
}

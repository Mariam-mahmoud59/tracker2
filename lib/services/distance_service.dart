import 'dart:math' as math;

class DistanceCalculationException implements Exception {
  const DistanceCalculationException(this.message);

  final String message;

  @override
  String toString() => message;
}

class DistanceService {
  static const double _earthRadiusMeters = 6371000;

  double distanceInMeters({
    required double fromLatitude,
    required double fromLongitude,
    required double toLatitude,
    required double toLongitude,
  }) {
    final coordinates = [
      fromLatitude,
      fromLongitude,
      toLatitude,
      toLongitude,
    ];
    if (coordinates.any((value) => !value.isFinite) ||
        fromLatitude < -90 ||
        fromLatitude > 90 ||
        toLatitude < -90 ||
        toLatitude > 90 ||
        fromLongitude < -180 ||
        fromLongitude > 180 ||
        toLongitude < -180 ||
        toLongitude > 180) {
      throw const DistanceCalculationException(
        'A valid GPS location is not available for this session.',
      );
    }

    final lat1 = _toRadians(fromLatitude);
    final lat2 = _toRadians(toLatitude);
    final deltaLat = _toRadians(toLatitude - fromLatitude);
    final deltaLon = _toRadians(toLongitude - fromLongitude);

    final a = math.sin(deltaLat / 2) * math.sin(deltaLat / 2) +
        math.cos(lat1) *
            math.cos(lat2) *
            math.sin(deltaLon / 2) *
            math.sin(deltaLon / 2);
    final boundedA = a.clamp(0.0, 1.0);
    final centralAngle = 2 * math.atan2(math.sqrt(boundedA), math.sqrt(1 - boundedA));
    return _earthRadiusMeters * centralAngle;
  }

  double _toRadians(double degrees) => degrees * math.pi / 180;
}

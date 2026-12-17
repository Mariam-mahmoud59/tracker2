import 'dart:async';

import 'package:geolocator/geolocator.dart';

class LocationServiceException implements Exception {
  const LocationServiceException(this.message);

  final String message;

  @override
  String toString() => message;
}

class LocationService {
  Future<({double latitude, double longitude})> getCurrentLocation() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw const LocationServiceException(
        'Location services are turned off. Enable GPS and try again.',
      );
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.denied) {
      throw const LocationServiceException(
        'Location permission was denied. Allow location access to punch in.',
      );
    }
    if (permission == LocationPermission.deniedForever) {
      throw const LocationServiceException(
        'Location permission is blocked. Enable it in your browser or device settings.',
      );
    }
    if (permission == LocationPermission.unableToDetermine) {
      throw const LocationServiceException(
        'Location permission could not be determined.',
      );
    }

    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );

      return (latitude: position.latitude, longitude: position.longitude);
    } on TimeoutException {
      throw const LocationServiceException(
        'Could not get your location. Check GPS and try again.',
      );
    } on LocationServiceDisabledException {
      throw const LocationServiceException(
        'Location services are turned off. Enable GPS and try again.',
      );
    } on PermissionDeniedException {
      throw const LocationServiceException(
        'Location permission was denied. Allow location access to punch in.',
      );
    }
  }
}

/// Environment configuration. Values are injected at build time with
/// `--dart-define-from-file=config/keys.json` (see config/keys.example.json);
/// nothing secret is stored in source.
class AppConfig {
  AppConfig._();

  /// Shared key for Google Maps, Google APIs, and Firebase.
  static const String googleApiKey = String.fromEnvironment('GOOGLE_API_KEY');

  static const String obaApiKey = String.fromEnvironment('OBA_API_KEY');

  static bool get hasGoogleApiKey => googleApiKey.isNotEmpty;
  static bool get hasObaKey => obaApiKey.isNotEmpty;

  static const String routesBaseUrl =
      'https://routes.googleapis.com/directions/v2:computeRoutes';
  static const String placesBaseUrl = 'https://places.googleapis.com/v1';
  static const String elevationUrl =
      'https://maps.googleapis.com/maps/api/elevation/json';
  static const String geocodeUrl =
      'https://maps.googleapis.com/maps/api/geocode/json';
  static const String obaBaseUrl =
      'https://api.pugetsound.onebusaway.org/api/where';
}
